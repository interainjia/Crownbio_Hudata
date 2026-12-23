# HuData 网站安全性每日提醒

按《网站安全性每日提醒.md》（`999-Security` 目录）第 2 节实现，参考 LVPD 的 `tools/dailycheck`。**状态：2026-12-23 已在服务器上安装。**

| 计划任务 | 频率 | 做什么 |
|---|---|---|
| `HuData-DailyCheck` | 每天 08:00（北京时间） | 查全部 9 项并发日报，全部正常也发。没收到就说明任务本身有问题 |
| `HuData-RealtimeCheck` | 每 5 分钟 | 网站打不开 / 服务停止 / 数据库连不上 / 磁盘 > 95% 立即告警；没恢复每 4 小时再提醒，恢复后通知一次。同时采样 CPU、内存，并补发没发出去的邮件 |

脚本只读，不改站点、数据库和封禁规则。**查不到或没配置的项目报 🟡，不会显示成正常。**

## 每项怎么查

| # | 检查项 | 数据来源和判断 |
|---|---|---|
| 1 | 存储空间 | 所有本地磁盘，> 85% 🟡，> 95% 🔴 |
| 2 | HTTPS 证书 | 连接 443 取线上实际使用的证书，≤ 30 天 🟡，≤ 7 天 🔴；域名或证书链不对 🔴 |
| 3 | IP 黑名单 | IIS“IP 地址和域限制”和 Windows 防火墙入站阻止规则，与上一次日报对比：有新增 🟡；公司出口 IP 被封、解封后又被封 🔴 |
| 4 | 数据库备份 | 24 小时内没有新文件、0 KB、压缩包损坏、没上传 S3 或大小不一致 🔴；比上一份小 30% 以上 🟡。`.bak` 只查文件头，完整性靠每月恢复测试 |
| 5 | 网站访问 | 访问登录页 3 次取中位数，> 5 秒 🟡；打不开、5xx、或返回 200 但内容不是登录页 🔴 |
| 6 | 登录 | 单个 IP 失败 > 20 次 🟡；陌生 IP 登录成功、多次失败后成功、出现未知管理员 🔴 |
| 7 | 关键服务 | IIS、`aspnet_state`、应用池 `hudata` 停止，或数据库连不上 🔴；24 小时内重启过 🟡 |
| 8 | CPU / 内存 | 连续 3 个采样（约 10 分钟）> 85% 🟡，> 95% 🔴 |
| 9 | 错误日志 | IIS 日志 5xx、程序未处理异常（事件 ID 1309）分别超过前 7 天平均的 2 倍且 ≥ 20 次 🟡；`ServerLog.txt` 里数据库连接失败 ≥ 10 次 🔴，1–9 次 🟡 |

- **HuData 没有自动封禁 IP**，第 3 项只反映手工加的规则；AWS 负载均衡 / WAF 上的封禁看不到。
- **登录失败次数是估算值**：登录失败时接口也返回 200，`SYS_USER_LOG` 只记成功登录，所以用“IIS 日志里的登录请求数 − 登录成功数”计算。
- **网站前面有 AWS 负载均衡**（`10.200.226.0/24`，配置 `Login.BalancerIps`），服务器直接看到的来源是它的内网 IP。真实 IP 在请求头 `X-Forwarded-For` 里，下面两步都做完，第 6 项按 IP 的判断才有效；没做完时日报会报 🟡：
  1. 发布带 `CommonClass/ClientIp.cs` 的网站版本，登录记录 `SYS_USER_LOG` 才会存真实 IP。
  2. IIS 日志加上 `X-Forwarded-For` 字段（见“安装”第 5 步）。
- 两步做完后的头几天，`SYS_USER_LOG` 里没有老用户的真实 IP 历史，陌生 IP 误报会很多，可以先把 `Login.NewIpLevel` 设为 `yellow`。
- **陌生 IP** 指近 90 天没有登录过的公网 IP，公司出口 IP 除外。误报多时把 `Login.NewIpLevel` 改成 `yellow`。
- **管理员**指 `IS_ADMIN = 'Y'` 或有 `Admin` 角色的可用账号。首次运行时自动记录，请核对第一封日报里列出的账号。以后新增管理员，确认后运行一次 `DailyCheck.ps1 -AcceptAdmins`，否则每天报 🔴。
- 检查在服务器本机上运行：整台服务器宕机或外网断开时发不出告警。

## 安装（服务器，管理员 PowerShell，5.1 即可）

1. 把 `Deploy\DailyCheck` 拷到服务器，运行 `powershell -ExecutionPolicy Bypass -File .\Install-DailyCheckTask.ps1`。默认装到 `D:\Task Scheduler\DailyCheck`（只有管理员和 SYSTEM 能访问）。
2. 编辑 `D:\Task Scheduler\DailyCheck\dailycheck.config.json`：
   - `Mail.To`：收件人，如 `[ "name@example.com" ]`
   - `Backup.Dir`：备份目录 `D:\\DB\\DB_Backup`（反斜杠写两个，结尾不加）。`Backup.Patterns` 默认 `HuData_backup_*.bak`，有多个库时每个库写一条
   - `Backup.S3`：`Bucket`、`Prefix`、`Region`、`CredentialsFile`。任务以 SYSTEM 运行，用不了个人账号的 AWS 凭证
   - 数据库装在本机时，`Services` 里加上 SQL Server 的服务名（默认实例是 `MSSQLSERVER`）
3. 试跑，不发信：`powershell -ExecutionPolicy Bypass -File "D:\Task Scheduler\DailyCheck\DailyCheck.ps1" -Mode Daily -DryRun`
4. 正式跑一次，确认收到邮件：`schtasks /run /tn HuData-DailyCheck`
5. IIS 日志加上真实 IP 字段。站点 ID 是 2（日志目录 `W3SVC2`）。之后 IIS 会另写一个 `u_ex*_x.log`，脚本能自动识别：

   ```powershell
   Import-Module WebAdministration
   $site = Get-Website | Where-Object { $_.Id -eq 2 }; $site.Name   # 先确认是 HuData
   Add-WebConfigurationProperty -PSPath 'MACHINE/WEBROOT/APPHOST' -Filter "system.applicationHost/sites/site[@name='$($site.Name)']/logFile/customFields" -Name '.' -Value @{ logFieldName = 'X-Forwarded-For'; sourceName = 'X-Forwarded-For'; sourceType = 'RequestHeader' }
   ```

数据库连接串、发信配置、网站日志路径从站点 Web.config 读取，IIS 日志目录从 IIS 配置读取，不用另填。

服务器如果从内部访问不了 `https://hudata.crownbio.com`，试跑时第 2、5 项会报 🔴，要先解决解析或网络，否则实时告警会误报。

## 日常

- 每次运行的记录：安装目录下的 `run.log`。
- 发布或停机维护前先 `schtasks /change /tn HuData-RealtimeCheck /disable`，完成后 `/enable`。
- 改脚本后运行测试：`pwsh Deploy\DailyCheck\tests\Run-Tests.ps1`（开发机，需要 PowerShell 7 和 SQL Server LocalDB；用临时库，不会发信；约 1 分钟）。改 `ClientIp.cs` 后运行 `powershell -ExecutionPolicy Bypass -File Deploy\DailyCheck\tests\Test-ClientIp.ps1`。
