# HuData 服务器部署与运维记录

用途：记录服务器上做过的重要操作（目录、权限、配置、数据库），**更换服务器或重建环境时按本文从头执行一遍**。
以后在服务器上做了新的操作，请在最后的“操作日志”里追加一条。

安全加固的背景和原因见 `Deploy/Security/SECURITY-HARDENING.md`。本文只写“做什么、怎么做”。

## 一键执行脚本

第 1、2、4 节（目录与权限、Web.config 的 UploadRoot 和日志路径、归档旧目录、移动日志）已合成脚本 `Deploy/Security/Server-PostDeploy.ps1`。
把整个 `Deploy\Security` 目录复制到服务器，用**管理员身份**的 PowerShell 执行：

```powershell
cd <复制到的目录>\Security
# 如提示“禁止运行脚本”：Set-ExecutionPolicy -Scope Process Bypass

# 1) 先检查：只显示将要做的改动，不修改任何东西
.\Server-PostDeploy.ps1

# 2) 确认无误后执行（-RemoveUsersAcl 去掉上传/日志目录继承的 Users 权限；-BaseUrl 时最后自动运行复查）
.\Server-PostDeploy.ps1 -Apply -RemoveUsersAcl -BaseUrl https://<站点地址> -Baseline <路径>\wwwroot.baseline.json
```

- 路径不同时用参数指定：`-SitePath`、`-UploadRoot`、`-LogDir`、`-ArchiveDir`、`-AppPool`。
- 自动对上传目录设置“禁止应用池账号执行文件”（1.2b），不需要额外参数。
- 第一步先做 WebShell 扫描，发现可疑文件会立即停止，不做任何改动。
- 修改 Web.config 前自动备份为 `Web.config.bak-<时间>`，只改 UploadRoot 和 log4net 路径两处，其余内容不变。
- 可重复执行，已完成的步骤会跳过；执行记录保存在 `<日志目录>\PostDeploy-<时间>.log`。
- 第 3 节 IIS 设置和第 5 节数据库仍需手工完成。

---

## 0. 环境约定

| 项目 | 值 | 说明 |
|---|---|---|
| 网站物理路径 | `D:\HuData\wwwroot` | IIS 站点 → 基本设置 → 物理路径 |
| 应用程序池 | `hudata` | 账号为 `IIS AppPool\hudata`，独立应用池 |
| 上传目录 | `D:\HuData\HudataUploads` | **必须在网站目录之外**，不能配置为站点/虚拟目录 |
| 日志目录 | `D:\HuData\Logs` | 原来 `ServerLog.txt` 在网站目录里，可被直接下载 |
| 归档目录 | `D:\HuData\Archive_<日期>` | 从网站目录移出的旧文件 |
| .NET | Framework 4.8.1 | |
| 会话 | StateServer（`aspnet_state` 服务需设为自动启动） | |

新服务器路径不同时，下文命令中的路径一起替换。

---

## 1. 创建目录并授权（管理员 PowerShell）

```powershell
# 1.1 上传目录（程序会自动创建子目录 tempFile、UploadUser、Husbandry）
mkdir D:\HuData\HudataUploads
icacls "D:\HuData\HudataUploads" /grant "IIS AppPool\hudata:(OI)(CI)M"

# 1.2 可选加固：去掉从 D 盘继承的 BUILTIN\Users 权限（其中 AD/WD 允许本机任何用户在此新建文件）
icacls "D:\HuData\HudataUploads" /inheritance:d
icacls "D:\HuData\HudataUploads" /remove:g "BUILTIN\Users"

# 1.2b 禁止应用池账号执行上传目录中的文件（(OI)(IO) 只作用于文件，不影响进入目录和读写文件；已有文件同时生效）
icacls "D:\HuData\HudataUploads" /deny "IIS AppPool\hudata:(OI)(IO)(X)"

# 1.3 日志目录
mkdir D:\HuData\Logs
icacls "D:\HuData\Logs" /grant "IIS AppPool\hudata:(OI)(CI)M"

# 1.4 检查：应看到 IIS APPPOOL\hudata:(OI)(CI)(M)；上传目录还应看到 IIS APPPOOL\hudata:(OI)(IO)(DENY)(X)
icacls "D:\HuData\HudataUploads"
icacls "D:\HuData\Logs"
```

说明：
- `(OI)(CI)`：权限继承到子目录和文件。`M`：修改（读、写、删除），程序需要删除旧文件，只给“写入”不够。
- 网站目录 `D:\HuData\wwwroot` 对应用池账号只需要**读取**权限，不要给写权限。
- 图形界面方式：右键目录 → 属性 → 安全 → 编辑 → 添加，位置选**本机**，输入 `IIS AppPool\hudata` → 检查名称 → 勾选“修改”。

---

## 2. 服务器 Web.config

Web.config 不在 git 仓库里（.gitignore），**换服务器时从旧服务器复制，再逐项核对下面的设置**。
完整片段见 `Deploy/Security/SECURITY-HARDENING.md` 第 2 节。

```xml
<appSettings>
  <add key="UploadRoot" value="D:\HuData\HudataUploads" />

  <!-- 2026-12-16 CBUK 站点隔离：三个 key 必须与仓库里的 CrownbioHubase/Web.config 一致。
       UserViewRight / UserEditRight 少了 CBUK 项，CBUK 角色会打不开页面（跳 Error.aspx）；
       SiteRegions 缺失则位置树过滤失效（SiteScope 取不到站点与部门节点的对应关系）。 -->
  <add key="UserViewRight" value="view;CBSD view only;CBNC view only;CBSG view only;CBUK view only" />
  <add key="UserEditRight" value="edit;CBSD edit only;CBNC edit only;CBSG edit only;CBUK edit only;PM-edit" />
  <add key="SiteRegions" value="CBSD:PDX-SD;CBSG:PDX-SG;CBNC:PDX-NC;CBUK:PDX-UK" />
</appSettings>

<system.web>
  <compilation debug="false" targetFramework="4.8.1">...</compilation>
  <trace enabled="false" localOnly="true" pageOutput="false" />
  <customErrors defaultRedirect="~/Error.aspx" mode="RemoteOnly" redirectMode="ResponseRewrite" />
  <!-- sessionState 上不要写 sqlConnectionString（原来含 sa 密码） -->
</system.web>

<system.webServer>
  <httpErrors errorMode="DetailedLocalOnly" />
  <directoryBrowse enabled="false" />
  <handlers>
    <remove name="TraceHandler-Integrated" />
    <remove name="TraceHandler-Integrated-4.0" />
  </handlers>
  <security><requestFiltering><requestLimits maxAllowedContentLength="136314880" /></requestFiltering></security>
</system.webServer>

<!-- UploadUser、File 目录：只读，只允许表格/文档 -->
<location path="UploadUser"> ... handlers accessPolicy="Read" ... </location>
<location path="File"> ... </location>
```

log4net 日志路径改到网站目录外：

```xml
<file value="D:\HuData\Logs\ServerLog.txt" />
```

连接字符串：使用低权限账号 `hudata_app`，**不要用 sa**（见第 5 节）。

---

## 3. IIS 设置

- 应用程序池 `hudata`：.NET CLR v4.0，集成模式，标识 `ApplicationPoolIdentity`。
- 站点 → 目录浏览：**禁用**。
- 站点 → 错误页 → 编辑功能设置：**本地请求详细错误，远程请求自定义错误**。
- 站点及 `UploadUser`、`File` 目录 → 处理程序映射 → 编辑功能权限：只勾选“读取”，不勾选“脚本”“执行”。
- `D:\HuData\HudataUploads`、`D:\HuData\Logs` **不要**添加为虚拟目录。
- Windows 服务 `ASP.NET State Service`（aspnet_state）：启动类型设为自动。

---

## 4. 网站目录清理（2026-12-03 检查结论）

`D:\HuData\wwwroot` 下各目录：

| 目录 | 处理 |
|---|---|
| `App_Data` `bin` `Common` `HuData` `images` `site_media` `File` `NavBar` | 保留（程序在用；`File` 是下载模板） |
| `DBtable` `template` `UserControls` | 不在项目和发布包中 → 扫描后移到归档目录 |
| `UploadUser` | 新程序不再写入（上传改到 HudataUploads） → 扫描后移到归档目录 |
| `ServerLog.txt` | 移到 `D:\HuData\Logs` |

```powershell
# 先扫描（脚本在仓库 Deploy\Security，复制到服务器执行）
.\Scan-WebShell.ps1 -Path D:\HuData\wwwroot

# 确认无问题后归档
mkdir D:\HuData\Archive_20261203
Move-Item D:\HuData\wwwroot\DBtable, D:\HuData\wwwroot\template, D:\HuData\wwwroot\UserControls, D:\HuData\wwwroot\UploadUser D:\HuData\Archive_20261203\
Move-Item D:\HuData\wwwroot\ServerLog.txt D:\HuData\Logs\
```

**新服务器上**：网站目录只放发布包内容加 Web.config，不要把旧服务器的这些目录复制过去。

---

## 5. 数据库（DBA 执行）

1. 执行 `Deploy/Security/DB-Hardening.sql`：
   - 建立登录名 `hudata_app`（只有 db_datareader、db_datawriter、EXECUTE）。密码现场生成，保存在密码管理工具中，**不要写进仓库**。
   - 关闭 xp_cmdshell、Ole Automation、CLR、外部脚本、Ad Hoc Distributed Queries。
   - 禁用 sa。
2. Web.config 连接字符串改为 `hudata_app`。
3. 把 `Deploy/Security/DB-Audit.sql` 配置成每周执行的 SQL Agent 作业（检查 sysadmin 成员、新登录名、危险配置）。

---

## 6. 发布流程

1. 发布前扫描仓库：`.\Deploy\Security\Scan-WebShell.ps1 -Path .`，必须为 OK。
2. Visual Studio 用 `FolderProfile` 发布（已设置“删除现有文件”）。
3. 扫描发布包并生成基线：
   `.\Scan-WebShell.ps1 -Path <发布目录> -WriteBaseline <发布目录>.baseline.json`
4. 服务器上：备份 Web.config → 清空 `D:\HuData\wwwroot` → 复制发布包 → 放回 Web.config。
   上传文件在网站目录外，清空网站目录不会丢失。
5. 发布后复查：
   `.\Verify-Deployment.ps1 -BaseUrl https://<站点地址> -SitePath D:\HuData\wwwroot -Baseline <基线文件>`
   “详细错误页”一项需要从另一台机器再运行一次。
6. 每周运行一次 `Verify-Deployment.ps1`（可配成计划任务）。

---

## 7. 迁移到新服务器的检查清单

- [ ] 安装 IIS、ASP.NET 4.8.1；启动 aspnet_state 服务并设为自动
- [ ] 建应用程序池 `hudata` 和站点，物理路径 `D:\HuData\wwwroot`
- [ ] 第 1 节：建目录、授权
- [ ] 复制旧服务器 `D:\HuData\HudataUploads` 的全部内容到新服务器同一路径（历史上传文件）
- [ ] 第 2 节：复制并核对 Web.config（UploadRoot、log4net 路径、连接字符串）
- [ ] 第 3 节：IIS 设置
- [ ] 第 6 节：发布、扫描、复查
- [ ] 登录网站，在 Revival 页面导入一个 Excel，确认 `D:\HuData\HudataUploads\tempFile\` 生成新文件
- [ ] 访问 `/ServerLog.txt`、`/trace.axd`，应为 404 或拒绝
- [ ] 安装每日安全检查：`Deploy/DailyCheck/README.md`，配置文件从旧服务器复制
- [ ] 数据库服务器也更换时：第 5 节

---

## 8. 操作日志

| 日期 | 操作 | 执行位置 | 状态 |
|---|---|---|---|
| 2026-12-02 | 代码安全加固（SQL 参数化、上传加固、统一登录校验、删除旧页面），新增 Deploy/Security 脚本 | 仓库 | 已完成 |
| 2026-12-03 | 创建 `D:\HuData\HudataUploads`，`icacls` 授予 `IIS AppPool\hudata` 修改权限 `(OI)(CI)M` | 服务器 | 已完成，已核对 icacls 输出 |
| 2026-12-03 | 去掉 HudataUploads 的 `BUILTIN\Users` 继承权限（1.2） | 服务器 | 已完成（用户确认） |
| 2026-12-03 | Web.config 加入 `UploadRoot`，关闭 debug/trace/详细错误/目录浏览 | 服务器 | 已完成（用户确认） |
| 2026-12-03 | 扫描并归档 `DBtable` `template` `UserControls` `UploadUser` 到 `D:\HuData\Archive_20261203` | 服务器 | 已完成（用户确认） |
| 2026-12-03 | 建 `D:\HuData\Logs` 并授权，移动 ServerLog.txt，修改 log4net 路径 | 服务器 | 已完成（用户确认） |
| 2026-12-03 | 数据库执行 DB-Hardening.sql，连接字符串改为 hudata_app | 数据库 | 已完成（用户确认） |
| 2026-12-03 | git 仓库删除 `CrownbioHubase/UploadUser` 下 15 个上传文件，并用 `git filter-repo` 从全部历史中清除，强制推送 `github/master`（之前的提交哈希全部改变，其它克隆需重新克隆） | 仓库 | 已完成 |
| 2026-12-03 | 发布版本（Release，10:51 打包）：WebShell 扫描通过，生成基线 `wwwroot.baseline.json`；已部署到服务器 | 本地 + 服务器 | 已完成 |
| 2026-12-03 | 新增 `Deploy/Security/Server-PostDeploy.ps1`（第 1、2、4 节一键执行脚本） | 仓库 | 已完成 |
| 2026-12-03 | 服务器上运行 `Verify-Deployment.ps1`（并从另一台机器再运行一次“详细错误页”检查）；在 Revival 页面导入 Excel，确认写入 `HudataUploads	empFile` | 服务器 | 待确认 |
| 2026-12-03 | `DB-Audit.sql` 配置为每周执行的 SQL Agent 作业 | 数据库 | 待确认 |
| 2026-12-04 | 发布版本（Release，19:29 打包）：界面美化（登录页动态背景、Sign In With Microsoft、Header/Footer/菜单、MyCrown 图标、内容区/表格/Loading 样式）；发布包 WebShell 扫描通过，更新基线 `wwwroot.baseline.json`；已部署到服务器 | 本地 + 服务器 | 已完成（用户确认） |
| 2026-12-07 | 发布版本（Release，10:12 打包）：会话超时页 `ErrorMsg.aspx`、无权限/出错页 `Error.aspx` 美化；发布包 WebShell 扫描通过，更新基线 `wwwroot.baseline.json`；已部署到服务器 | 本地 + 服务器 | 已完成（用户确认） |
| 2026-12-21 | `Server-PostDeploy.ps1` 新增：禁止 `IIS AppPool\hudata` 执行 HudataUploads 中的文件（1.2b，`icacls /deny (OI)(IO)(X)`） | 仓库 | 已完成 |
| 2026-12-21 | 服务器上执行 1.2b（或重新运行 `Server-PostDeploy.ps1 -Apply`），核对 icacls 输出含 `(OI)(IO)(DENY)(X)`，并在 Revival 页面导入一个 Excel 确认上传正常 | 服务器 | 待确认 |
| 2026-12-23 | 新增 `Deploy/DailyCheck`（每日安全日报 + 每 5 分钟实时告警） | 仓库 | 已完成 |
| 2026-12-23 | 服务器上安装 DailyCheck（`D:\Task Scheduler\DailyCheck`），已收到日报；备份 `HuData_backup_20261223.bak` 已核对上传 S3，大小一致 | 服务器 | 已完成 |
| 2026-12-23 | 发布版本（Release，19:15 打包）：登录记录存用户真实 IP（`ClientIp.cs`）；已核对 `SYS_USER_LOG` 新记录为真实 IP | 本地 + 服务器 | 已完成 |
| 2026-12-23 | IIS 日志加 `X-Forwarded-For` 字段（命令见 `Deploy/DailyCheck/README.md` 安装第 5 步） | 服务器 | 已完成（用户确认） |

执行完“待确认”的项后，请把状态改为“已完成”并写上日期。
