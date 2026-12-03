# HuData 安全加固：部署与运维清单

对应 12 项措施。代码层面（①–④）已在仓库中完成；⑤–⑫ 需要在发布流程、服务器、数据库上执行，脚本在本目录。

| # | 措施 | 状态 | 位置 |
|---|------|------|------|
| ① | SQL 参数化 | 代码已改 | `Common/SqlSafe.cs`，各 .ashx/.aspx.cs、BLL/DAL |
| ② | 上传：先登录、白名单、网站目录外、防穿越 | 代码已改 | `CrownbioHubase/CommonClass/SafeUpload.cs`，`Global.asax.cs` |
| ③ | 跳转参数只允许本公司域名 | 已检查，无此类参数 | 见下文 |
| ④ | 删除旧页面/测试页面 | 已删除 | 见 ChangeLogs.md |
| ⑤⑥ | WebShell 扫描、发布前后各扫一次、复查脚本 | 脚本已提供 | `Scan-WebShell.ps1`、`Verify-Deployment.ps1` |
| ⑦⑧ | 独立低权限账号、禁用 sa、关闭危险功能 | 脚本已提供，需 DBA 执行 | `DB-Hardening.sql` |
| ⑨ | 定期检查 sysadmin 与新登录名 | 脚本已提供，需配置作业 | `DB-Audit.sql` |
| ⑩⑪ | 上传目录只读、关闭详细错误/trace/目录浏览 | Web.config 片段，需同步到服务器 | 下文第 2 节 |
| ⑫ | 独立应用池账号 | 已是（确认上传目录权限即可） | 下文第 3 节 |

## 1. 发布流程（⑤ ⑥）

1. **发布前扫描仓库**：`.\Deploy\Security\Scan-WebShell.ps1 -Path .`，结果必须为 OK。
2. **用“删除现有文件”方式发布**：`FolderProfile.pubxml` 已改为 `DeleteExistingFiles=true`。原来是 false，已删除的页面和混进发布目录的后门会一直留在发布包里，随下次发布被带回服务器。
3. **扫描发布包并生成基线**：
   `.\Scan-WebShell.ps1 -Path <发布目录> -WriteBaseline <发布目录>.baseline.json`
4. **服务器上不要“覆盖复制”**：先清空网站目录（保留服务器上的 Web.config），再复制发布包。上传目录已移到网站目录外，清空网站目录不会丢上传文件。
5. **发布后复查**（在服务器上运行，并从另一台机器再跑一次第 5 项）：
   `.\Verify-Deployment.ps1 -BaseUrl https://hudata.crownbio.com -SitePath D:\WebSites\HuData -Baseline <基线文件>`
   这个脚本会检查：匿名访问所有 .ashx 都返回 401；匿名上传被拒绝；旧页面都返回 404；trace.axd、详细错误、目录浏览都已关闭；Web.config 关键项；上传目录在网站目录外；最后再做一次 WebShell 扫描，并和基线比对。
6. 之后**每周**跑一次 `Verify-Deployment.ps1`（可配成计划任务），发现基线以外新增或被改动的 .aspx/.ashx/.dll/.config 时立即排查。

## 2. 服务器 Web.config 必须包含的设置（⑩ ⑪）

Web.config 不在仓库里（.gitignore），**请把下列内容同步到服务器上的 Web.config**。本地 Web.config 已按此修改，可以对照。

```xml
<appSettings>
  <!-- 上传目录，必须在网站目录之外；为空时使用网站目录同级的 HudataUploads -->
  <add key="UploadRoot" value="D:\WebData\HudataUploads" />
</appSettings>

<system.web>
  <compilation debug="false" targetFramework="4.8.1">...</compilation>
  <trace enabled="false" localOnly="true" pageOutput="false" />
  <customErrors defaultRedirect="~/Error.aspx" mode="RemoteOnly" redirectMode="ResponseRewrite" />
  <!-- sessionState 上不要保留 sqlConnectionString（原来写有 sa 密码，StateServer 模式下根本不用） -->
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

<!-- 网站内残留的上传/文件目录：只读、只允许表格文件 -->
<location path="UploadUser">
  <system.webServer>
    <handlers accessPolicy="Read" />
    <security><requestFiltering><fileExtensions allowUnlisted="false">
      <add fileExtension=".xls" allowed="true" /><add fileExtension=".xlsx" allowed="true" /><add fileExtension=".csv" allowed="true" />
    </fileExtensions></requestFiltering></security>
  </system.webServer>
</location>
<location path="File"> 同上，另外允许 .pdf </location>
```

IIS 管理器中再确认一遍：
- 站点及 `UploadUser`、`File` 目录的“处理程序映射 → 编辑功能权限”只勾选“读取”，不勾选“脚本”和“执行”。
- 站点的“目录浏览”为禁用，“错误页”设置为“本地请求详细错误，远程请求自定义错误”。
- **服务器上原 `UploadUser` 目录中的历史文件**：先用 `Scan-WebShell.ps1 -Path <站点>\UploadUser` 扫描，确认没有问题后再移到网站目录外归档或删除。

## 3. 上传目录与应用池账号（② ⑫）

- 新上传文件保存在 `UploadRoot`（默认网站目录同级的 `HudataUploads\`），子目录为 `tempFile`、`UploadUser`、`Husbandry`。
- 需要给应用池账号（`IIS AppPool\<池名>`）该目录的**修改**权限；**不要**把这个目录配置成任何站点或虚拟目录。
- 网站目录本身对应用池账号只给**读取**权限（日志 ServerLog.txt 如果写在网站目录里，就单独给该文件写权限，或把 log4net 路径改到网站目录外）。

## 4. 数据库（⑦ ⑧ ⑨）

1. DBA 执行 `DB-Hardening.sql`：建立 `hudata_app` 账号（只有 db_datareader、db_datawriter 和 EXECUTE 权限），关闭 xp_cmdshell / OLE / CLR / 外部脚本 / Ad Hoc Distributed Queries，禁用 sa。
2. 把服务器 Web.config 的连接字符串改为 `hudata_app`，然后用 `Verify-Deployment.ps1` 和页面实际操作验证。
3. 把 `DB-Audit.sql` 配成每周执行的 SQL Agent 作业，结果发给管理员。

**仍需数据库端修复**：
- 34 个 `GetdgXxx` 存储过程用 `exec(@str)` 执行网站拼好的 WHERE 子句。代码中这些子句的值已经全部通过 `SqlSafe.Str/Like/Int/Date` 编码成安全字面量，但要做到真正的参数化，需要把这些过程改成 `sp_executesql` 加参数。
- `GetAnimalStatus`、`GetAnimalStatus_API`、`getProjectBooking`、`getProjectBooking_Total`、`GetProjectMonitor-2`、`GetRequestPart2-2` 在过程内部把参数拼进动态 SQL。已在 `ojbReportRule.GetGrid` 中统一对这几个过程的参数做转义；本地测试确认，原来传入 `x' or 1=1 --` 会返回全部 54,998 行，修复后返回 0 行。建议同样改成 `sp_executesql`。

## 5. 检查结论与遗留事项

- **③ 跳转参数**：本站服务端没有 backurl / returnurl / redirect 一类参数，没有 `Response.Redirect(请求参数)`；登录后的跳转地址都是写死的站内页面。本站没有开放跳转。重置密码邮件中的链接取自配置 `HudataSiteUrl`，不使用 Host 头。
- **本次通报中的 CellViabilityAPI、IC50Upload、GetToken、RegisterOld** 在本仓库中都不存在（应属于其它站点）。本仓库与本地发布目录中也没有发现 GeorgHello、`Request.Form["pwd"]`、ProcessStartInfo、cmd.exe 等 WebShell 特征。
- **未改动、建议后续处理**：
  - `/actionapi/Hudata/getAnimalBooking`、`/actionapi/Hudata/getDropdownlist` 仍可匿名 GET（返回动物状态、下拉配置数据）。加上 X-API-Key 会影响现有外部调用方，需要确认调用方后再加。
  - 各 .ashx 现在都要求登录，但多数删除/修改接口不校验角色权限：任何已登录用户（包括审批通过的外部客户）都可以调用。建议按功能权限（`ojbReportRule.GetUserFunctions2`）补充校验。
  - Web.config 中 `Access-Control-Allow-Origin: *` 建议删除或改为具体域名。
  - Respond.aspx、StorageMaps.aspx 等处把请求参数直接输出到 JS 中，存在 XSS 风险。
