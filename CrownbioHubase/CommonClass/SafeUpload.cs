using System;
using System.Configuration;
using System.IO;
using System.Linq;
using System.Web;

/// <summary>
/// 上传文件统一保存入口：
/// 1. 只允许白名单扩展名（默认 .xls / .xlsx / .csv），并校验文件头，拒绝伪装成表格的脚本/可执行文件；
/// 2. 文件保存到网站目录之外（Web.config appSettings "UploadRoot"，未配置时为网站目录同级的 HudataUploads 文件夹），
///    即使 IIS 配置失误也无法通过 URL 访问或执行；
/// 3. 服务器端生成文件名（时间戳 + GUID），不使用客户端提交的文件名，杜绝目录穿越（..\、绝对路径、ADS 等）。
/// 调用方须先校验登录（Global.asax 已对 .ashx 统一校验）。
/// </summary>
public static class SafeUpload
{
    public static readonly string[] SpreadsheetExtensions = { ".xls", ".xlsx", ".csv" };

    /// <summary>单个上传文件最大字节数（50 MB）</summary>
    public const long MaxFileBytes = 50L * 1024 * 1024;

    /// <summary>
    /// 上传根目录（网站目录之外）
    /// </summary>
    public static string UploadRoot
    {
        get
        {
            string configured = ConfigurationManager.AppSettings["UploadRoot"];
            string siteRoot = Path.GetFullPath(HttpRuntime.AppDomainAppPath);
            string root = string.IsNullOrWhiteSpace(configured)
                ? Path.GetFullPath(Path.Combine(siteRoot, "..", "HudataUploads"))
                : Path.GetFullPath(configured.Trim());

            // 防止误把上传目录配置到网站目录内
            string siteWithSlash = siteRoot.TrimEnd('\\') + "\\";
            if ((root.TrimEnd('\\') + "\\").StartsWith(siteWithSlash, StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidOperationException("UploadRoot must be outside the web site directory.");
            }
            return root;
        }
    }

    /// <summary>
    /// 取得（并创建）上传根目录下的子目录；subDir 只能是字母数字下划线
    /// </summary>
    public static string GetDirectory(string subDir)
    {
        if (string.IsNullOrEmpty(subDir) || !subDir.All(c => char.IsLetterOrDigit(c) || c == '_'))
        {
            throw new ArgumentException("Invalid upload sub directory.");
        }
        string dir = Path.Combine(UploadRoot, subDir);
        Directory.CreateDirectory(dir);
        return dir;
    }

    /// <summary>
    /// 校验并保存上传的表格文件，返回保存后的完整路径。不合法时抛出 InvalidDataException（消息可直接返回给用户）。
    /// </summary>
    /// <param name="file">上传的文件</param>
    /// <param name="subDir">上传根目录下的子目录</param>
    /// <param name="forceExtension">保存时使用的扩展名（为兼容旧逻辑，如原来统一存为 .csv）；为 null 时使用原扩展名</param>
    public static string SaveSpreadsheet(HttpPostedFile file, string subDir, string forceExtension = null)
    {
        if (file == null || file.ContentLength <= 0)
        {
            throw new InvalidDataException("Please select a file to upload.");
        }
        if (file.ContentLength > MaxFileBytes)
        {
            throw new InvalidDataException("The file is too large.");
        }

        string ext = GetSafeExtension(file.FileName);
        if (ext == null || !SpreadsheetExtensions.Contains(ext))
        {
            throw new InvalidDataException("Only .xls, .xlsx and .csv files are allowed.");
        }
        if (!HasValidSignature(file.InputStream, ext))
        {
            throw new InvalidDataException("The file content does not match its extension.");
        }

        string saveExt = forceExtension ?? ext;
        string fileName = DateTime.Now.ToString("yyyyMMddHHmmssfff") + "_" + Guid.NewGuid().ToString("N") + saveExt;
        string dir = GetDirectory(subDir);
        string fullPath = Path.GetFullPath(Path.Combine(dir, fileName));
        if (!fullPath.StartsWith(dir.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase))
        {
            throw new InvalidDataException("Invalid file name.");
        }

        file.InputStream.Position = 0;
        using (FileStream fs = new FileStream(fullPath, FileMode.CreateNew, FileAccess.Write))
        {
            file.InputStream.CopyTo(fs);
        }
        return fullPath;
    }

    /// <summary>
    /// 取客户端文件名的扩展名（小写）；文件名含路径分隔符、冒号（NTFS 备用数据流）、控制字符时返回 null
    /// </summary>
    private static string GetSafeExtension(string clientFileName)
    {
        if (string.IsNullOrWhiteSpace(clientFileName)) return null;
        // IE 等浏览器可能提交完整路径，只取最后一段
        string name = clientFileName.Replace('/', '\\');
        int slash = name.LastIndexOf('\\');
        if (slash >= 0) name = name.Substring(slash + 1);
        name = name.Trim().TrimEnd('.', ' ');
        if (name.Length == 0 || name.IndexOf(':') >= 0 || name.Any(char.IsControl)) return null;
        int dot = name.LastIndexOf('.');
        if (dot < 0) return null;
        return name.Substring(dot).ToLowerInvariant();
    }

    /// <summary>
    /// 校验文件头：.xlsx 为 ZIP（PK\x03\x04），.xls 为 OLE2（D0 CF 11 E0），.csv 为不含 NUL 的文本
    /// </summary>
    private static bool HasValidSignature(Stream stream, string ext)
    {
        stream.Position = 0;
        byte[] head = new byte[4096];
        int n = stream.Read(head, 0, head.Length);
        stream.Position = 0;
        if (n <= 0) return false;

        switch (ext)
        {
            case ".xlsx":
                return n >= 4 && head[0] == 0x50 && head[1] == 0x4B && head[2] == 0x03 && head[3] == 0x04;
            case ".xls":
                // 也有用户把 xlsx / csv / html 改名成 .xls，Aspose 能识别 xlsx，允许 ZIP；html/文本不允许
                return n >= 4 && ((head[0] == 0xD0 && head[1] == 0xCF && head[2] == 0x11 && head[3] == 0xE0)
                               || (head[0] == 0x50 && head[1] == 0x4B && head[2] == 0x03 && head[3] == 0x04));
            case ".csv":
                // UTF-16 BOM 的 csv 合法，其余含 NUL 的视为二进制
                if (n >= 2 && ((head[0] == 0xFF && head[1] == 0xFE) || (head[0] == 0xFE && head[1] == 0xFF))) return true;
                for (int i = 0; i < n; i++)
                {
                    if (head[i] == 0) return false;
                }
                return !LooksLikeServerScript(head, n);
            default:
                return false;
        }
    }

    /// <summary>
    /// 拒绝内容为 ASP.NET / ASP 脚本的“csv”
    /// </summary>
    private static bool LooksLikeServerScript(byte[] head, int n)
    {
        string text = System.Text.Encoding.ASCII.GetString(head, 0, n).ToLowerInvariant();
        return text.Contains("<%@") || text.Contains("<%=") || text.Contains("runat=\"server\"") || text.Contains("runat=server")
            || text.Contains("<script language=\"c#\"") || text.Contains("<?php");
    }
}
