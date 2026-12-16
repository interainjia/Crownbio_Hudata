using System.Collections.Generic;
using System.Configuration;
using System.Linq;

public static class AppConfig
{
    public static string UserViewRight => ConfigurationManager.AppSettings["UserViewRight"] ?? "";
    public static string UserEditRight => ConfigurationManager.AppSettings["UserEditRight"] ?? "";

    /// <summary>
    /// 站点（Region）与 Location 部门节点的对应关系，形如 "CBSD:PDX-SD;CBSG:PDX-SG;CBNC:PDX-NC;CBUK:PDX-UK"。
    /// 新增站点改这里即可，见 SiteScope。
    /// </summary>
    public static string SiteRegions => ConfigurationManager.AppSettings["SiteRegions"] ?? "";

    // 甚至可以直接提供拆分好的列表
    public static List<string> UserViewRightList => UserViewRight.Split(';').Select(s => s.Trim()).ToList();
    public static List<string> UserEditRightList => UserEditRight.Split(';').Select(s => s.Trim()).ToList();
}