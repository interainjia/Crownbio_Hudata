# Deploy/Scripts

Prod 数据脚本。每个脚本自带参数区、前置校验、事务、结果核对和回退脚本，可重复执行。

执行前统一确认两件事：脚本开头的库名（默认 `[HuData]`）、参数区的 `@OperatorUserCode`（执行人的 `SYS_USER.USER_CODE`，只写进审计列）。

```
sqlcmd -S <PROD_SERVER> -d HuData -E -i <脚本>
```

脚本都带 UTF-8 BOM，sqlcmd 能自动识别中文；若终端仍显示乱码，加 `-f 65001`。

`SiteScopeTests/` 是站点隔离的自动验收程序，用法见该目录的 README。

---

## 2026-12-16 CBUK 站点

三个脚本 + 一次代码发布，**必须按下面的顺序**，中间不要让用户登录操作 Tissue Bank 页面。

### 1. `2026-12-16_Add_CBUK_Roles.sql`

新建 `CBUK Tissue Bank`、`CBUK Bank View` 两个角色，权限分别复制自 `CBNC Tissue Bank`、`CBNC Bank View`。

只建角色，不改代码行为，可以单独先跑。

### 2. 发布代码

本次的站点隔离逻辑在代码里，必须和脚本 3 一起生效。改动见 `ChangeLogs.md` 2026.12.16 一节。

**服务器 Web.config 要手工改**（Web.config 不在 git 里），三个 key 见 `Deploy/SERVER-SETUP.md` 第 2 节：

- `UserViewRight` 末尾加 `;CBUK view only`
- `UserEditRight` 加 `;CBUK edit only`
- 新增 `SiteRegions` = `CBSD:PDX-SD;CBSG:PDX-SG;CBNC:PDX-NC;CBUK:PDX-UK`

漏改的后果：少了 `UserViewRight` 的 CBUK 项，CBUK 角色打开三个页面会跳 `Error.aspx`；少了 `SiteRegions`，位置树按站点过滤会失效。

### 3. `2026-12-16_Add_CBUK_Site_Scope.sql`

- `HUBASE_FUNCTION` 补齐站点权限项（Specimen Stocks 加 CBUK；Tissue Withdraw、Storage Maps 四个站点一次补齐）
- CBUK 两个角色改用 `CBUK view only` / `CBUK edit only`，并清掉从 CBNC 复制来的站点权限
- 修正 CBNC 两个角色：去掉 `SpecimenStocks|view` / `edit`，让已有的 `CBNC xxx only` 真正生效

**这一步会收窄现有 CBNC 用户在 Specimen Stocks 页面看到的数据范围，上线前与 CBNC 方确认。** 不想动 CBNC 的话，把脚本第 5 节整段注释掉。

### 4. `2026-12-16_Site_Scope_CBSD_CBSG_CBNC.sql`

把 CBSD / CBSG / CBNC 的站点隔离也做实，目标状态：

| 角色 | 三个页面上应有的权限 |
|---|---|
| `CBxx Bank View` | 只有 `CBxx view only` |
| `CBxx Tissue Bank` | `CBxx view only` + `CBxx edit only` |

做法是把这些角色上的普通 `view` / `edit` 删掉。在 Role Management 页面勾上 `CBxx view only` **不会**自动取消 `view`，两个都在时代码按「不受限」处理，站点限制等于没加 —— 所以光勾界面是不够的。

只在角色确实持有对应的 `CBxx view only` / `CBxx edit only` 时才删，不会把角色删成没有权限。

**这一步会收窄 CBSD / CBSG / CBNC 用户在三个页面上看到的数据范围。** 不需要某个站点的话，把脚本开头 `@Roles` 列表里对应的行删掉。

`Global BD/SD Group` 有意不动 —— 它在 Specimen Stocks 上同时持有 `view` 和 `CBSD view only`，按设计是不受限，对一个 Global 角色来说就是想要的效果。

### 5. 发布后验收

**先跑自动验收**（会一次性查出代码、数据库权限、Web.config 三边对不对得上）：

```powershell
cd Deploy\Scripts\SiteScopeTests
.\Run-SiteScopeTests.ps1 -WebConfig D:\HuData\wwwroot\Web.config -Bin D:\HuData\wwwroot\bin `
                         -ConnectionString "Data Source=PRODSQL;Initial Catalog=HuData;Integrated Security=True;"
```

要全部通过。失败项的排查对照表见 `SiteScopeTests/README.md`。

**再人工走一遍**：在 Role Management 里把一个测试账号加到 `CBUK Tissue Bank`，用它登录后确认：

- Specimen Stocks：列表、Search、Export 都只有 Region = CBUK 的数据
- Tissue Withdraw：两个页签都只有库位在 `CrownBio:PDX-UK:` 下的记录
- Storage Maps / Stock Locations：位置树只展开得到 `CrownBio > PDX-UK`
- System Management → Import Stocks：Region 有 CBUK 单选项；该账号导入的数据一律落成 CBUK（服务端强制）
- 换一个 Admin 账号登录，确认以上页面仍能看到全部站点的数据

### 回退

三个脚本尾部都带回退脚本，按 **4 → 3 → 1** 的顺序回退；代码回退到上一个版本即可（Web.config 的三个 key 留着不影响旧代码）。
