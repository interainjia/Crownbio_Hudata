using System;
using System.Collections.Generic;
using System.Collections;
using System.Configuration;
using System.Data.SqlClient;
using System.Linq;
using System.Reflection;
using Crownbio.BLL;
using Crownbio.Common;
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

        GroupD_RoleManagementOrder();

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
        string[] regions = { "CBNC", "CBSD", "CBSG", "CBUK" };
        string[] viewOnlyRegions = { "CBNC", "CBUK" };   // CBSD / CBSG 没有 Bank View 角色

        // 四个功能的权限模型：
        //   SpecimenStocks / TissueWithdraw / Locations   有写操作 → view + edit 两条轴
        //   StorageMaps                                   只读页   → 只有 view
        Title("B 组 · 各站点 Tissue Bank：看和改都限定到本站点");
        foreach (string region in regions)
        {
            Scope(region + " Tissue Bank", "SpecimenStocks", region, region);
            Scope(region + " Tissue Bank", "TissueWithdraw", region, region);
            // Storage Maps 的 CBxx edit only 在 2026-12-17 删掉了：该页没有任何写操作
            Scope(region + " Tissue Bank", "StorageMaps", region, SiteScope.None);
            // Stock Locations 的 view 是全局的（按站点过滤走 GetViewRegionForFilter），
            // 写操作限定到本站点
            Scope(region + " Tissue Bank", "Locations", SiteScope.All, region);
        }

        Title("B 组 · 各站点 Bank View：只能看本站点，哪个页面都不能改");
        foreach (string region in viewOnlyRegions)
        {
            Scope(region + " Bank View", "SpecimenStocks", region, SiteScope.None);
            Scope(region + " Bank View", "TissueWithdraw", region, SiteScope.None);
            Scope(region + " Bank View", "StorageMaps",    region, SiteScope.None);
            Scope(region + " Bank View", "Locations", SiteScope.All, SiteScope.None);
        }

        Title("B 组 · CBUK 角色不该残留从 CBNC 复制来的站点权限");
        foreach (string fn in new[] { "RoutineMaintain", "NewModel", "Validation", "Revival" })
            Scope("CBUK Tissue Bank", fn, SiteScope.None, SiteScope.None);

        Title("B 组 · 不受限的角色");
        Scope("Admin", "SpecimenStocks", SiteScope.All, SiteScope.All);
        Scope("Admin", "TissueWithdraw", SiteScope.All, SiteScope.All);
        Scope("Admin", "Locations",      SiteScope.All, SiteScope.All);
        // Storage Maps 没有 edit 功能项，任何角色的编辑范围都是 NA
        Scope("Admin",          "StorageMaps", SiteScope.All, SiteScope.None);
        Scope("Tissue Bank QC", "StorageMaps", SiteScope.All, SiteScope.None);
        Scope("Tissue Bank QC", "TissueWithdraw", SiteScope.All, SiteScope.All);
        Scope("Tissue Bank QC", "Locations",      SiteScope.All, SiteScope.All);
        // 只有 Locations 权限的角色
        Scope("PDX Project Register", "Locations", SiteScope.All, SiteScope.All);

        Title("B 组 · 位置树的限制范围（Storage Maps 与 Stock Locations 共用一个接口）");
        foreach (string region in regions)
            TreeScope(region + " Tissue Bank", region);
        // 这两个角色还持有不受限的 Locations|view，不能让它把站点限制架空
        foreach (string region in viewOnlyRegions)
            TreeScope(region + " Bank View", region);
        // 回归点：这个角色只有 Locations 权限、没有 StorageMaps 权限。
        // 若只按 StorageMaps 判断会得到 NA，整棵位置树被滤空。
        TreeScope("PDX Project Register", SiteScope.All);
        TreeScope("Admin",          SiteScope.All);
        TreeScope("Tissue Bank QC", SiteScope.All);

        // 这个角色在 Specimen Stocks 上同时持有 view 和 CBSD view only，按设计是不受限。
        // 对一个 Global 角色来说这就是想要的效果，所以脚本有意没动它。
        Title("B 组 · Global BD/SD Group 有意保持不受限");
        Scope("Global BD/SD Group", "SpecimenStocks", SiteScope.All, SiteScope.None);
    }

    // =================================================================
    // C 组：页面入口判定（连库；依赖 Web.config 的两个 right 列表）
    // =================================================================
    private static void GroupC_PageAccess()
    {
        string[] pages = { "SpecimenStocks", "TissueWithdraw", "StorageMaps" };
        string[] writablePages = { "SpecimenStocks", "TissueWithdraw", "Locations" };
        string[] regions = { "CBNC", "CBSD", "CBSG", "CBUK" };
        string[] viewOnlyRegions = { "CBNC", "CBUK" };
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
        foreach (string region in regions)
        {
            PermCollection bank = PermsOf(region + " Tissue Bank");
            if (bank == null) continue;
            foreach (string page in writablePages)
                Check(region + " Tissue Bank 可编辑 " + page,
                      ojbReportRule.GetUserFunctions2(bank, page, editRights), true);
        }
        // 2026-12-17 起这两个角色不能再 Confirm/Cancel，也不能改库位树
        foreach (string region in viewOnlyRegions)
        {
            PermCollection view = PermsOf(region + " Bank View");
            if (view == null) continue;
            foreach (string page in writablePages)
                Check(region + " Bank View 不可编辑 " + page,
                      ojbReportRule.GetUserFunctions2(view, page, editRights), false);
        }

        Title("C 组 · 原来能 Confirm/Cancel 和改库位的角色没被误伤");
        foreach (string role in new[] { "Admin", "Tissue Bank QC", "IDBS.temp" })
        {
            PermCollection perm = PermsOf(role);
            if (perm == null) continue;
            Check(role + " 可 Confirm/Cancel",
                  ojbReportRule.GetUserFunctions2(perm, "TissueWithdraw", editRights), true);
            Check(role + " 可改库位树",
                  ojbReportRule.GetUserFunctions2(perm, "Locations", editRights), true);
        }
        PermCollection liquid = PermsOf("Liquid PDX bank");
        if (liquid != null)
            Check("Liquid PDX bank 可 Confirm/Cancel",
                  ojbReportRule.GetUserFunctions2(liquid, "TissueWithdraw", editRights), true);
        PermCollection reg = PermsOf("PDX Project Register");
        if (reg != null)
            Check("PDX Project Register 可改库位树",
                  ojbReportRule.GetUserFunctions2(reg, "Locations", editRights), true);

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
    // D 组：Role Management 页面上权限项的显示顺序（不连库）
    // =================================================================
    private static void GroupD_RoleManagementOrder()
    {
        Title("D 组 · Role Management 的权限项顺序");

        // RoleFunction.SortOperates 是私有静态方法，用反射调真的那一份，
        // 免得这里另抄一遍排序规则、两边各对各的。
        Type page = typeof(ojbReportRule).Assembly.GetType("PDXmodelBase.HuData.RoleFunction");
        if (page == null)
        {
            page = AppDomain.CurrentDomain.GetAssemblies()
                .Select(a => a.GetType("PDXmodelBase.HuData.RoleFunction"))
                .FirstOrDefault(t => t != null);
        }
        if (page == null)
        {
            Fail("找不到 PDXmodelBase.HuData.RoleFunction");
            return;
        }

        MethodInfo sort = page.GetMethod("SortOperates", BindingFlags.NonPublic | BindingFlags.Static);
        if (sort == null)
        {
            Fail("找不到 RoleFunction.SortOperates（改名了？顺序就没人保证了）");
            return;
        }

        // 故意按"插入顺序"给，也就是改之前页面上看到的样子
        string[] asStored =
        {
            "view", "CBSD view only", "CBSG view only", "CBNC view only", "CBUK view only",
            "CBSD edit only", "CBSG edit only", "CBNC edit only", "CBUK edit only",
            "edit", "PM-edit"
        };
        BaseList input = new BaseList();
        foreach (string op in asStored)
        {
            HUBASE_FUNCTION row = new HUBASE_FUNCTION();
            row.FUNCTION_NAME = "TissueWithdraw";
            row.OPERATE = op;
            input.Add(row);
        }

        IEnumerable sorted = (IEnumerable)sort.Invoke(null, new object[] { input });
        List<string> got = new List<string>();
        foreach (HUBASE_FUNCTION row in sorted) got.Add(row.OPERATE);

        string expected = "view | edit | "
                        + "CBSD view only | CBSD edit only | CBSG view only | CBSG edit only | "
                        + "CBNC view only | CBNC edit only | CBUK view only | CBUK edit only | "
                        + "PM-edit";
        Check("view 第一、edit 第二，站点按 SiteRegions 顺序成对排",
              string.Join(" | ", got.ToArray()), expected);
        Check("edit 排在第二位", got.Count > 1 ? got[1] : "(空)", "edit");
        Check("项数不变", got.Count, asStored.Length);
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
