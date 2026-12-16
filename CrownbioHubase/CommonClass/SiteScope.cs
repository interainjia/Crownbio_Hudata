using System;
using System.Collections.Generic;
using System.Linq;
using Crownbio.BLL;
using Crownbio.Model;

/// <summary>
/// 站点（Region）数据隔离。
///
/// 背景：Tissue Bank 相关页面的数据按站点划分：
///   - Specimen_Stock 表有 Region 列（CBCN / CBSD / CBSG / CBNC / CBUK）；
///   - Tissue_Withdraw、Location 没有 Region 列，站点体现在 Location_ID 路径里
///     （形如 CrownBio:PDX-UK:Freezer01:Rack24:Box576）。
///
/// 权限约定（沿用原有设计）：
///   - 角色持有 "&lt;Function&gt; view"            =&gt; 不受站点限制；
///   - 角色只持有 "&lt;Function&gt; CBxx view only" =&gt; 只能看到 CBxx 的数据；
///   - 两者都没有                              =&gt; 看不到数据。
/// 注意：只要持有普通 view，"CBxx view only" 就不生效（这是原有逻辑，未改变）。
/// edit 同理。
///
/// 区域与 Location 部门节点的对应关系配置在 Web.config 的 SiteRegions 中，
/// 新增站点不需要改代码。
/// </summary>
public static class SiteScope
{
    /// <summary>不受站点限制。</summary>
    public const string All = "";

    /// <summary>没有任何可用权限，不应看到任何数据。</summary>
    public const string None = "NA";

    private const string RootName = "CrownBio";

    private static readonly object _lock = new object();
    private static List<KeyValuePair<string, string>> _map;

    /// <summary>区域码 -&gt; Location 部门节点名，按 Web.config SiteRegions 的顺序。</summary>
    private static List<KeyValuePair<string, string>> Map
    {
        get
        {
            if (_map == null)
            {
                lock (_lock)
                {
                    if (_map == null)
                    {
                        var list = new List<KeyValuePair<string, string>>();
                        foreach (string pair in (AppConfig.SiteRegions ?? "").Split(';'))
                        {
                            string item = pair.Trim();
                            if (item.Length == 0) continue;
                            string[] kv = item.Split(':');
                            if (kv.Length != 2) continue;
                            string region = kv[0].Trim();
                            string dept = kv[1].Trim();
                            if (region.Length == 0 || dept.Length == 0) continue;
                            list.Add(new KeyValuePair<string, string>(region, dept));
                        }
                        _map = list;
                    }
                }
            }
            return _map;
        }
    }

    /// <summary>所有受站点隔离的区域码，例如 CBSD、CBSG、CBNC、CBUK。</summary>
    public static IList<string> Regions
    {
        get { return Map.Select(p => p.Key).ToList(); }
    }

    /// <summary>区域码对应的 Location 部门节点名，例如 CBUK -&gt; PDX-UK；未配置返回空串。</summary>
    public static string DepartmentOf(string region)
    {
        if (string.IsNullOrEmpty(region)) return "";
        foreach (var p in Map)
        {
            if (string.Equals(p.Key, region, StringComparison.OrdinalIgnoreCase)) return p.Value;
        }
        return "";
    }

    /// <summary>"CBUK" =&gt; "CBUK view only"</summary>
    public static string ViewOnly(string region) { return region + " view only"; }

    /// <summary>"CBUK" =&gt; "CBUK edit only"</summary>
    public static string EditOnly(string region) { return region + " edit only"; }

    /// <summary>
    /// 该用户在某个功能上的查看范围：
    /// 返回 <see cref="All"/> 表示不受限，<see cref="None"/> 表示无权限，否则是区域码。
    /// </summary>
    public static string GetViewRegion(PermCollection perm, string function)
    {
        return GetRegion(perm, function, "view", false);
    }

    /// <summary>
    /// 该用户在某个功能上的编辑范围：
    /// 返回 <see cref="All"/> 表示不受限，<see cref="None"/> 表示无编辑权限，否则是区域码。
    /// </summary>
    public static string GetEditRegion(PermCollection perm, string function)
    {
        return GetRegion(perm, function, "edit", true);
    }

    private static string GetRegion(PermCollection perm, string function, string plainOperate, bool isEdit)
    {
        if (perm == null) return None;
        if (ojbReportRule.GetUserFunctions(perm, function, plainOperate)) return All;
        foreach (string region in Regions)
        {
            string op = isEdit ? EditOnly(region) : ViewOnly(region);
            if (ojbReportRule.GetUserFunctions(perm, function, op)) return region;
        }
        return None;
    }

    /// <summary>
    /// 位置树一类"跨多个功能共用"的接口用这个判断限制范围。
    ///
    /// 规则：只要有任一功能把用户限定到了某个站点，就按那个站点限制；
    /// 否则（不受限，或者在这些功能上压根没有权限）不加限制。
    ///
    /// 为什么不是直接用 <see cref="GetViewRegion"/>：
    ///   - 位置树接口 GetGenedata.ashx?M=Locations 被 Storage Maps 和 Stock Locations 共用。
    ///     有的角色（如 PDX Project Register）只有 Locations 权限、没有 StorageMaps 权限，
    ///     按 StorageMaps 单独判断会得到 "NA"，整棵树都被滤掉，属于误伤。
    ///   - 反过来，CBUK 角色有不受限的 Locations|view 和受限的 StorageMaps|CBUK view only，
    ///     所以"受限"必须优先于"不受限"，否则隔离会被 Locations|view 架空。
    /// </summary>
    public static string GetViewRegionForFilter(PermCollection perm, params string[] functions)
    {
        if (perm == null || functions == null) return All;
        foreach (string function in functions)
        {
            string region = GetViewRegion(perm, function);
            if (region != All && region != None) return region;
        }
        return All;
    }

    /// <summary>
    /// Location 路径（Specimen_Stock.Location_ID / Tissue_Withdraw.Location_ID / Location.AID）
    /// 所属的区域码；无法判断时返回空串。
    /// </summary>
    public static string RegionOfLocation(string locationId)
    {
        if (string.IsNullOrEmpty(locationId)) return "";
        string path = locationId.Split(';')[0];
        foreach (var p in Map)
        {
            string prefix = RootName + ":" + p.Value;
            if (path.Equals(prefix, StringComparison.OrdinalIgnoreCase)
                || path.StartsWith(prefix + ":", StringComparison.OrdinalIgnoreCase))
            {
                return p.Key;
            }
        }
        return "";
    }

    /// <summary>某区域下所有 Location 路径的公共前缀，例如 CBUK =&gt; "CrownBio:PDX-UK"；未配置返回空串。</summary>
    public static string LocationPrefix(string region)
    {
        string dept = DepartmentOf(region);
        return dept.Length == 0 ? "" : RootName + ":" + dept;
    }

    /// <summary>
    /// 限定在 <paramref name="region"/> 时，位置树上的某个节点是否可见。
    /// 根节点 CrownBio 始终可见（否则整棵树展不开）。
    /// </summary>
    public static bool IsLocationVisible(string aid, string region)
    {
        if (region == All) return true;
        if (region == None) return false;
        if (string.IsNullOrEmpty(aid)) return false;

        string path = aid.Split(';')[0];
        if (path.Equals(RootName, StringComparison.OrdinalIgnoreCase)) return true;

        string prefix = LocationPrefix(region);
        if (prefix.Length == 0) return false;

        return path.Equals(prefix, StringComparison.OrdinalIgnoreCase)
            || path.StartsWith(prefix + ":", StringComparison.OrdinalIgnoreCase);
    }
}
