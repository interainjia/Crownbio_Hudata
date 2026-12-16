using System;
using System.Collections.Generic;
using System.Configuration;
using System.Data.SqlClient;
using Crownbio.BLL;
using Crownbio.Model;

/// <summary>
/// CBUK 站点隔离的验收程序（2026-12-16）。
///
/// 用 Run-SiteScopeTests.ps1 运行，不要直接改这里的连接串 ——
/// 运行时的 appSettings 和连接串由脚本从目标 Web.config 里抽出来生成，
/// 所以这个程序验的就是那套配置本身。
///
/// 分三组：
///   A 组 不连库，只验 SiteScope 的路径判定与位置树可见性；
///   B 组 连库，验各角色在各功能上被解析成什么范围；
///   C 组 连库，验页面入口判定（依赖 Web.config 的 UserViewRight / UserEditRight）。
/// </summary>
public static class SiteScopeTests
{
    private static int _pass, _fail, _skip;
    private static string _cs;

    public static int Main()
    {
        ConnectionStringSettings csSetting = ConfigurationManager.ConnectionStrings["YLYConnectionstring"];
        _cs = csSetting == null ? null : csSetting.ConnectionString;

        Console.WriteLine("SiteRegions  = " + AppConfig.SiteRegions);
        Console.WriteLine("站点列表     = " + string.Join(",", SiteScope.Regions));
        Console.WriteLine("UserViewRight = " + AppConfig.UserViewRight);
        Console.WriteLine("UserEditRight = " + AppConfig.UserEditRight);
        Console.WriteLine();

        GroupA_PathLogic();

        if (string.IsNullOrEmpty(_cs))
        {
            Console.WriteLine();
            Console.WriteLine("没有连接串，跳过 B、C 两组（需要连库）。");
        }
        else
        {
            GroupB_RoleScope();
            GroupC_PageAccess();
        }

        Console.WriteLine();
        Console.WriteLine("---------------------------------------------");
        Console.WriteLine("通过 " + _pass + "，失败 " + _fail + "，跳过 " + _skip);
        Console.WriteLine(_fail == 0 ? "结果：全部通过" : "结果：有失败项，见上面的 FAIL");
        return _fail == 0 ? 0 : 1;
    }

    // =================================================================
    // A 组：路径判定与位置树可见性（不连库）
    // =================================================================
    private static void GroupA_PathLogic()
    {
        Title("A 组 · 站点与 Location 路径的对应关系（不连库）");

        Check("DepartmentOf(CBUK)", SiteScope.DepartmentOf("CBUK"), "PDX-UK");
        Check("DepartmentOf(CBNC)", SiteScope.DepartmentOf("CBNC"), "PDX-NC");
        Check("DepartmentOf(CBSD)", SiteScope.DepartmentOf("CBSD"), "PDX-SD");
        Check("DepartmentOf(CBSG)", SiteScope.DepartmentOf("CBSG"), "PDX-SG");
        Check("DepartmentOf 不区分大小写", SiteScope.DepartmentOf("cbuk"), "PDX-UK");
        Check("CBCN 未配置站点隔离", SiteScope.DepartmentOf("CBCN"), "");
        Check("LocationPrefix(CBUK)", SiteScope.LocationPrefix("CBUK"), "CrownBio:PDX-UK");

        Title("A 组 · 由 Location 路径反推站点");
        Check("PDX-UK 的盒子", SiteScope.RegionOfLocation("CrownBio:PDX-UK:Freezer01:Rack24:Box576"), "CBUK");
        Check("带 ;ID 的 AID", SiteScope.RegionOfLocation("CrownBio:PDX-UK:Freezer01:Rack24:Box576;70347"), "CBUK");
        Check("部门节点本身", SiteScope.RegionOfLocation("CrownBio:PDX-UK"), "CBUK");
        Check("PDX-NC 的盒子", SiteScope.RegionOfLocation("CrownBio:PDX-NC:Tank04:Rack02:Box08"), "CBNC");
        Check("PDX-SD 的盒子", SiteScope.RegionOfLocation("CrownBio:PDX-SD:FreezerP:Rack01:BOX01"), "CBSD");
        Check("PDX-BJ（属于 CBCN，未隔离）", SiteScope.RegionOfLocation("CrownBio:PDX-BJ:Tank25:Rack06:Box10"), "");
        Check("根节点", SiteScope.RegionOfLocation("CrownBio"), "");
        Check("空串", SiteScope.RegionOfLocation(""), "");
        Check("null", SiteScope.RegionOfLocation(null), "");
        Check("库里的脏数据（没有 CrownBio 前缀）", SiteScope.RegionOfLocation("Tank06:Rack03:Box02"), "");
        Check("相似前缀 PDX-UK2 不能命中 CBUK", SiteScope.RegionOfLocation("CrownBio:PDX-UK2:Freezer01"), "");

        Title("A 组 · 位置树节点可见性");
        Check("不受限 -> 任何节点都可见",
              SiteScope.IsLocationVisible("CrownBio:PDX-NC:Tank04", SiteScope.All), true);
        Check("无权限 -> 任何节点都不可见",
              SiteScope.IsLocationVisible("CrownBio;1", SiteScope.None), false);
        Check("CBUK 能看到根节点（否则树展不开）",
              SiteScope.IsLocationVisible("CrownBio;1", "CBUK"), true);
        Check("CBUK 能看到 PDX-UK 部门",
              SiteScope.IsLocationVisible("CrownBio:PDX-UK;66230", "CBUK"), true);
        Check("CBUK 能看到 PDX-UK 下的盒子",
              SiteScope.IsLocationVisible("CrownBio:PDX-UK:Freezer01:Rack24:Box576;70347", "CBUK"), true);
        Check("CBUK 看不到 PDX-NC 部门",
              SiteScope.IsLocationVisible("CrownBio:PDX-NC;57007", "CBUK"), false);
        Check("CBUK 看不到 PDX-NC 下的盒子",
              SiteScope.IsLocationVisible("CrownBio:PDX-NC:Tank04:Rack02:Box08", "CBUK"), false);
        Check("CBUK 看不到 PDX-BJ",
              SiteScope.IsLocationVisible("CrownBio:PDX-BJ;2", "CBUK"), false);
        Check("CBUK 看不到 PDX-UK2（相似前缀）",
              SiteScope.IsLocationVisible("CrownBio:PDX-UK2:Freezer01;999", "CBUK"), false);
        Check("CBNC 能看到 PDX-NC 下的盒子",
              SiteScope.IsLocationVisible("CrownBio:PDX-NC:Tank04:Rack02:Box08", "CBNC"), true);
        Check("CBNC 看不到 PDX-UK",
              SiteScope.IsLocationVisible("CrownBio:PDX-UK:Freezer01", "CBNC"), false);
        Check("空 AID 不可见", SiteScope.IsLocationVisible("", "CBUK"), false);
    }

    // =================================================================
    // B 组：角色被解析成什么范围（连库）
    // =================================================================
    private static void GroupB_RoleScope()
    {
        string[] pages = { "SpecimenStocks", "TissueWithdraw", "StorageMaps" };

        // 三个页面上的目标状态：
        //   CBxx Tissue Bank  查看和编辑都限定到本站点
        //   CBxx Bank View    只能查看本站点，没有编辑权
        Title("B 组 · 各站点 Tissue Bank：查看和编辑都限定到本站点");
        foreach (string region in new[] { "CBNC", "CBSD", "CBSG", "CBUK" })
            foreach (string page in pages)
                Scope(region + " Tissue Bank", page, region, region);

        // CBSD / CBSG 没有 Bank View 角色
        Title("B 组 · 各站点 Bank View：只能查看本站点，没有编辑权");
        foreach (string region in new[] { "CBNC", "CBUK" })
            foreach (string page in pages)
                Scope(region + " Bank View", page, region, SiteScope.None);

        Title("B 组 · CBUK 角色不该残留从 CBNC 复制来的站点权限");
        foreach (string fn in new[] { "RoutineMaintain", "NewModel", "Validation", "Revival" })
            Scope("CBUK Tissue Bank", fn, SiteScope.None, SiteScope.None);

        Title("B 组 · Admin 不受限");
        Scope("Admin", "SpecimenStocks", SiteScope.All, SiteScope.All);
        // Admin 在这两个页面上持有的是普通 view，而它们从来没有普通 edit 功能项，
        // 所以编辑范围是 NA。Person.ashx.cs 的 CheckWithdrawRegion 对这种情况会回退到
        // 查看范围，不受限的用户 Confirm / Cancel 照常，不是 bug。
        Scope("Admin", "TissueWithdraw", SiteScope.All, SiteScope.None);
        Scope("Admin", "StorageMaps",    SiteScope.All, SiteScope.None);

        Title("B 组 · 位置树的限制范围（Storage Maps 与 Stock Locations 共用一个接口）");
        foreach (string region in new[] { "CBNC", "CBSD", "CBSG", "CBUK" })
            TreeScope(region + " Tissue Bank", region);
        // 这两个角色还持有不受限的 Locations|view，不能让它把站点限制架空
        TreeScope("CBNC Bank View", "CBNC");
        TreeScope("CBUK Bank View", "CBUK");
        // 回归点：这个角色只有 Locations 权限、没有 StorageMaps 权限。
        // 若只按 StorageMaps 判断会得到 NA，整棵位置树被滤空。
        TreeScope("PDX Project Register", SiteScope.All);
        TreeScope("Admin",          SiteScope.All);
        TreeScope("Tissue Bank QC", SiteScope.All);

        // 这个角色在 Specimen Stocks 上同时持有 view 和 CBSD view only，按设计是不受限。
        // 对一个 Global 角色来说这就是想要的效果，所以 2026-12-16 的脚本没有动它。
        Title("B 组 · Global BD/SD Group 有意保持不受限");
        Scope("Global BD/SD Group", "SpecimenStocks", SiteScope.All, SiteScope.None);
    }

    // =================================================================
    // C 组：页面入口判定（连库；依赖 Web.config 的两个 right 列表）
    // =================================================================
    private static void GroupC_PageAccess()
    {
        string[] pages = { "SpecimenStocks", "TissueWithdraw", "StorageMaps" };
        List<string> viewRights = AppConfig.UserViewRightList;
        List<string> editRights = AppConfig.UserEditRightList;

        Title("C 组 · CBUK 角色能打开三个页面（靠 Web.config 的 UserViewRight）");
        foreach (string role in new[] { "CBUK Tissue Bank", "CBUK Bank View" })
        {
            PermCollection perm = PermsOf(role);
            if (perm == null) continue;
            foreach (string page in pages)
                Check(role + " 打开 " + page, ojbReportRule.GetUserFunctions2(perm, page, viewRights), true);
        }

        Title("C 组 · 编辑权：Tissue Bank 有、Bank View 没有");
        foreach (string region in new[] { "CBNC", "CBSD", "CBSG", "CBUK" })
        {
            PermCollection bank = PermsOf(region + " Tissue Bank");
            if (bank == null) continue;
            foreach (string page in pages)
                Check(region + " Tissue Bank 可编辑 " + page,
                      ojbReportRule.GetUserFunctions2(bank, page, editRights), true);
        }
        foreach (string region in new[] { "CBNC", "CBUK" })
        {
            PermCollection view = PermsOf(region + " Bank View");
            if (view == null) continue;
            foreach (string page in pages)
                Check(region + " Bank View 不可编辑 " + page,
                      ojbReportRule.GetUserFunctions2(view, page, editRights), false);
        }

        PermCollection ukBank = PermsOf("CBUK Tissue Bank");

        // 反证：服务器 Web.config 如果忘了加 CBUK view only，CBUK 用户三个页面都会跳 Error.aspx。
        // 这里用旧的 right 列表跑一遍，确认症状就是这个，便于现场排查。
        Title("C 组 · 反证：UserViewRight 漏加 CBUK view only 的后果");
        List<string> viewRightsWithoutCbuk = new List<string>();
        foreach (string r in viewRights)
            if (r.IndexOf("CBUK", StringComparison.OrdinalIgnoreCase) < 0) viewRightsWithoutCbuk.Add(r);
        if (ukBank != null)
            foreach (string page in pages)
                Check("漏加时 CBUK Tissue Bank 打不开 " + page,
                      ojbReportRule.GetUserFunctions2(ukBank, page, viewRightsWithoutCbuk), false);

        Title("C 组 · 现有角色仍能打开三个页面（确认没误伤）");
        foreach (string role in new[] { "Admin", "CBNC Tissue Bank", "CBNC Bank View",
                                        "CBSD Tissue Bank", "CBSG Tissue Bank", "Tissue Bank QC" })
        {
            PermCollection perm = PermsOf(role);
            if (perm == null) continue;
            foreach (string page in pages)
                Check(role + " 打开 " + page, ojbReportRule.GetUserFunctions2(perm, page, viewRights), true);
        }
    }

    // =================================================================
    // 辅助
    // =================================================================
    private static void Scope(string roleName, string function, string wantView, string wantEdit)
    {
        PermCollection perm = PermsOf(roleName);
        if (perm == null) return;
        Check(roleName + " / " + function + " 查看范围", SiteScope.GetViewRegion(perm, function), wantView);
        Check(roleName + " / " + function + " 编辑范围", SiteScope.GetEditRegion(perm, function), wantEdit);
    }

    private static void TreeScope(string roleName, string want)
    {
        PermCollection perm = PermsOf(roleName);
        if (perm == null) return;
        Check(roleName + " 的位置树范围",
              SiteScope.GetViewRegionForFilter(perm, "StorageMaps", "Locations"), want);
    }

    private static readonly Dictionary<string, PermCollection> _cache = new Dictionary<string, PermCollection>();

    /// <summary>按登录时的方式取出角色的权限集合；角色不存在时记一条失败并返回 null。</summary>
    private static PermCollection PermsOf(string roleName)
    {
        if (_cache.ContainsKey(roleName)) return _cache[roleName];

        PermCollection perms = new PermCollection();
        bool roleExists = false;
        try
        {
            using (SqlConnection conn = new SqlConnection(_cs))
            {
                conn.Open();
                using (SqlCommand cmd = new SqlCommand("SELECT COUNT(*) FROM SYS_ROLE WHERE ROLE_NAME = @n", conn))
                {
                    cmd.Parameters.AddWithValue("@n", roleName);
                    roleExists = Convert.ToInt32(cmd.ExecuteScalar()) > 0;
                }
                using (SqlCommand cmd = new SqlCommand(
                    "SELECT p.FUNCTION_ID FROM SYS_PERM p JOIN SYS_ROLE r ON r.ROLE_NO = p.ROLE_NO WHERE r.ROLE_NAME = @n", conn))
                {
                    cmd.Parameters.AddWithValue("@n", roleName);
                    using (SqlDataReader rd = cmd.ExecuteReader())
                        while (rd.Read())
                        {
                            SYS_PERM row = new SYS_PERM();
                            row.FUNCTION_ID = rd.GetString(0);
                            perms.Add(row);
                        }
                }
            }
        }
        catch (Exception ex)
        {
            Fail("读取角色 " + roleName + " 的权限失败：" + ex.Message);
            _cache[roleName] = null;
            return null;
        }

        if (!roleExists)
        {
            Fail("角色不存在：" + roleName + "（脚本没跑？或者 Prod 上角色名不一样）");
            _cache[roleName] = null;
            return null;
        }

        _cache[roleName] = perms;
        return perms;
    }

    private static void Title(string t)
    {
        Console.WriteLine();
        Console.WriteLine("== " + t + " ==");
    }

    private static void Check(string what, object got, object want)
    {
        if (Equals(got, want)) { _pass++; Console.WriteLine("  PASS  " + what + "  => [" + got + "]"); }
        else { _fail++; Console.WriteLine("  FAIL  " + what + "  => 实际 [" + got + "]，期望 [" + want + "]"); }
    }

    private static void Fail(string what)
    {
        _fail++;
        Console.WriteLine("  FAIL  " + what);
    }

    private static void Skip(string what)
    {
        _skip++;
        Console.WriteLine("  SKIP  " + what);
    }
}
