using System;
using System.Configuration;
using System.Net;
using System.Web;

/// <summary>
/// 取用户的真实 IP。
///
/// 网站在 AWS 负载均衡后面，Request.UserHostAddress 是负载均衡的内网 IP；
/// 真实 IP 由负载均衡追加在请求头 X-Forwarded-For 的最右边。左边的内容客户端可以随意伪造，不能用。
/// 只有请求确实来自负载均衡时才读这个请求头，绕过负载均衡直接访问的仍然用 UserHostAddress。
///
/// 负载均衡的网段可在 Web.config 用 appSettings 的 TrustedProxies 覆盖（IP 或 CIDR，分号分隔）。
/// </summary>
public static class ClientIp
{
    private const string DefaultProxies = "10.200.226.0/24";

    public static string Get(HttpRequest request)
    {
        string proxies = ConfigurationManager.AppSettings["TrustedProxies"];
        return Resolve(request.UserHostAddress, request.Headers["X-Forwarded-For"],
            string.IsNullOrWhiteSpace(proxies) ? DefaultProxies : proxies);
    }

    /// <summary>从右往左跳过负载均衡自己的 IP，取第一个其他地址；遇到不是 IP 的内容就停下，退回 remote。</summary>
    public static string Resolve(string remote, string forwardedFor, string proxies)
    {
        IPAddress address;
        if (string.IsNullOrWhiteSpace(forwardedFor) || !IPAddress.TryParse(remote ?? "", out address) || !IsProxy(address, proxies))
        {
            return remote;
        }
        string[] parts = forwardedFor.Split(',');
        for (int i = parts.Length - 1; i >= 0; i--)
        {
            if (!TryParse(parts[i].Trim(), out address))
            {
                return remote;
            }
            if (!IsProxy(address, proxies))
            {
                return address.ToString();
            }
        }
        return remote;
    }

    /// <summary>负载均衡可以设置为连端口一起写：1.2.3.4:5678、[2001:db8::1]:5678</summary>
    private static bool TryParse(string text, out IPAddress address)
    {
        int colon = text.IndexOf(':');
        if (text.StartsWith("[") && text.IndexOf(']') > 0)
        {
            text = text.Substring(1, text.IndexOf(']') - 1);
        }
        else if (colon > 0 && colon == text.LastIndexOf(':'))
        {
            text = text.Substring(0, colon);
        }
        // IPAddress.TryParse 会把 "123" 当成 0.0.0.123，这里要求完整写法
        address = null;
        return (text.Contains(":") || text.Split('.').Length == 4) && IPAddress.TryParse(text, out address);
    }

    private static bool IsProxy(IPAddress address, string proxies)
    {
        byte[] a = address.GetAddressBytes();
        foreach (string item in proxies.Split(new[] { ';', ',' }, StringSplitOptions.RemoveEmptyEntries))
        {
            string[] cidr = item.Trim().Split('/');
            IPAddress network;
            int bits = a.Length * 8;
            if (!IPAddress.TryParse(cidr[0], out network) || (cidr.Length > 1 && !int.TryParse(cidr[1], out bits)))
            {
                continue;
            }
            byte[] n = network.GetAddressBytes();
            if (n.Length != a.Length || bits < 0 || bits > a.Length * 8)
            {
                continue;
            }
            bool same = true;
            for (int i = 0; i < bits && same; i++)
            {
                int mask = 0x80 >> (i % 8);
                same = (a[i / 8] & mask) == (n[i / 8] & mask);
            }
            if (same)
            {
                return true;
            }
        }
        return false;
    }
}
