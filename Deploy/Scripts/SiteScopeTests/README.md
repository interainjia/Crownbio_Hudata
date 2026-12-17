# SiteScopeTests —— 站点隔离验收程序

2026-12-16 站点隔离改造配套的验收程序。发布前后各跑一次，确认代码、数据库权限、Web.config 三边对得上。

覆盖四个站点（CBSD / CBSG / CBNC / CBUK）的 `Tissue Bank` 和 `Bank View` 角色，共 169 项检查。

```powershell
.\Run-SiteScopeTests.ps1
```

退出码 0 表示全部通过，非 0 表示有失败项。

## 它验什么

| 组 | 内容 | 要连库 |
|---|---|---|
| A | 站点与 Location 路径的对应关系、位置树节点可见性 | 否 |
| B | 各角色在各功能上被解析成什么范围（不受限 / 限定某站点 / 无权限） | 是 |
| C | 页面入口判定，即各页面 `Page_Load` 里的 `GetUserFunctions2(..., AppConfig.UserViewRightList)` | 是 |

运行时的 `UserViewRight` / `UserEditRight` / `SiteRegions` 和连接串，由 `Run-SiteScopeTests.ps1` 从**指定的 Web.config** 里抽出来生成，所以验的就是那套配置本身 —— 服务器 Web.config 漏改 CBUK 项，这里会直接报出来，不用等用户反馈"打不开页面"。

C 组里有一条反证：故意用去掉 CBUK 的 right 列表跑一遍，确认症状就是"三个页面都进不去"，方便现场对症排查。

## 参数

| 参数 | 默认 | 说明 |
|---|---|---|
| `-WebConfig` | `CrownbioHubase\Web.config` | 要验的配置文件 |
| `-Bin` | `CrownbioHubase\bin` | 编译时引用的程序集目录，需要 `PDXmodelBase.dll` 及其依赖 |
| `-ConnectionString` | 取自 `-WebConfig` | 覆盖连接串 |
| `-SkipDatabase` | — | 只跑 A 组 |

验 Prod：

```powershell
.\Run-SiteScopeTests.ps1 -WebConfig D:\HuData\wwwroot\Web.config `
                         -Bin D:\HuData\wwwroot\bin `
                         -ConnectionString "Data Source=PRODSQL;Initial Catalog=HuData;Integrated Security=True;"
```

连接串单独传，可以避免把带密码的串落到磁盘上。不传的话会从 `-WebConfig` 里取，**生成的 `bin\SiteScopeTests.exe.config` 里就会带着密码** —— 该目录已被 `.gitignore` 的 `[Bb]in/` 排除，不会进仓库，但跑完记得别把它复制出去。

## 几个预期值的来由

- **`StorageMaps` 的编辑范围一律是 `NA`**，Admin 也是 —— 它是只读页面，三个接口全是读，2026-12-17 已删掉它的 `CBxx edit only`。有写操作的 `SpecimenStocks` / `TissueWithdraw` / `Locations` 才有 `edit` 那一套。
- **`Locations` 的查看范围是「不受限」而编辑范围按站点** —— 位置树的按站点过滤走 `GetViewRegionForFilter("StorageMaps", "Locations")`，不看 `Locations` 自己的 view；写操作才查 `GetEditRegion("Locations")`。
- **`PDX Project Register` 的位置树范围必须是"不受限"** —— 这个角色只有 `Locations` 权限、没有 `StorageMaps` 权限。如果位置树只按 `StorageMaps` 判断，它会被当成"无权限"，整棵树被滤空。这是改造过程中实际踩到的回归，专门留了这条。
- **`Global BD/SD Group` 的预期是"不受限"** —— 它在 Specimen Stocks 上同时持有 `view` 和 `CBSD view only`，按设计是不受限。对一个 Global 角色来说这就是想要的效果，所以脚本有意没动它。

## 失败了怎么看

| 现象 | 多半是 |
|---|---|
| A 组大面积失败，并有 `缺少 appSettings：SiteRegions` 警告 | Web.config 没加 `SiteRegions` |
| C 组"CBUK 角色打开页面"失败 | `UserViewRight` 没加 `CBUK view only` |
| B 组某站点角色的范围是 `NA` | `SiteRegions` 缺失，或权限脚本没跑 |
| B 组某站点角色的范围是空（不受限） | 该角色还带着普通 `view` —— 站点脚本没跑，或有人在 Role Management 页面把 `view` 又勾回去了 |
| `角色不存在：...` | 建角色的脚本没跑，或 Prod 上角色名不一样 |
