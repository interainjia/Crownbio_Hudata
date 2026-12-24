# 2026.12.24

## 登录页改版

参照 dataportal.crownbio.com 的登录页：深青渐变背景，白色 logo 放左上角，中间是 HuData 标题和橙色 Sign in with Microsoft 按钮。去掉了 “CrownBio employees, please use…” 提示、浏览器建议和白色卡片。

- 新增 `Common/css/hd-signin.css`（只用于登录页，`hd-login.css` 仍供错误页等使用）、`images/crown-logo-white.svg`
- 按钮下方加状态提示：点击登录后显示 “Redirecting to Microsoft…”，退出登录后显示 “You have signed out.”（`Logout1.ashx.cs` 改为跳回 `Login.aspx?signedout=1`）
- 发布时这两个文件要和 `Login.aspx` 一起发

## 只保留 SSO 登录，停用密码登录、注册和找回密码

目前只有公司内部员工使用，`HuData/Login.aspx` 隐藏了用户名/密码登录，以及 Remember Me、忘记密码、注册入口，只留 Sign In With Microsoft。

- 登录页删除了密码登录的输入框、入口和脚本
- `userLogin.ashx.cs`：`M=userLogin`、`register`、`forgot`、`resetPassword` 一律返回 403；SSO 登录（`userLoginAuto`）、修改资料、审批不受影响
- `Register.aspx`、`Forget.aspx`：访问时跳回 `Login.aspx`，已发出的重置密码链接也随之失效
- **影响**：外部客户和本地账号无法登录；新员工不能再自助注册，而 SSO 登录要求 `SYS_USER` 中已有该邮箱，用户管理页也没有新增功能，新账号需另行添加
- 未改动：`/actionapi/Hudata/SaveRequest` 仍以 email + 密码 + X-API-Key 鉴权
- 恢复时参照提交 `be0334b` 中的 `Login.aspx`，并还原上述三个 `.cs` 文件
- 需要重新编译发布 `PDXmodelBase`，并发布 `Login.aspx`、`hd-signin.css`、`crown-logo-white.svg`

# 2026.12.23

## 网站安全性每日提醒

新增 `Deploy/DailyCheck/`：每天 08:00 检查磁盘、证书、IP 封禁、数据库备份、网站访问、登录异常、关键服务、CPU/内存、错误日志并发邮件；每 5 分钟检查一次紧急问题，立即告警。脚本只读。安装步骤和判断规则见 `Deploy/DailyCheck/README.md`，2026-12-23 已在服务器上安装。

## 登录记录改存用户真实 IP

网站在 AWS 负载均衡后面，`SYS_USER_LOG.IP` 一直存的是 `Request.UserHostAddress`，现在得到的是负载均衡的内网 IP（`10.200.226.x`），查不出是谁登录的。

- 新增 `CommonClass/ClientIp.cs`：请求来自负载均衡时，取 `X-Forwarded-For` 最右边的 IP（由负载均衡追加，左边的可以伪造，不用）；直接访问的仍用 `UserHostAddress`
- `userLogin.ashx.cs` 三处写登录记录的地方改用它
- 负载均衡网段默认 `10.200.226.0/24`；以后变了，在服务器 Web.config 的 appSettings 加 `TrustedProxies` 覆盖，不用改代码
- 已有的历史记录不会修正。需要重新编译发布 `PDXmodelBase`

# 2026.12.17

## Tissue Withdraw 与 Stock Locations 的编辑权限

这两个页面有真正的写操作（Confirm / Cancel；库位的增删改复制），却从来没有 `edit` 功能项，页面也没有 edit 门。于是「能不能改」只能从「能不能看」推出来 —— 只读角色 `CBxx Bank View` 一样能 Confirm，任何能打开 Stock Locations 的人都能删库位树。本次把权限模型补成和 Specimen Stocks 一致的两条轴：`view`/`edit` 管能不能做，`CBxx view/edit only` 管对哪个站点的数据做。

- **Stock Locations 的四个写接口原来零校验**：`CopyLocations`、`SaveLocations_Name`、`Remove_Locations`、`btnSaveLocation` 直接 POST 就能改删任意库位节点，涉及 10 个角色 33 个用户。现已加 `CheckLocationEdit`，先查编辑权，再比对节点所属站点。这里用 `RegionOfLocation` 精确比对而不是 `IsLocationVisible` —— 后者对根节点 `CrownBio` 返回 true（否则位置树展不开），拿来挡写操作会放过改名、删根节点
- **Tissue Withdraw**：新增 `TissueWithdraw|edit`；`CheckWithdrawRegion` 去掉「查不到 edit 就回退到 view 范围」的临时分支，改成没 `edit` 直接拒绝
- **Storage Maps 删掉 `CBxx edit only`**：它是只读页面，三个接口全是读，那 4 条功能项没有任何代码读它
- **页面层**：没有编辑权时隐藏 Confirm/Cancel、位置树的增删改按钮和 Copy/Paste/Save
- **数据脚本** `Deploy/Scripts/2026-12-17_Edit_Rights_TissueWithdraw_Locations.sql`，**必须和代码一起发布**：代码先发、脚本没跑，所有人都会失去 Confirm 和库位编辑。授权原则是「谁现在能做，之后还能做」，只有 `CBNC Bank View`（2 人）和 `CBUK Bank View` 按设计收回权限，`CBxx Tissue Bank` 的库位编辑收窄到本站点
- 验收程序扩到 169 项
- **JS 缓存版本号**：`Locations.js?v=1.0.1` → `1.0.2`，`SpecimenStocks.js?v=1.4` → `1.5`。这两个文件本次改过，不升版本号浏览器会继续用缓存里的旧版，位置树的编辑开关和 Specimen Stocks 的站点判断都不会生效

## Role Management 的权限项顺序

权限项原来按 `Hubase_Function_Id`（也就是插入顺序）显示，后补的项会掉到列表最下面 —— 刚加的 `TissueWithdraw|edit` 就排在十几项之后，管理员不容易发现。改为按语义排：`view` → `edit` → 各站点成对（`CBSD view only`、`CBSD edit only`、`CBSG ...`，站点顺序取自 Web.config 的 `SiteRegions`）→ 其余（如 `PM-edit`）。

纯显示顺序调整，不动数据。所有功能的权限项都一并变整齐了，同一站点的 view/edit 现在挨在一起，勾选时不容易漏。验收程序加了 3 项用反射调真的 `RoleFunction.SortOperates`，把顺序钉住，以后再补权限项不会又悄悄排到最后。

# 2026.12.16

## CBUK 站点隔离：Specimen Stocks / Tissue Withdraw / Storage Maps

新增 `CBUK view only` / `CBUK edit only` 权限，并在三个页面加上按站点过滤的逻辑，让 `CBUK Tissue Bank`、`CBUK Bank View` 只看得到 CBUK（Stock Locations 里的 `PDX-UK` 节点）的数据。发布步骤与顺序见 `Deploy/Scripts/README.md`。

**站点判定的依据**：`Specimen_Stock` 有 `Region` 列，直接按它过滤；`Tissue_Withdraw` 和 `Location` 没有 `Region` 列，站点体现在 `Location_ID` / `AID` 路径里（`CrownBio:PDX-UK:Freezer01:Rack24:Box576`），按路径前缀过滤。站点与部门节点的对应关系放在 Web.config 的 `SiteRegions`，加新站点不用改代码。

- **新增 `CommonClass/SiteScope.cs`**：统一判断"当前用户在某个功能上被限定到哪个站点"（`""`=不受限、`"NA"`=无权限、否则是站点码），以及 Location 路径与站点的互转、位置树节点是否可见。原来 CBSD / CBSG / CBNC 在各处逐个 `if-else` 硬编码，现在集中到这里
- **Web.config**（不在 git 里，服务器要手工改，见 `Deploy/SERVER-SETUP.md` 第 2 节）：`UserViewRight` 加 `CBUK view only`、`UserEditRight` 加 `CBUK edit only`、新增 `SiteRegions`
- **Specimen Stocks**：
  - `Getdatagrid.ashx.cs` `queryTissueStock` 的站点过滤改用 SiteScope（含 CBUK）
  - `SpecimenStocks.aspx.cs` `queryTissueStock()`（**Export 导出**）原来完全没有站点过滤，只认页面提交的 `S_Region`，受限用户可以导出全部站点的数据，现补上与列表一致的限制
  - `Person.ashx.cs` `Save_SpecimenStocks`、`deleteSpecimenStocks` 原来没有任何服务端权限校验，绕过页面直接 POST 即可改/删任意站点的数据，现加上站点校验；新建记录按用户所属站点写入 `Region`
  - `SpecimenStocks.js` 改用后台返回的 `region` 字段判断（原来逐个站点 `if-else`，且 `CheckIsRole_Edit` 漏判了 CBSG）；`bindGrid` 初始参数名 `S_Location` 改为后台实际读取的 `S_Region`
- **Tissue Withdraw**：`queryTissueWithdraw` / `queryTissueWithdraw_Completed` 两个页签按 `Location_ID` 路径前缀过滤；`ConfirmWithDraw` / `CancelWithDraw` 加服务端站点校验。该页面原来没有任何 edit 权限项，校验只对"明确被限定到某个站点"的用户生效，现有用户的 Confirm / Cancel 不受影响
- **Storage Maps / Stock Locations**：两页共用 `GetGenedata.ashx?M=Locations`，受限用户的位置树只保留 `CrownBio > PDX-UK` 那一支；`Person.ashx.cs` 的 `SetMaps_location`、`edit_Locations` 再挡一道，防止直接拿别站点的 Location_ID 读盒内样本。Specimen Stocks 里选库位的 `LocationID_Select` 同样过滤
  - 位置树的限制范围取 `StorageMaps` 与 `Locations` 两个功能的并集判断：**只有当某个功能把用户限定到站点时才限制**。否则像 `PDX Project Register` 这种只有 `Locations`、没有 `StorageMaps` 权限的角色会被误判成"无权限"，整棵树被滤空
- **System Management → Import Stocks**：`ImportStock.aspx` Region 增加 CBUK 单选项；`importDB.ashx.cs` 对受限用户强制按其站点入库，避免 CBUK 的人把数据导成 CBNC
- **脚本 `Deploy/Scripts/2026-12-16_Add_CBUK_Site_Scope.sql`**：
  - `HUBASE_FUNCTION` 补功能项：Specimen Stocks 加 CBUK；Tissue Withdraw、Storage Maps 原来一个站点变体都没有，四个站点一次补齐（本次只把 CBUK 授给 CBUK 角色，以后要隔离别的站点在 Role Management 勾一下即可）
  - CBUK 两个角色：三个页面改用 `CBUK xxx only`，并清掉从 CBNC 复制来的站点权限
  - **修正 CBNC Tissue Bank / CBNC Bank View**：它们同时持有 `SpecimenStocks|view` 和 `CBNC view only`，而代码里只要有普通 `view`，`CBxx view only` 就不生效 —— 隔离一直是失效的，实际能看到全部站点。去掉普通 `view` / `edit` 后才真正生效，**这会收窄现有 CBNC 用户看到的数据范围**
  - `CBSD Tissue Bank`、`CBSG Tissue Bank`、`Global BD/SD Group` 有同样的冲突，本次未处理，脚本第 6 节会列出来，第 8 节附了修正脚本
- **CBSD / CBSG / CBNC 的站点隔离一并做实**（`2026-12-16_Site_Scope_CBSD_CBSG_CBNC.sql`）：`CBxx Bank View` 只保留 `CBxx view only`，`CBxx Tissue Bank` 保留 `CBxx view only` + `CBxx edit only`，删掉这些角色上的普通 `view` / `edit`。在 Role Management 页面勾 `CBxx view only` 不会自动取消 `view`，两个都在时按「不受限」处理，站点限制等于没加 —— 光改界面不够
- **新增验收程序 `Deploy/Scripts/SiteScopeTests/`**：一条 PowerShell 命令跑 136 项检查，覆盖四个站点的角色、站点路径判定、各角色被解析成的范围、页面入口判定。运行时的 appSettings 和连接串从指定的 Web.config 抽取，所以服务器 Web.config 漏改 CBUK 项会被直接查出来；发布前后各跑一次
- **已知限制**：`RoutineMaintain` / `NewModel` / `Validation` / `Revival` 四个页面不在本次范围内，没有 CBUK 变体，CBUK 角色在这四个页面上没有权限（见脚本第 7 节）；`Person.ashx.cs` 约 4884 行 RoutineMaintain 的 `row.LOCATION` 赋值仍只认 CBSD / CBSG / CBNC
- 需要重新编译发布 `PDXmodelBase`

---
# 2026.12.16

## 新增角色：CBUK Tissue Bank、CBUK Bank View（Prod 导入脚本）

- 新增 `Deploy/Scripts/2026-12-16_Add_CBUK_Roles.sql`：在 Role Management（`SYS_ROLE`）中建两个角色，权限（`SYS_PERM`）分别完整复制自 `CBNC Tissue Bank`、`CBNC Bank View`
- 脚本复刻 `RoleFunction.aspx.cs` 的保存逻辑：`ROLE_NO` 由 `SYS_NO`(NO_TYPE='R', YYMM='R') 取号，格式 `R` + 5 位补零（同 `SeqNoRule.getSeqNo("R", 5)`）；`IS_ENABLED='Y'`、`IS_ADMIN='N'`；`ROLE_ID` / `PERM_ID` 由 IDENTITY 生成
- 源角色按 `ROLE_NAME` 查找而非写死 `ROLE_NO`（各环境 `ROLE_NO` 不一致）；前置校验不通过则不做任何写入；写入在单个事务内，提交前比对新旧角色权限集合，不一致即回滚；重复执行不会产生重复角色或重复权限
- 脚本内附回退脚本、给用户分配角色的可选脚本
- **已知限制**：`HUBASE_FUNCTION` 目前只有 `CBSD` / `CBSG` / `CBNC` 三套站点权限（`Operate` 列），没有 `CBUK`；`Person.ashx.cs` 的 `CheckIsRole_Edit` / `CheckIsRole_View` 也只判断这三个站点。因此复制过来的权限仍是 CBNC 站点范围，若要真正按 CBUK 站点隔离数据，需另行新增 `CBUK edit only` / `CBUK view only` 功能项并改代码
- 未改动任何页面或代码，无需重新编译发布

---
# 2026.12.07

## 界面美化：会话超时页、无权限/出错页

- **会话超时页**（`ErrorMsg.aspx`，未登录或会话失效时整页跳转到这里）：改为与登录页相同的动态背景 + 白色卡片，时钟图标、`Session Expired` 标题、橙色渐变 `Log In Again` 按钮（仍跳转到 `/`）、版权 Footer；去掉 Bootstrap 引用；样式、Logo、图标路径改为相对本页（原 `../../Common` 在虚拟目录下会指错）
- **无权限 / 出错页**（`Error.aspx`，各业务页无权限时 `?LoginType=2` 跳转到这里，显示在标签页 iframe 内）：浅色背景 + 居中白色卡片；无权限显示锁图标 + `Access Denied`，其余显示红色感叹号 + `Error`；提示文字仍由后台 `lblMsg` 输出，`Error.aspx.cs` 未改
- 两页样式加在 `Common/css/hd-login.css` 末尾

---
# 2026.12.04

## 界面美化（按《通用 UI 美化规范》第 1–6 项）

参照 MyCrown 首页 / 登录页配色（深蓝 #003057 / 蓝 #00527c / 青 #00838f，主按钮橙色渐变），与 LVPD 改版风格一致。只改外观，表单字段、按钮事件、接口均未改动。

- **登录页**（`HuData/Login.aspx`，新增 `Common/css/hd-login.css`、`Common/js/hd-login-bg.js`）：动态背景（渐变底色 + 光晕 + 星点闪烁 + 飘落粒子，系统开启“减少动画”时关闭）；白色圆角卡片；`Sign In With Azure` 改为 `Sign In With Microsoft`；`Log In` 按钮改为橙色渐变（原为 type 缺省的文本框，改为 type="button"，点击逻辑不变）；Remember Me / Forgot / Register 链接重新排版。表单 id、登录逻辑不变
- **注册 / 找回密码**（`Register.aspx`、`Forget.aspx`）：同登录页的动态背景和卡片；Submit 渐变主按钮，Reset / Back 描边次按钮；修正 Forget 页 Logo 路径（原 `../../images` 指向网站目录外）
- **主框架**（`HuData/index.aspx`，新增 `Common/css/hd-layout.css`）：Header 改为深蓝→青渐变 + 光晕星点，Logo 白色，菜单文字浅青、悬停/当前项高亮；各下拉菜单及二级菜单（Model Validation Status）字号、字重、颜色、间距统一；标签页区域改为圆角卡片；新增 Footer，位于标签页区域下方、不固定（不是 position:fixed，不遮挡内容）；标签页高度按 Header 与 Footer 之间的可用高度计算，窗口缩放时自动调整
- **Favicon**：换成 MyCrown 图标（`images/favicon.svg`、`favicon.ico`、`apple-touch-icon.png`，网站根目录也放一份 `favicon.ico`），所有页面引用（原 `images/favicon.svg` 不存在）
- **内容区**（新增 `Common/css/hd-theme.css`、`Common/js/hd-theme.js`，各业务页面 `</head>` 前引用）：表单表格（tb1）、输入框、combobox/datebox、easyui 按钮、折叠面板、页内标签页、datagrid 表头/行/选中/分页/工具栏、弹窗、右键菜单、日历、进度条统一配色与圆角阴影；Search / Save / Submit / OK 等主按钮橙色渐变，其余按钮浅色描边。只改颜色、圆角、阴影，不改 easyui 组件尺寸
- **加载中效果**：datagrid 加载提示改为 `Loading data` + 省略号逐个跳出 + 青色方块上下浮动 + 底部进度条来回滚动；showLoading 插件（Register / Forget / Users 等）同样样式；减少动画模式下关闭
- 用户可见的提示文字 `Sign In With Azure` 统一改为 `Sign In With Microsoft`（`BLLRemote/System/ObjectBLL.cs` `CrownbioUseAzureMsg`、`userLogin.ashx.cs`、`Register.aspx`），需重新编译 BLLRemote
- `PDXmodelBase.csproj` 加入新增的样式、脚本、图标文件（发布时才会带上）

---
# 2026.12.02

## 安全加固：SQL 参数化、上传接口加固、统一登录校验、删除旧页面、WebShell 扫描与发布复查

详见 `Deploy/Security/SECURITY-HARDENING.md`。

- **统一登录校验**（`Global.asax.cs` `Application_PostAcquireRequestState`）：原来所有 .ashx（importDB 上传、Getdatagrid、Person、GetGenedata、ProjectConsultingApi、UserFunction、GetHighCharts）都不校验登录，可匿名调用（读数据、删数据、上传文件）；.aspx 只在首次加载时校验，回发事件不校验。现在除 Login / Register / Forget / userLogin.ashx / Logout1.ashx / Error / ErrorMsg 外，未登录访问 .ashx 返回 401，访问 .aspx 跳转登录超时页；`/actionapi/*` 仍用 X-API-Key
- **上传**（新增 `CommonClass/SafeUpload.cs`）：只允许 .xls/.xlsx/.csv，校验文件头（xlsx=ZIP、xls=OLE2、csv 为文本且不含 ASP.NET 脚本），最大 50MB；保存到网站目录外（appSettings `UploadRoot`，默认网站同级 `HudataUploads`），文件名由服务器生成（时间戳+GUID），不使用客户端文件名，杜绝目录穿越。原 `UploadUser/tempFile` 直接用客户端文件名保存在网站目录内，可上传 .aspx。importDB、ProjectConsultingApi、HudataController 全部改用此方法
- `HudataController`：`updateInfo`、`doTran`、`requestEmail*`、`Note_EmailBody*` 加 `[NonAction]`（原为 public 方法，被 Web API 暴露为 `/actionapi/Hudata/updateInfo` 等，可匿名上传文件）
- **SQL 注入**（新增 `Common/SqlSafe.cs`）：
  - 走 DAL（bll.Select/GetCount/Delete…）的条件改为参数（`AddParam` / `AddLikeParam` / `AddInParams`）
  - 交给 `GetdgXxx` 存储过程 `exec(@str)` 的条件，值改为安全字面量（`SqlSafe.Str/Like/Int/Date`，单引号加倍、去除可被 best-fit 转成单引号的 Unicode 字符）
  - MuPrime 高级搜索的列名、运算符改为白名单；Getdatagrid 的 sort/order 只接受列名与 asc/desc；DAL `getSortClause` 拒绝非“列名 [ASC|DESC]”的排序
  - `ojbReportRule.GetGrid/GetTotle`：对内部拼接参数的 6 个存储过程（GetAnimalStatus、getProjectBooking 等）的参数做转义（原来 `x' or 1=1 --` 可返回全部数据）
  - BLL：SeqNoRule、ojbRuleHuData（getCountBankBox、GetCancerTypeTree_ModelID、getCancerType_Abbr、DelCheck_SpecimenStocks、CheckIsAdmin）、ojbReportRule（ImportRole、GetTreeCellline、IsNotInMouseModel）、ObjectBLL.DeleteMasterDetail、SysFunctionDAL 改为参数化；删除无调用方、直接拼接 IN 列表的 GetSitePrimary_1、GetGeneExpress_GetCellline_tree2/_tree_1
  - DataTable.Select / RowFilter 中的用户值转义单引号
  - Logout1：原条件缺少引号导致注销时间从未写入，参数化后可正常记录
- **删除旧页面/测试页面**：WebForm1/2/3（WebForm3 可匿名触发更新 PDXMODEL_INFO）、AnimalTree2、CDXModel、ImportAnimalInfo、Request（已由 Request2 取代）及对应 js；uploadify/uploadifive 自带的 PHP 示例上传脚本；Person.ashx 的 `deleteSpecimenStocks2`（批量删除写死库位全部库存，按钮早已注释）
- **发布**：`FolderProfile.pubxml` `DeleteExistingFiles` 改为 true（原来已删除的文件、混入发布目录的后门会随发布被带回）；gzip.exe 不再作为网站内容发布
- 新增 `Deploy/Security/`：`Scan-WebShell.ps1`（WebShell 特征、禁止的脚本类型、上传目录中的可执行文件、基线比对）、`Verify-Deployment.ps1`（发布后复查）、`DB-Hardening.sql`（低权限账号、禁用 sa、关闭 xp_cmdshell/OLE/CLR/外部脚本/Ad Hoc）、`DB-Audit.sql`（定期检查 sysadmin、新登录名等）
- **部署注意**：服务器 Web.config 须按 SECURITY-HARDENING.md 第 2 节修改（关闭 debug、customErrors、httpErrors、目录浏览、trace，上传目录只读，配置 UploadRoot 并给应用池账号该目录修改权限）

---

# 2026.11.20

## 恢复账号 + 密码登录、用户注册、找回密码（与 Sign In With Azure 并存）

安全问题已修复，撤销 2026.11.17 "网站登录只保留 Sign In With Azure" 中对账号密码登录的隐藏，同时保留当时的安全改进。

- `CrownbioHubase/HuData/Login.aspx`：恢复 Username/Password 输入框、Log in 按钮、Remember Me、"Not a user? Register now!"、"Forgot your password?"（改为指向 `Forget.aspx`，公司员工提示到 password.crownbio.com 重置）；Sign In With Azure 仍优先显示；账号密码改为由 jQuery 编码提交（原 `URLencode` 用 `escape`，非 ASCII 字符会出错）
- `CrownbioHubase/HuData/Login.aspx.cs`：Remember Me 只记住用户名（新 Cookie `HudataRememberUser`，HttpOnly，7 天，回填时 JS 转义）；仍清除旧版保存明文密码的 `Hudatausername` / `Hudatapassword` Cookie
- `CrownbioHubase/HuData/userLogin.ashx.cs`：
  - 恢复 `M=userLogin`、`register`、`forgot`；`trial`（共享试用账号 AACR@2013.org）仍停用
  - 账号密码登录**仅限外部客户**（校验本地 PBKDF2 密码哈希）；冠科员工只能用 Sign In With Azure：
    - `BLLRemote/System/ObjectBLL.cs` `Login()`：去掉找不到外部账号时调用 `ActiveDirectoryConnector.IsUserLoggedIn` 校验域密码的分支（原来员工可用域账号 + 域密码登录），不再向域控/UC 提交员工密码；用户名含 crownbio 时提示 `CrownBio employees, please use Sign In With Azure.`，其余找不到的账号提示 `Invalid Username! CrownBio employees, please use Sign In With Azure.`
    - `LoginSSO()`（Sign In With Azure）未改动
    - 审批通过邮件（`ApproveUser`）：员工账号提示用 Sign In With Azure 登录
    - `Login.aspx` 提示文字增加 "Username / password login is for external customers only."
  - 注册：邮箱以 `@crownbio.com` / `.crownbio.com` 结尾时无需密码（密码由 Azure 域控管理），本地保存一个随机密码的哈希（不可用于登录）；外部客户必须设置密码，服务端也校验密码规则（至少 6 位，含字母和数字，无空白）
  - 找回密码改为**邮件确认链接**（原来任何人输入别人的邮箱即可直接把对方密码改掉，并且会提示邮箱是否存在）：
    - `M=forgot` 不再修改密码，只给账号邮箱发送重置链接 `Forget.aspx?token=...`；无论邮箱是否存在都返回同样的提示；未审批/已停用账号不发送
    - 令牌 = USER_ID | 过期时间(1 小时) | 当前密码哈希指纹，用 `MachineKey.Protect` 加密签名，无需新增数据库表；密码修改后指纹变化，链接只能用一次
    - 重置邮件直接调用 `GraphMailSender.Send`，**不密送管理员**（`SendEmail.SendMail_SMTP` 会 BCC 管理员，旧版找回密码邮件里的明文新密码也会被密送）
    - 链接地址取 Web.config `HudataSiteUrl`（未配置时为 `https://hudata.crownbio.com`），不使用请求 Host 头，防止伪造 Host 把令牌引到其他网站
    - 新增 `M=resetPassword`（token + Password）：校验令牌和密码规则后保存新密码哈希
    - `@crownbio.com` 账号不重置，提示使用 Sign In With Azure 或 password.crownbio.com
  - `Forget.aspx(.cs)`：带 `token` 打开时显示"设置新密码"表单（令牌无效/过期/已使用时直接提示）；页面禁止缓存、`Referrer-Policy: no-referrer`
  - **部署注意**：服务器 Web.config 未配置 `<machineKey>` 时使用 IIS 自动生成的密钥，应用池重启后若密钥变化，未使用的重置链接会失效（用户重新申请即可）；多台服务器负载均衡时须配置相同的 `<machineKey>`
  - 修改个人信息（`changeInfo`）：外部客户填写新密码时才修改密码（保存哈希）；公司域账号不修改密码
- `Register.aspx`：输入公司域邮箱时隐藏 Password / Confirm Password 并显示提示，提交时不发送密码；外部邮箱照常必填
- `Register.aspx.cs`、`Forget.aspx.cs`：去掉跳回 `Login.aspx` 的重定向
- `ChangeUsers.aspx(.cs)`：外部客户的密码框可用（留空表示不修改，不预填密码）；公司域账号仍禁用，显示 "Managed by Azure"

---

# 2026.11.19

## 安全修复：HudataController 中 SQL 拼接全部改为参数化；saveAnimalBooking、importAnimalInfo 增加 API Key 鉴权

- `CrownbioHubase/HudataController.cs`：
  - `SaveRequest`：子项目重复校验、按 ID 查 Request、删除旧 BOOKING / FURTHER_EXPANDING / REVIVE（`NOT IN` 列表改为 `@m0, @m1, ...`，新增 `BuildProjectModelQuery`）、按邮箱查 Leading SD / BD / SD（新增 `GetUserNameByEmail`）、查邮件收件人，全部改为参数化
  - `importAnimalInfo`：入口增加 `X-API-Key` 校验（同上，失败返回 401，不读取上传文件）；ANIMAL_INFO / ANIMAL_INFO_LOGS / PROJECT_BOOKING / PROJECT_MONITOR / SYS_USER 共 9 处查询改为参数化；`Date_of_Update` 改为按 DateTime 参数比较（原为 `ToString()` 拼接，受服务器区域设置影响）；`DataTable.Select` 过滤表达式中的值转义单引号（新增 `EscapeFilterValue`）
  - `saveAnimalBooking`：11 处查询改为参数化；入口增加与 `SaveRequest` 相同的 `X-API-Key` 校验，失败返回 HTTP 401 `{"code":"error","msg":"Unauthorized."}`
- **部署时须把 `HudataApiKey` 提供给 `/actionapi/Hudata/saveAnimalBooking`、`/actionapi/Hudata/importAnimalInfo` 的外部调用方**（仓库内无页面调用这两个接口；网站的 ImportAnimalInfo.aspx 页面不走此接口），否则调用方全部 401

# 2026.11.18

## 安全修复：用户密码由可逆 DES 加密改为 PBKDF2 加盐哈希

- 修复前的问题：`SYS_USER.USER_PWD` 用 `DEncryptHelper`（DES，密钥硬编码在源码中）可逆加密，拿到源码和数据库即可还原所有用户明文密码；且无 salt，相同密码密文相同
- 新增 `Utility/PasswordHasher.cs`：PBKDF2-HMAC-SHA256、每个密码独立 16 字节随机 salt、100,000 次迭代，存储格式 `PBKDF2$迭代次数$salt$hash`（83 字符）；定长比较；`Verify` 兼容旧版 DES 密文
- `BLLRemote/System/ObjectBLL.cs`：
  - `Login` / `LoginSSO` 的 `password` 参数改为明文，密码校验改用 `PasswordHasher.Verify`；校验成功且库里仍是旧格式时自动升级为新哈希
  - `LoginA`（APP_USR）同样改用 `PasswordHasher.Verify`
  - `ChangePassword` 保存前做哈希（参数为明文）
  - 新增 `MigrateLegacyPasswords()`：把 `SYS_USER` 中所有旧 DES 密文解密后重新哈希；幂等（跳过已是 `PBKDF2$` 开头的行），更新时带旧值作条件；无法用当前 DES 密钥解密的值（本地库中为 10 个 @crownbio.com 账号，32 位/16 位十六进制，疑似早期 MD5 或其它密钥）本来就无法通过密码校验，替换为随机密码的哈希，行为不变、只统一格式，并逐条写日志
- `CrownbioHubase/Global.asax.cs`：`Application_Start` 在后台线程执行一次 `MigrateLegacyPasswords()`，结果写入 log4net 文件日志（`Password migration finished: migrated=…, randomized=…`）
- `CrownbioHubase/HuData/userLogin.ashx.cs`：调用 `Login`/`LoginSSO` 改为传明文；注册、找回密码（已停用）写入密码改为 `PasswordHasher.Hash`
- `CrownbioHubase/HudataController.cs`：`SaveRequest` 的邮箱+密码校验由字符串拼接 SQL（`user_pwd = 密文`）改为参数化按邮箱查询后 `PasswordHasher.Verify`，同时修复该处 SQL 注入
- **部署前务必备份 `SYS_USER` 表**：迁移后旧密文被覆盖、无法再解密还原明文（这正是目的），也无法回滚到旧版程序登录（旧程序不认新格式）
- 未改动：`APP_USR.USR_PASSWORD` 未做批量迁移（无调用方）；`DEncryptHelper` 仍保留，供兼容旧数据与其它用途

# 2026.11.17

## 安全修复：/actionapi/Hudata/SaveRequest 增加 API Key 鉴权；删除 webAPItest.aspx 测试页面

- `CrownbioHubase/HudataController.cs`：`SaveRequest` 入口校验请求头 `X-API-Key`，须与 Web.config `appSettings` 的 `HudataApiKey` 一致（定长比较），否则返回 HTTP 401 `{"code":"error","msg":"Unauthorized."}`；未配置 `HudataApiKey` 时一律拒绝
- `CrownbioHubase/Web.config`、`wwwroot/Web.config`（均未纳入 git）新增 `HudataApiKey`
- **部署时须在服务器 Web.config 中加入 `HudataApiKey`，并把该值提供给 SaveRequest 的调用方**，否则调用方全部 401
- 删除 `CrownbioHubase/HuData/webAPItest.aspx`（含 .cs / .designer.cs、csproj 引用）及 `wwwroot/HuData/webAPItest.aspx`；**服务器上的 `/HuData/webAPItest.aspx` 也须手动删除**（发布不会删除已存在的文件）
- 未改动：`SaveRequest` 内部 `.Clause` 字符串拼接仍未参数化，API Key 仅限制了调用方

## 网站登录只保留 Sign In With Azure，停用并隐藏用户名/密码登录

- `CrownbioHubase/HuData/Login.aspx`：移除 Username/Password 输入框、Log in 按钮、Remember Me、注册与找回密码链接及对应 JS（`userLogin_click`、`trial_click`、`URLencode` 等）；`userLogin_auto` 不再提交 name/pwd；Azure 登录失败时在页面 `#login-error` 中显示原因（原先只输出到控制台）
- `CrownbioHubase/HuData/Login.aspx.cs`：不再从 Cookie 回填用户名/密码，并清除旧版 Remember Me 留下的 `Hudatausername` / `Hudatapassword` Cookie（其中保存的是明文密码）
- `CrownbioHubase/HuData/userLogin.ashx.cs`：`M=userLogin`、`trial`、`register`、`forgot` 一律返回 403 `Username/password login is disabled. Please use Sign In With Azure.`；`userLoginAuto`（SSO）不再写入用户名/密码 Cookie
- `Register.aspx`、`Forget.aspx`：访问时直接跳转回 `Login.aspx`
- **影响**：只能通过 Azure 登录，非 Azure 账号（外部客户、`admin` 等本地账号）将无法登录网站
- `ChangeUsers.aspx`：Password / Confirm Password 设为 disabled，去掉必填与密码规则校验，提交时不再发送 Password
- `ChangeUsers.aspx.cs`：不再解密 `USER_PWD` 并输出到页面
- `userLogin.ashx.cs` `ReturnChange`（`M=changeInfo`）：不再修改 `USER_PWD`；保存后不再用密码重新登录（Azure 用户会因此掉线），改为直接同步会话中的用户信息
- 未改动：`/actionapi/Hudata/SaveRequest` 仍以 email + 密码 + X-API-Key 鉴权

---

# 2026.11.16

## HuData 系统邮箱 HuDataAdmin@crownbio.com 更换密码，账号密码改为配置在 Web.config

- `BLLRemote/Rule/SendEmail.cs`：发件人、SMTP 登录账号/密码不再写死在代码中，改为读取 Web.config `appSettings` 的 `MailUserName` / `MailPassword`（`SendEmail.MailUserName` / `SendEmail.MailPassword`）
- `BLLRemote/Rule/SendbyExchange.cs`：`SendMail3` 同样改为读取上述配置
- `CrownbioHubase/Web.config`、`wwwroot/Web.config`（均未纳入 git）新增 `MailUserName`、`MailPassword`；密码含 `&`，在 XML 中须写成 `&amp;`
- **部署时须在服务器 Web.config 中加入这两个配置项**，否则发送邮件失败
- 未改动：`SendbyExchange.GetMail()` 中 lijun@crownbio.com 的账号密码仍写死在代码中

---

# 2026.11.11

## DataImport.aspx "PDXModelInfo(.csv)" 新增导入、"PDXModelInfo_update(.xlsx)" 更新导入均改为按列表头匹配，前三列严格校验

- 需求来源：Shen Jie（PDX model info upload and update），模板沿用 `PDXmodelInfo_new template 20260916.xlsx` 的列表头
- 修改前的问题：
  - 按固定列位置读取（第 4 列必须是 Model_From……），文件必须包含全部 51 列且顺序不能变
  - 只按 Sq# 找记录，Cancer_Type_Abbr/Model_ID 非空时会被文件里的值**覆盖**，填错 Sq# 会改错模型
  - Sq# 在系统中不存在时静默跳过；逐行写库，中途出错时前面的行已写入；Cryo_P/Snap_Frozen/FFPE 非数字时静默存成 0
- `CrownbioHubase/HuData/importDB.ashx.cs` 重写 `Update_PDXModelInfo_update`：
  - 前三列固定为 `Sq#`、`Cancer_Type_Abbr`、`Model_ID`，必填；按 Sq# 找到记录后，Cancer_Type_Abbr、Model_ID 必须与系统完全一致（去首尾空格、区分大小写），只用于校验，不再更新
  - 第四列起按列表头名称匹配字段（不区分大小写），列顺序不限，可只包含部分列；表头不在模板内、重复、或表头为空但该列有数据都报错
  - 单元格为空不修改该字段（与原逻辑一致）
  - Cryo_P/Snap_Frozen/FFPE 必须是非负整数，Time_of_Update 必须是有效日期，否则报错
  - Sq# 在系统中不存在、在文件中重复、在系统中匹配到多条记录都报错
  - 先校验整个文件，有任何错误则一条都不写入，并列出错误位置（如 `Cell C5 (Model_ID): 'X' does not match the system value 'Y' for Sq# 5474.`，最多列 50 条）；全部通过后才逐条更新，成功时提示更新条数
  - 项目中 `TransactionScope` 均已注释停用，写库阶段未加事务；数据库层出错时提示失败的 Sq# 和此前已更新的条数
- `CrownbioHubase/HuData/importDB.ashx.cs` 重写 `AddPDXmodelInfo`（"PDXModelInfo(.csv)"，批量新增）：
  - 修改前的问题：按固定列位置读取，缺列/错位时数据写进错误字段；不检查重复，重复导入会产生重复记录；Cryo_P 等非数字静默存 0；`ojbReportRule.InsertBigSql` 吞掉写库异常，**写库失败也提示 "Import successfully!"**
  - 前三列固定为 `Sq#`、`Cancer_Type_Abbr`、`Model_ID`，必填；Sq#、Model_ID（不区分大小写）在系统中不能已存在、在文件中不能重复
  - 第四列起按列表头名称匹配，规则与 update 导入相同；未包含的列和空单元格沿用原默认值（文本为空字符串，Cryo_P/Snap_Frozen/FFPE 为 0，Time_of_Update 为当前时间）；不校验 Model_ID 与 Cancer_Type_Abbr + Sq# 的组合关系
  - Cryo_P/Snap_Frozen/FFPE 非负整数、Time_of_Update 日期格式错误时报错；CSV 格式错误（引号不匹配、某行列数不足等）提示行号
  - 先校验整个文件，有任何错误则不写入并列出错误位置；全部通过后 SqlBulkCopy 一次写入，成功时提示新增条数，失败时如实提示失败原因
  - 不再使用 CsvReader 的表头模式读取（表头重复或有多个空表头时 CsvReader 自身会抛出笼统异常），第一行作为表头自行校验
- `BLLRemote/Rule/ojbReportRule.cs` 新增 `InsertBigSqlOrThrow`：与 `InsertBigSql` 相同但写库失败时抛出异常；`InsertBigSql` 本身及其余 25 处调用未改动（同样存在失败仍提示成功的问题）
- `Update_PDXModelInfo_update` 与 `AddPDXmodelInfo` 共用一份字段定义 `GetPDXInfoFields()`（模板表头 → `PDXMODEL_INFO` 列名/类型/实体属性）
- 未改动："PDXModelInfo_subtype(.xlsx)" 导入选项

---

# 2026.10.19

## ChangeUsers.aspx 打开报错 CryptographicException: Bad Data 修复，页面脚本输出值 JS 转义

- 修复前的问题：
  - AD 域账号登录时（`BLLRemote/System/ObjectBLL.cs` 中 `isInAD` 分支）不校验库里的 `SYS_USER.USER_PWD`，该字段可能为空或不是有效 DES 密文；`ChangeUsers.aspx.cs` 的 `Page_Load` 直接 `DEncryptHelper.Decrypt(userLogin.USER_PWD)` 预填密码框，解密失败抛出 `CryptographicException: Bad Data`，页面无法打开
  - `Page_Load` 把 First/Last name、Position、Department、Institution、Street Address、City、Country、Phone、Fax、密码直接字符串拼接进页面脚本，值中含 `'`、`\`、换行会导致脚本报错，含 `</script>` 等内容存在 XSS 风险
- `CrownbioHubase/HuData/ChangeUsers.aspx.cs`：
  - `USER_PWD` 只解密一次，为空或解密失败（`CryptographicException`/`FormatException`）时不预填密码，页面正常打开；密码框为必填，用户输入新密码保存后即按正常方式加密写库
  - 所有写入脚本的值改用 `HttpUtility.JavaScriptStringEncode` 转义（null 输出为空字符串）
- 遗留问题（未改动）：页面仍会把解密后的明文密码输出到页面脚本中；密码使用硬编码密钥的可逆 DES 加密而非哈希存储

---

# 2026.10.10

## Sign In With Azure 增加 SSO identity_token（JWT）签名校验

- 修复前的问题：
  - `Login.aspx.cs` 只对 `identity_token` Cookie 的 Payload 做 Base64 解码取邮箱，不校验签名/过期时间，伪造 Token 即可触发自动登录
  - `userLogin.ashx?M=userLoginAuto` 服务端完全不校验 Token，直接用前端传入的 `name` 调用 `LoginSSO`（对 @crownbio.com 账号不校验密码），任何人 POST 一个员工邮箱即可以该身份登录
- 新增 `CrownbioHubase/HuData/SsoTokenValidator.cs`：用 `System.IdentityModel.Tokens.Jwt` 校验签名（只接受配置的算法，拒绝 `alg=none`/算法混淆）、过期时间、Issuer、Audience，校验通过后返回 Token 中的 `emailaddress` claim；支持 HS256（SecurityKey 作为 HMAC 密钥）和 RS256（SecurityKey 作为 X.509 SPKI RSA 公钥）；校验失败时把原因和 Token 未经校验的 alg/iss/aud/exp 等字段（不含签名）写入 log4net 日志，便于排查与 UC 配置不一致的问题；兼容 Cookie 值带 `Bearer ` 之类前缀
- `CrownbioHubase/HuData/userLogin.ashx.cs`：`ReturnLoginAuto` 必须携带校验通过的 `identity_token`，登录账号以 Token 中的邮箱为准，忽略前端传入的 `name`
- `CrownbioHubase/HuData/Login.aspx.cs`：`ParseAzureAdUserInfo` 改为先校验 Token 再触发自动登录，失败原因输出到浏览器控制台；写入页面脚本的用户名改用 `HttpUtility.JavaScriptStringEncode` 转义，修复 XSS 风险；删除不再使用的 `ExtractJsonStringValue`
- `CrownbioHubase/PDXmodelBase.csproj`：加入 `SsoTokenValidator.cs`
- 部署注意（`Web.config` 被 `.gitignore` 的 `*.config` 排除，不在版本控制中，需在服务器上手工维护）：
  - `appSettings` 需新增以下配置（参数由 uc.crownbio.com 提供，SecurityKey 为 HMAC 共享密钥，勿外泄）：`SsoJwtSecurityKey`、`SsoJwtAlgorithm`（HS256）、`SsoJwtIssuer`（issuer）、`SsoJwtAudience`（Audience）、`SsoJwtValidateLifetime`（true）、`SsoJwtClockSkewSeconds`（300）；Issuer/Audience 为空则不校验
  - 服务器 `bin` 目录需带上 JWT 库的全部依赖 DLL（`Microsoft.Bcl.TimeProvider`、`Microsoft.Bcl.AsyncInterfaces`、`Microsoft.IdentityModel.*`、`System.IdentityModel.Tokens.Jwt`、`System.Text.Json`、`System.Memory` 等），首次部署时缺 `Microsoft.Bcl.TimeProvider.dll` 导致 Azure 登录失败，建议整体发布 `bin` 目录

---

# 2026.09.17 (2)

## importTable 目录同步更新 PDXModelInfo 导入模板

- 删除已过期的历史样例文件 `CrownbioHubase/importTable/PDXmodelInfo_new20220714.csv`（只有48列，缺 `DeathRate`/`Patient_ID`，列名沿用旧版 `Spare_for_CV40` 等，代码无引用）
- 新增 `CrownbioHubase/importTable/PDXmodelInfo_new template Available_Site_20260916.xlsx`，作为包含 `Available_Site` 列（紧跟 `In_Huba` 之后）的最新导入模板
- 对应上一条记录里 `AddPDXmodelInfo`/`Update_PDXModelInfo_update` 的列位置改动

---

# 2026.09.17

## DataImport.aspx 批量导入 PDXModelInfo 新增支持 Available_Site 列

- `CrownbioHubase/HuData/importDB.ashx.cs`：
  - `AddPDXmodelInfo`（"PDXModelInfo(.csv)" 选项对应的方法，`LumenWorks.CsvReader` 按位置解析 CSV 后 `SqlBulkCopy` 写入 `PDXMODEL_INFO`）：`importData.Columns.Add("In_Huba")` 后插入 `Available_Site`，其后 `Time_of_Model_for_Transplant`…`Patient_ID` 对应的 `newRow[N] = csv[N]` 整体顺延 +1（原 idx19-49 → 20-50），数字/日期解析（`Cryo_P`/`Snap_Frozen`/`FFPE`/`Update_Time`）及末尾 `Patient_ID` 的 `csv.FieldCount > 49` 兼容判断同步调整为 `> 50`
  - `Update_PDXModelInfo_update`（"PDXModelInfo_update(.xlsx)" 选项对应的方法，Aspose.Cells 按位置解析 xlsx 后逐字段 `bll.Update` 更新已有记录）：`row.IN_HUBA = cells[i, 18]...` 后插入 `row.AVAILABLE_SITE = cells[i, 19]...`，其后同样整体顺延 +1，与 `AddPDXmodelInfo` 保持列位置一致
  - `Update_PDXModelInfo_subtype`（"PDXModelInfo_subtype(.xlsx)"）未改动：只用到 idx 0/2/11/12/17，与 `In_Huba`/`Available_Site` 无关
- 影响：以后通过这两个入口批量导入/更新 PDX Model Info 时，`In_Huba` 列之后必须紧跟一列 `Available_Site`，否则后续列会读串位
- 未改动仓库里的历史样例文件 `CrownbioHubase/importTable/PDXmodelInfo_new20220714.csv`：该文件本身已过期（只有48列，缺 `DeathRate`/`Patient_ID`，列名沿用旧版 `Spare_for_CV40` 等），代码里无任何引用，不作为同步基准
- 待确认项：部署目录 `wwwroot/template/` 下如果有业务同事在用的 Excel/CSV 模板文件（该目录不在 git 版本控制范围内），需要有服务器访问权限的人手工同步加上 `Available_Site` 列，否则会造成模板与代码列位置不一致

---

# 2026.09.16 (2)

## ValidationStatus_Huprime.aspx 查询条件新增 Established_Location

- `CrownbioHubase/HuData/ValidationStatus_Huprime.aspx`：查询工具栏 `Sq#` / `Model ID` 后新增 `Established_Location:` 输入框（`#S_Established_Location`），`ValidationStatus_Huprime.js` 版本号 `3.1.2` → `3.1.3`
- `CrownbioHubase/site_media/HuData/ValidationStatus_Huprime.js`：`getdgValidationStatus_Huprime()` 提交参数新增 `S_Established_Location`
- `CrownbioHubase/HuData/Getdatagrid.ashx.cs`：`query_dgValidationStatus_Huprime` 新增对 `S_Established_Location` 的 `like` 条件拼接，写法与已有的 `S_Sq`/`S_ModelID` 一致
- 未改动数据库存储过程 `GetdgValidationStatus_Huprime`：该 SP 本来就已 `SELECT [Established_Location]` 并把动态 `WHERE` 子句拼在查询末尾，新条件可直接生效

---

# 2026.09.16

## PDX Model Info 页面新增 Available_Site 列（In_Huba 之后）

- `Model/HuData/PDXMODEL_INFO.cs`：新增 `AVAILABLE_SITE` 属性（紧跟 `IN_HUBA` 之后），`SelectSequence` 定为 42，其后所有字段的 `SelectSequence` 顺延 +1 以腾位置；新增 `AVAILABLE_SITE_FIELD` 常量
- `CrownbioHubase/HuData/PDXmodelInfo.aspx`：Add/Edit 表单在 In_Huba 后新增一行 `Available_Site` 输入框（`#txtAvailable_Site`）
- `CrownbioHubase/HuData/PDXmodelInfo.aspx.cs`、`CrownbioHubase/HuData/Getdatagrid.ashx.cs`：补充列名 `AVAILABLE_SITE` → `Available_Site` 的展示名转换（与 `IN_HUBA` → `In_Huba` 同款逻辑）
- `CrownbioHubase/HuData/Person.ashx.cs`：`SavePDXmodel` 保存时读取 `txtAvailable_Site` 并写入 `row.AVAILABLE_SITE`
- `CrownbioHubase/site_media/HuData/modelinfo.js`：提交参数拼接、编辑回填各补一行；`PDXmodelInfo.aspx` 引用版本号 `8.6` → `8.7`
- 范围仅限 PDX Model Info 页面本身，未涉及复用同一张表的 MuPrime/CDXModel 页面，也未改动 Excel 批量导入（`importDB.ashx.cs` 按硬编码列位置索引读取，改动会打乱现有导入模板，超出本次需求）
- 数据库（`172.31.80.253` / `hudata`，未纳入版本控制，以下改动已直接在库上执行）：
  - `PDXMODEL_INFO` 表新增 `Available_Site varchar(100) NULL` 列
  - `HUBASE_FUNCTION` 新增一条 `(Function_Name='PDXModelInfo-show', Operate='Available_Site')` 记录（控制 Grid 列显示权限），并按 `In_Huba` 现有的角色授权原样复制：在 `SYS_PERM` 里为同样拥有 `In_Huba` 显示权限的 10 个角色（R00001/R00003/R00004/R00006/R00009/R00005/R00067/R00061/R00082/R00086）批量补加了对应权限
  - 曾经误尝试通过 `SYS_User_Function`（按用户授权）复制权限，验证后发现该表与本页面实际读取的权限（登录时由 `SYS_USER_ROLE` + `SYS_PERM` 构建的 `PermCollection`）无关，已删除相关的无效数据，只保留 `SYS_PERM` 里的角色授权
  - 曾额外注册过 `(Function_Name='PDXModelInfo-save', Operate='Available_Site')` 用于比照 `In_Huba` 的编辑权限项，但由于 `Available_Site` 的字段 id 大小写与 Operate 完全一致（不像 `In_Huba`/`txtIN_HUBA` 因大小写不一致而使隐藏脚本失效），导致该记录一旦无人被授权就会把输入框 `display:none` 隐藏掉；已确认后直接删除该记录，未做角色授权替代
- 待确认项：`PDXModelInfo-save` 这套按 `HUBASE_FUNCTION` 逐字段控制可编辑性的机制，在库里现存的全部 48 个字段均无任何角色/用户被授权（`SYS_PERM`/`SYS_User_Function` 两边都是 0），说明该机制本身处于事实性失效/未启用状态，仅因多数字段 id 大小写和 Operate 值不一致才"侥幸"未被隐藏；如后续要真正启用逐字段编辑权限管控，需要先补齐 `SYS_PERM` 授权再统一核对每个字段 id 与 Operate 大小写是否匹配

---

# 2026.09.01 (2)

## Login.aspx 突出显示 "Sign In With Azure"，提示内部员工优先使用

- `CrownbioHubase/HuData/Login.aspx`：原来的 "Sign In With Azure" 只是账号密码区域下方表格里一个不起眼的普通文字链接，现改为：
  - 移到用户名/密码输入框上方，改造成整行深色按钮 `#azure-signin`（含纯 CSS 绘制的四色 Microsoft 图标），并在按钮上方新增浅蓝底提示框 `#azure-callout`："CrownBio employees, please use **Sign In With Azure** to log in."
  - 按钮与账号密码表单之间新增 "OR" 分隔线 `#divider`
  - 跳转链接（`https://uc.crownbio.com/sysuser/loginazure?...`）本身未改动
  - `#login` 容器 `height` 由固定 `300px` 改为 `auto`，以适应新增内容撑高
- `wwwroot/HuData/Login.aspx` 是发布产物（`.gitignore` 中 `/wwwroot/` 未纳入版本控制），未手动同步，下次发布/生成时会自动更新

---

# 2026.09.01

## 登录验证暂时回退为纯本地 LDAP，UC API 校验逻辑整体注释保留

- `BLLRemote/Rule/ActiveDirectoryConnector.cs`：`IsUserLoggedIn` 方法体中调用 `AuthenticateAgainstUc` 并回退 `IsUserLoggedInViaLdap` 的 try/catch 逻辑（2026.07.22 引入）整体注释掉，方法直接调用 `IsUserLoggedInViaLdap`，登录验证暂不再调用 UC 接口
- `AuthenticateAgainstUc`/`UcUnavailableException`/`IsUserLoggedInViaLdap` 等相关方法未删除，仅 `IsUserLoggedIn` 里的调用点被注释，便于后续恢复
- 待确认项：本次未说明回退原因，如需恢复 UC 校验，取消注释并删除下方的 `IsUserLoggedInViaLdap` 直接调用即可

---

# 2026.07.27

## 登录密码过期时给出精确提示，不再被误判成"密码不正确"

- `BLLRemote/System/ObjectBLL.cs`：`Login` 方法里 AD 校验失败的 `catch (Exception)` 分支，原先统一返回"密码不正确"，现改为先判断 `ex.Message` 是否包含 `password has expired`，命中则返回新增的 `USER_PWD_EXPIRED` 提示，其余情况维持原有"密码不正确"文案
- `BLLRemote/Rule/ActiveDirectoryConnector.cs`：`AuthenticateAgainstUc` 新增对 UC 返回 `message` 的"密码过期"关键字判断（英文 `password`+`expired`、中文"密码"+"过期"），命中后统一抛出与本地 LDAP（AD 扩展错误码 `532`）一致措辞的 `"...'s password has expired..."` 异常，使 UC 与 LDAP 两条校验路径都能被 `ObjectBLL.Login` 的同一个关键字判断覆盖
- `Language/Resource_en-US.resx` / `Language/Resource_zh-CN.resx`：新增资源项 `USER_PWD_EXPIRED`
- 待确认项：UC 接口对"密码已过期"具体返回的 `message` 文案同样是按关键字猜测判断的（做法与本文件 2026.07.22 记录的"账号不存在"判断一致），建议上线前用一个真实密码已过期的账号测试一次，确认落入的是新的密码过期分支而不是被误判成"密码不正确"

---

# 2026.07.22 (2)

## 修复 DataImport 页面导入 AnimalInfo(update) 大文件时报 "Request timed out"

- `CrownbioHubase/HuData/importDB.ashx.cs`：`UpdateAnimalInfo` 方法开头新增 `context.Server.ScriptTimeout = 1800`（30分钟）
- 原因：该方法对 Excel 每一行动物记录都要逐行查库/更新（`ANIMAL_INFO`/`ANIMAL_INFO_LOGS`/`DROPDOWNLIST`/`PROJECT_BOOKING`/`SYS_USER` 等，无批量查询），维持数据文件行数达 9000+ 时累计耗时超过 ASP.NET 默认 110 秒请求超时，导致 `HttpException: Request timed out`；本次仅延长超时时间兜底，未改动导入逐行处理逻辑，大文件导入仍会耗时数分钟
- 待优化项：如后续文件量继续增长导致导入耗时过长，需考虑将逐行多次查询改为批量查询后内存匹配、批量提交更新，以从根本上提速

---

# 2026.07.22

## 登录验证方式由本地 LDAP 改为调用用户中心(UC) API，LDAP 降级为兜底

- `Utility/SecureHelper.cs`（新增）：`GetSHA1`/`GetMD5` 不可逆哈希；`EncPwd` 生成传给 UC 接口的 `po` 参数（一次性随机 DES key 加密明文密码 + 用共享密钥计算的校验片段，供 UC 后端解密还原明文密码去做 AD 绑定）。同步在 `Utility/Utility.csproj` 里加 `Compile Include`
- `BLLRemote/Rule/ActiveDirectoryConnector.cs`
  - `IsUserLoggedIn` 改为先调用 `AuthenticateAgainstUc`（GET `{UcApiUrl}/syswebapi/sysuserapi/login?u=..&p=SHA1(明文密码)小写&po=..&sid=..&lang=en`），响应不含 `"message":` 字段视为通过（忽略返回的 token，登录态仍走本地 Session 机制，未做改动）；命中 `not exist`/`not found` 关键字判定为 `ActiveDirectoryUserNotFoundException`（账号不存在），其余 message 判定为密码错误等直接抛 `Exception`——这两种情形与调用方 `ObjectBLL.Login()` 原有的异常语义保持一致，`ObjectBLL.cs` 未做任何改动
  - 新增 `UcUnavailableException`（私有），仅在 UC 接口打不通（`UcApiUrl` 未配置、网络异常、超时、空响应）时触发，捕获后自动回退到原 `AuthenticateAgainstDomain` 多域校验逻辑（原 `IsUserLoggedIn` 方法体原样保留，改名为私有 `IsUserLoggedInViaLdap`）
  - 原有的 `GetDepartmentByUser`/`GetEmailByUser`/`GetGroupByUser` 等辅助方法未改动，仍走本地 LDAP，不受此次改造影响
- `CrownbioHubase/Web.config`（未纳入版本控制，需手动同步到部署环境）：`appSettings` 新增 `UcApiUrl`（`http://uc.crownbio.com`）与 `UcApiKey`（UC 提供的接入共享密钥）
- 待确认项：UC 接口对"账号不存在"类失败具体返回的 `message` 文案目前是按 `not exist`/`not found` 关键字猜测判断的，建议上线前用一个真实不存在的账号测试一次，确认落入的是"用户不存在"分支而不是被误判成"密码错误"

---

# 2026.07.17

## AD 登录支持新旧双域验证，修复"密码错误"被误判为"用户不存在"

- `BLLRemote/Rule/ActiveDirectoryConnector.cs`
  - 新增 `ActiveDirectorySettingsCn` 读取独立的 `ldapConfigurationCn` 配置节（对应新域 `crownbio.cn`），与原 `ActiveDirectorySettings`（`ldapConfiguration`，旧域 `crownbio.com`）并存
  - `IsUserLoggedIn` 抽出私有方法 `AuthenticateAgainstDomain`，改为依次尝试新域→旧域，任一域验证通过即返回 `true`；未配置 `ldapConfigurationCn` 时该域自动跳过，单域行为与改造前一致
  - 新增 `ActiveDirectoryUserNotFoundException`，用于区分"账号在该域里确实不存在"与"密码错误/账号锁定/账号过期"等其他失败原因；`DirectoryServicesCOMException` 分支改为解析 AD 扩展错误码（`data 52e`=密码错误、`data 525`=账号不存在、`data 532/533/701/775`=密码过期/禁用/过期/锁定），不再统一 `return false`
  - 多域尝试时优先保留信息量更高的失败原因（如密码错误），"账号不存在"优先级最低，避免被更具体的错误覆盖
- `BLLRemote/System/ObjectBLL.cs`：`Login()` 捕获 `IsUserLoggedIn` 抛出的异常，`ActiveDirectoryUserNotFoundException` 维持原有"用户不存在"提示，其余异常（密码错误等）直接提示密码不正确，不再误报"用户不存在"
- `CrownbioHubase/Web.config`（未纳入版本控制，需手动同步到部署环境）：`configSections` 新增 `ldapConfigurationCn` 节声明，并新增对应的 `<ldapConfigurationCn .../>` 节点（`server=172.30.0.1`，`domain=crownbio.cn`，`directoryPath=DC=crownbio,DC=cn`）

---

# 2026.06.23 (4)

## 修复 Person.ashx.cs SQL 注入（C1 第三批）

全文 76+ 处 USER_INPUT `.Clause` 字符串拼接改为参数化查询，主要涉及：

- `SaveUserColumns`：`userLogin.USER_ID` / `Table` → `@scUserId` / `@scTable`
- `deleteMuPrime`：`delMuPrime_ID` → `@delMuPrimeId`
- `CancelWithDraw` / `ConfirmWithDraw` / `GotoWithDraw`：动态 IN 参数 `@twId1_N` / `@twId2_N` / `@ssIdN`
- `btnSaveLocation` / `SetMaps_location` / `edit_Locations` / `Remove_ModelTree_Node` / `delete_ModelTree_Node` / `Remove_Locations` / `delete_location` / `SaveLocations_Name` / `edit_locationName` / `CopyLocations` / `copyChild_location`
- `SavePharmacology_Effect`：`hfTreeID` / `hfEffectID` → `@pharmTreeId` / `@pharmEffectId`
- `getTableDisplayColumns`：`Table` → `@tblName`
- `MoveToSubproject`：`hfSubProject` / `hfRequest_id` → `@subproj` / `@reqId`
- `MoveToStudyDesign`：`Monitor_id` / `cbxToProject` / 动态 IN `cbxToModelID` → `@monId` / `@cbxProj` / `@midN`；`Monitor_id` 第二处 → `@sdMonId`
- `SaveBooking`：`rid`、revival/animal/doi/monitor 分支、`FurtherExpanding` 等 20+ 个参数
- `SaveRequest`：`hfProjNum` / `hfRequest_id` → `@srProjNum` / `@srReqId`；动态 NOT IN `editModel_ID`
- `deleteStudy`：动态 IN `hfStudy_id` → `@dsIdN`
- `DeleteMonitor`：动态 IN `hfMonitor_id` → `@monIdN`
- `deleteNewModel`：`delNewModel_ID` → `@delNewModelId`
- `deleteSpecimenStocks`：动态 IN `delSpecimen_Stock_ID` → `@sstkIdN`
- `deleteValidation` / `deleteEndModels` / `deleteValidationStatus_Huprime` / `deleteRevival` / `deleteGeneticTest` / `deleteValidationStatus_Hukime` / `deleteRoutineMaintain` / `deleteRequest`：各自 ID 字段参数化
- `SaveAnimal_Handover`：`hfMid` / `hfRid` → `@ahMid` / `@ahRid`（ANIMAL_HANDOVER、子查询）
- `pl4`（PROJECT_MONITOR）：`hfMid` / `hfRid` → `@pl4Mid` / `@pl4Rid`
- `SavePiggybacked`：`hfMid` / `hfRid` → `@pbMid` / `@pbRid`
- `SavePM_Edit`：`hfRequest_id` → `@pmEditReqId`；后续 `hfRequest_id` → `@pl1ReqId`
- `Complete_study`：`hfMonitor_id` → `@csMonId`
- `SaveMonitorPM_edit`：`hfMonitor_id` → `@pmEditMonId`
- `SaveMonitorJSD_edit`：`hfMonitor_id` → `@jsdEditMonId`
- `SaveRoutineMaintain` / `SaveValidation` / `SaveNewModel` / `SaveEndModels` / `SaveRevival` / `SaveGeneticTest` / `SaveValidationStatus_Huprime` / `SaveValidationStatus_Hukime`：`decimal pid` → `@rmPid` / `@valPid` / `@nmPid` / `@emPid` / `@rvPid` / `@gtPid` / `@vshpPid` / `@vshkPid`（DbType.Decimal）
- `Save_SpecimenStocks`：`decimal pid` → `@ssPid`（DbType.Decimal）
- 导入方法：`lists[0]` → `@atMid1` / `@atMid2`；`lists[5]` → `@importProjNum`
- `Save_SpecimenStocks`：`aa` (animal_id) → `@aaAnimalId`
- `getDDLtxtSource`：`ddlname` → `@ddlName`

---

# 2026.06.23 (3)

## 修复 UserFunction.ashx.cs SQL 注入（C1 第二批）
- `SaveDropDownList`：`hfddlID` → `@ddlId`
- `DeleteUser`：`uid` (USER_ID) → `@userId`
- `DeleteRole`：`uid` (roleID) → `@roleId`
- `EditUser`：`uid` (User_ID) → `@editUserId`
- `ShowUser`：子查询中 `id` (USER_ID) → `@showUserId`（额外发现，来自 request）
- `ReturnPRO_SYS_USER`：子查询中 `user.USER_ID` → `@roleUserId`（一致性修复）

---

# 2026.06.23 (2)

## 修复登录接口 SQL 注入（C1 首批）
- `BLLRemote/System/ObjectBLL.cs`：`Login()` 和 `LoginSSO()` 中 6 处 `.Clause` 字符串拼接改为参数化查询
  - `email = '...'` → `email = @loginEmail` + `ParamData`
  - `USER_CODE = '...'` → `USER_CODE = @loginCode` + `ParamData`
  - `EMAIL = '...'`（AD 分支）→ `EMAIL = @adEmail` + `ParamData`

---

# 2026.06.23

## 更新替换中文逗号和分号
```
.DROPDOWNLIST_CONTEXT.Split(';')
→ .DROPDOWNLIST_CONTEXT.Split(new char[] { ';', '；' }, StringSplitOptions.RemoveEmptyEntries)

.DROPDOWNLIST_CONTEXT.Split(',')
→ .DROPDOWNLIST_CONTEXT.Split(new char[] { ',', '，' }, StringSplitOptions.RemoveEmptyEntries)

nodes.Split(',')
→ nodes.Split(new char[] { ',', '，' }, StringSplitOptions.RemoveEmptyEntries)
```

## 邮件地址更新
- `SendEmail.cs`：所有外发邮件新增 BCC 至 `runjun.jia@crownbio.com`
- `Person.ashx.cs`：新 HuData Request 通知邮件收件人由 `lijun@crownbio.com` 改为 `runjun.jia@crownbio.com`
- `ToExport.cs`、`webAPItest.aspx`、`userLogin.ashx.cs`：测试邮件地址同步由 `lijun@crownbio.com` 改为 `runjun.jia@crownbio.com`
