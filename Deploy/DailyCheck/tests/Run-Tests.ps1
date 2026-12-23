#requires -Version 7
<#
.SYNOPSIS
  DailyCheck 端到端测试：造假的 IIS 配置 / 日志 / 备份 / S3 / 网站 / 数据库，跑真实脚本，核对结果。
  默认用 Windows PowerShell 5.1（服务器上的计划任务用它）和 PowerShell 7 各跑一遍。
.NOTES
  - 都在临时目录里跑；收件人为空，不会真的发信，邮件内容从 mail-pending.json 里核对。
  - 需要本机 SQL Server LocalDB：建一个临时库 HuDataDailyCheckTest_xxx，跑完删掉，不碰其他库。
  - 证书用例要能访问 hudata.crownbio.com。
  退出码：0 全过 / 1 有失败 / 2 有跳过
#>
param([string[]]$Shells = @('powershell', 'pwsh'), [string]$SqlServer = '(localdb)\Local2025')
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
# 多个版本时各开一个进程同时跑（互不共用目录、端口、数据库），约 1 分钟
if ($Shells.Count -gt 1) {
    $runs = $Shells | ForEach-Object { Start-ThreadJob { param($f, $sh, $sql) $t = & pwsh -NoProfile -File $f -Shells $sh -SqlServer $sql 2>&1 | Out-String; [pscustomobject]@{ Text = $t; Code = $LASTEXITCODE } } -ArgumentList $PSCommandPath, $_, $SqlServer }
    $done = @($runs | Receive-Job -Wait -AutoRemoveJob)
    $done | ForEach-Object { Write-Host $_.Text }
    exit ($done.Code -contains 1 ? 1 : ($done | Where-Object Code -NE 0) ? 2 : 0)
}
Add-Type -AssemblyName System.Data
$src = Split-Path -Parent $PSScriptRoot
$script = "$src\DailyCheck.ps1"
$pass = 0; $fail = 0; $skip = 0
function Check($ok, $what) { if ($ok) { $script:pass++; Write-Host "  [PASS] $what" -ForegroundColor Green } else { $script:fail++; Write-Host "  [FAIL] $what" -ForegroundColor Red } }
function Invoke-Sql([string]$cs, [string]$sql) { $c = [Data.SqlClient.SqlConnection]::new($cs); try { $c.Open(); $k = $c.CreateCommand(); $k.CommandText = $sql; [void]$k.ExecuteNonQuery() } finally { $c.Dispose() } }

$id = [guid]::NewGuid().ToString('N').Substring(0, 8)
$root = Join-Path $env:TEMP "hudata-dailycheck-$id"
$dbName = "HuDataDailyCheckTest_$id"
$master = "Data Source=$SqlServer;Initial Catalog=master;Integrated Security=True;Pooling=False"
$cs = "Data Source=$SqlServer;Initial Catalog=$dbName;Integrated Security=True;Pooling=False"
$sevenZip = @("$env:ProgramFiles\7-Zip\7z.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
$now = Get-Date; $utc = $now.ToUniversalTime()

$site = $rtSite = $null
$port, $rtPort = 1..2 | ForEach-Object { [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0) } | ForEach-Object { $_.Start(); $_ } | ForEach-Object { $_.LocalEndpoint.Port; $_.Stop() }
function Start-FakeSite([int]$port, [int]$status = 200, [string]$body = '<script>url: "userLogin.ashx"</script>') {
    $http = [Net.HttpListener]::new(); $http.Prefixes.Add("http://localhost:$port/"); $http.Start()
    $job = Start-ThreadJob { param($h, $s, $b) while ($h.IsListening) { try { $c = $h.GetContext(); $c.Response.StatusCode = $s; $x = [Text.Encoding]::UTF8.GetBytes($b); $c.Response.OutputStream.Write($x, 0, $x.Length); $c.Response.Close() } catch { } } } -ArgumentList $http, $status, $body
    [pscustomobject]@{ Http = $http; Job = $job }
}
function Stop-FakeSite($s) { $s.Http.Stop(); $s.Http.Close(); $s.Job | Remove-Job -Force }

# 造一个场景目录；$edit 用来改配置
function New-Case([string]$name, [scriptblock]$edit, [string]$conn = $cs, [string]$ipSecurity = '') {
    $d = "$work\$name"; 'iis\W3SVC7', 'backup', 'www' | ForEach-Object { New-Item -ItemType Directory -Force "$d\$_" | Out-Null }
    @"
<configuration><appSettings><add key="GraphMailSenderAddress" value="x@test"/></appSettings>
<connectionStrings><add name="YLYConnectionstring" connectionString="$conn"/></connectionStrings>
<log4net><appender name="A"><file value="$d\ServerLog.txt"/></appender></log4net></configuration>
"@ | Set-Content "$d\www\Web.config"
    @"
<configuration><system.applicationHost><sites>
<site name="other" id="1"><application path="/"><virtualDirectory path="/" physicalPath="C:\other"/></application></site>
<site name="hudata" id="7"><application path="/"><virtualDirectory path="/" physicalPath="$d\www"/></application></site>
<siteDefaults><logFile directory="$d\iis"/></siteDefaults></sites></system.applicationHost>
<location path="other"><system.webServer><security><ipSecurity><add ipAddress="9.9.9.9"/></ipSecurity></security></system.webServer></location>
<location path="hudata"><system.webServer><security><ipSecurity>$ipSecurity</ipSecurity></security></system.webServer></location></configuration>
"@ | Set-Content "$d\apphost.config"
    '' | Set-Content "$d\ServerLog.txt"
    $c = (Get-Content -Raw "$src\dailycheck.config.json") -replace '(?m)^\s*//.*$', '' | ConvertFrom-Json
    $c | Add-Member ApplicationHostConfig "$d\apphost.config"
    $c.SitePath = "$d\www"; $c.DataDir = $d
    $c.Site.Url = "http://localhost:$port/HuData/Login.aspx"; $c.Site.CertPort = $port   # 不是 TLS，握手立即失败
    $c.Disk.YellowPct = 100; $c.Disk.RedPct = 100
    $c.Block.CheckFirewall = $false; $c.Services = @(); $c.AppPool = ''
    $c.Backup.Patterns = @('*'); $c.Backup.Dir = "$d\backup"; if ($sevenZip) { $c.Backup.SevenZip = $sevenZip }
    $c.Backup.S3.Bucket = 'test-bucket'; $c.Backup.S3.AwsExe = "$d\aws.ps1"
    $c.Realtime.ConfirmDelaySeconds = 1
    . $edit $c $d
    $c | ConvertTo-Json -Depth 8 | Set-Content "$d\cfg.json" -Encoding utf8
}
function Set-Iis([string]$d, [string[]]$rows) { @('#Fields: date time cs-method cs-uri-stem cs-uri-query c-ip cs(User-Agent) sc-status X-Forwarded-For') + $rows | Set-Content "$d\iis\W3SVC7\u_ex$($utc.ToString('yyMMdd')).log" }
function Row([string]$ip, [string]$path, [string]$query, [int]$status, [double]$hoursAgo = 1, [string]$ua = 'Mozilla/5.0', [string]$xff = '-') { "$($utc.AddHours(-$hoursAgo).ToString('yyyy-MM-dd HH:mm:ss')) POST $path $query $ip $ua $status $xff" }
function Set-Aws([string]$d, [string]$json, [int]$code = 0) { "Write-Output '$json'; exit $code" | Set-Content "$d\aws.ps1" }
function S3Obj([string]$key, [long]$size, [datetime]$t) { "{""K"":""$key"",""S"":$size,""T"":""$($t.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss'))+00:00""}" }
function Set-Metrics([string]$d, [double[]]$cpu) { $n = $cpu.Count; 0..($n - 1) | ForEach-Object { "$($now.AddMinutes(-5 * ($n - $_)).ToString('yyyy-MM-dd HH:mm:ss')),$($cpu[$_]),50.0" } | Set-Content "$d\metrics.csv" }
function Invoke-Case([string]$name, [string]$mode) { & $shell -NoProfile -ExecutionPolicy Bypass -File $script -Mode $mode -ConfigFile "$work\$name\cfg.json" 2>&1 | Out-String }
function Get-Mail([string]$name) { $f = "$work\$name\mail-pending.json"; if (Test-Path $f) { @(Get-Content -Raw $f | ConvertFrom-Json) } }
function Log-Time([double]$hoursAgo) { $now.AddHours(-$hoursAgo).ToString('yyyy-MM-dd HH:mm:ss') + ',123 [8]' }

function Invoke-Suite {
    New-Case 'good' {
        param($c, $d)
        Set-Iis $d @((Row '198.51.100.1' '/HuData/Login.aspx' '-' 200), (Row '198.51.100.1' '/old' '-' 500 30), (Row '10.200.226.33' '/' '-' 200 30), (Row '203.0.113.22' '/HuData/userLogin.ashx' 'M=userLogin' 200), (Row '203.0.113.22' '/HuData/userLogin.ashx' 'M=forgot' 200), (Row '10.1.1.5' '/' '-' 200 1 'ELB-HealthChecker/2.0'))
        [IO.File]::WriteAllBytes("$d\backup\hudata.bak", [Text.Encoding]::ASCII.GetBytes('MSSQLBAK' + 'x' * 5000))
        Set-Aws $d "[$(S3Obj 'p/hudata.bak' 5008 $now)]"
        Set-Metrics $d (@(20) * 6)
        "$(Log-Time 30) ERROR ExceptionLogger [(null)] - Login failed for user 'x'" | Set-Content "$d\ServerLog.txt"
        '["ZZOLDADMIN","ZZROLEADMIN"]' | Set-Content "$d\known-admins.json"
        '{"Ips":["198.51.100.9"],"Removed":{}}' | Set-Content "$d\blocklist.json"
    } -ipSecurity '<add ipAddress="198.51.100.9"/>'
    New-Case 'bad' {
        param($c, $d)
        $c.Disk.YellowPct = 0
        $c.Services = @('Dnscache', 'NoSuchService*'); $c.Tasks = @(@{ Name = 'NoSuchTask'; MaxAgeHours = 1 })
        $c.Backup.Patterns = @('a*', 'z*')
        $c.Login | Add-Member BalancerIps @('10.9.0.0/16') -Force
        $c.Login.KnownIpDays = 5   # 203.0.113.21 上次登录是 10 天前：这里算陌生，正常场景（90 天）不算
        Set-Iis $d (@((Row '10.1.1.5' '/' '-' 200 1 'ELB-HealthChecker/2.0'), (Row '10.1.1.5' '/HuData/Login.aspx' '-' 200), (Row '10.9.3.4' '/HuData/Login.aspx' '-' 200)) + @(1..21 | ForEach-Object { Row '10.9.3.4' '/HuData/userLogin.ashx' 'M=userLogin' 200 1 'Mozilla/5.0' '1.1.1.1,+198.51.100.55' }) + @(1..30 | ForEach-Object { Row '203.0.113.23' '/HuData/userLogin.ashx' 'M=userLogin' 200 }) + @(1..25 | ForEach-Object { Row '198.51.100.7' '/HuData/userLogin.ashx' 'M=userLogin' 403 }) +
            @(1..22 | ForEach-Object { Row '198.51.100.8' '/HuData/userLogin.ashx' '-' 200 1 'Mozilla/5.0' '198.51.100.66' }) + @(1..25 | ForEach-Object { Row '198.51.100.1' '/boom<b>' '-' 500 }))
        'TAPE' + 'x' * 5000 | Set-Content "$d\backup\a1.bak"; (Get-Item "$d\backup\a1.bak").LastWriteTime = $now.AddHours(-25)
        'junk' * 20 | Set-Content "$d\backup\a2.bak"
        Set-Aws $d "[$(S3Obj 'p/a1.bak' 5000 $now.AddDays(-2))]"
        Set-Metrics $d @(20, 90, 91, 92, 20, 20)
        '{"Ips":["198.51.100.10"],"Removed":{"198.51.100.9":"2026-12-20"}}' | Set-Content "$d\blocklist.json"
        $h = @{}; 1..3 | ForEach-Object { $h[$now.AddDays(-$_).ToString('yyyy-MM-dd')] = 5 }; @{ Http5xx = $h } | ConvertTo-Json | Set-Content "$d\error-history.json"
        '["ZZOLDADMIN"]' | Set-Content "$d\known-admins.json"
        # 每条异常里同一句话出现两行，只能算一次；INFO 级别的也要算
        @(1..11 | ForEach-Object { "$(Log-Time 1) ERROR ExceptionLogger [(null)] - A network-related or instance-specific error occurred while establishing a connection to SQL Server."; '   at X'; 'while establishing a connection to SQL Server,SQL=select 1' }) +
        "$(Log-Time 1) INFO  ExceptionLogger [(null)] - ERROR   SELECT(DAL) : Login failed for user 'x'." | Set-Content "$d\ServerLog.txt"
    } -ipSecurity '<add ipAddress="39.155.0.0" subnetMask="255.255.0.0"/><add ipAddress="198.51.100.9"/><add ipAddress="198.51.100.200" allowed="true"/>'
    # 连接串错误：数据库连不上要报 🔴，登录要报没有完成
    New-Case 'stale' {
        param($c, $d)
        Remove-Item "$d\iis\W3SVC7" -Recurse; Set-Aws $d 'AccessDenied' 254; Remove-Item "$d\ServerLog.txt"
        'x' | Set-Content "$d\backup\old.bak"; (Get-Item "$d\backup\old.bak").LastWriteTime = $now.AddDays(-3)
    } -conn 'Data Source=tcp:127.0.0.1,1;User ID=x;Password=x;Connect Timeout=3'
    New-Case 'cert' { param($c, $d) $c.Site.Url = 'https://hudata.crownbio.com/HuData/Login.aspx'; $c.Site.CertPort = 443; $c.Cert.YellowDays = 100000; $c.Backup.Dir = ''; $c.Backup.S3.Bucket = ''; $c.Block.CheckFirewall = $true }
    New-Case 'archive' {
        param($c, $d)
        if ($sevenZip) {
            'data' * 1000 | Set-Content "$d\x.bak"; & $sevenZip a "$d\backup\x.7z" "$d\x.bak" | Out-Null
            $b = [IO.File]::ReadAllBytes("$d\backup\x.7z"); $b[40] = $b[40] -bxor 0xFF; [IO.File]::WriteAllBytes("$d\backup\x.7z", $b)
        }
        Set-Aws $d "[$(S3Obj 'x.7z' 1 $now)]"
    }
    New-Case 'dry' { param($c, $d) Set-Aws $d 'null' }
    New-Case 'rt' { param($c, $d) $c.Site.Url = "http://localhost:$rtPort/" }

    $before = @(Get-ChildItem "$work\dry" -Recurse -File).Count
    $jobs = @{}
    foreach ($n in 'good', 'bad', 'stale', 'cert', 'archive', 'dry') {
        $jobs[$n] = Start-ThreadJob -ThrottleLimit 6 { param($sh, $s, $f, $dry) $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $s, '-Mode', 'Daily', '-ConfigFile', $f); if ($dry) { $a += '-DryRun' }; & $sh @a 2>&1 | Out-String } -ArgumentList $shell, $script, "$work\$n\cfg.json", ($n -eq 'dry')
    }

    Write-Host '== 实时告警'
    $script:rtSite = Start-FakeSite $rtPort
    [void](Invoke-Case rt Realtime)
    Check (-not (Get-Mail rt) -and (Test-Path "$work\rt\metrics.csv")) '正常时不发信，只采样'
    Stop-FakeSite $rtSite; $script:rtSite = Start-FakeSite $rtPort 200 '<html>Error</html>'
    [void](Invoke-Case rt Realtime)
    Check (@(Get-Mail rt).Count -eq 1 -and @(Get-Mail rt)[0].Html -match '网站打不开.*出错页') '返回 200 但内容是出错页，也要告警'
    Stop-FakeSite $rtSite; $script:rtSite = Start-FakeSite $rtPort 503
    [void](Invoke-Case rt Realtime)
    Check (@(Get-Mail rt).Count -eq 1) '没恢复时不重复告警'
    $st = Get-Content -Raw "$work\rt\realtime-state.json" | ConvertFrom-Json -AsHashtable
    $st['网站'].Notified = $now.AddHours(-5).ToString('yyyy-MM-dd HH:mm:ss'); $st | ConvertTo-Json | Set-Content "$work\rt\realtime-state.json"
    [void](Invoke-Case rt Realtime)
    Check (@(Get-Mail rt).Count -eq 2 -and @(Get-Mail rt)[1].Html -match '503.*仍未恢复') '超过 4 小时没恢复，再提醒一次'
    Stop-FakeSite $rtSite; $script:rtSite = Start-FakeSite $rtPort
    [void](Invoke-Case rt Realtime)
    Check (@(Get-Mail rt).Count -eq 3 -and @(Get-Mail rt)[2].Subject -match '已恢复') '恢复后通知'
    Stop-FakeSite $rtSite; $script:rtSite = $null
    Copy-Item "$work\stale\www\Web.config" "$work\rt\www\Web.config"; $script:rtSite = Start-FakeSite $rtPort
    [void](Invoke-Case rt Realtime)
    Check (@(Get-Mail rt).Count -eq 4 -and @(Get-Mail rt)[3].Html -match '数据库 异常：连不上') '数据库连不上时告警'
    Remove-Item "$work\rt\www\Web.config"
    [void](Invoke-Case rt Realtime)
    Check (@(Get-Mail rt).Count -eq 4) '查不到状态时不会误报"已恢复"'
    Stop-FakeSite $rtSite; $script:rtSite = $null

    $script:o = $o = @{}; foreach ($n in $jobs.Keys) { $o[$n] = $jobs[$n] | Receive-Job -Wait -AutoRemoveJob }

    Write-Host '== 正常场景'
    # http 网址没有证书；本机和 LocalDB 可能刚重启过
    $wrong = @($o.good -split "`n" | Where-Object { $_ -match '🟡|🔴' -and $_ -notmatch '日报|HTTPS 证书|重启过' })
    Check ($o.good -match '网站安全日报' -and $wrong.Count -eq 0) "没有误报 $($wrong -join ' ')"
    Check ($o.good -match '新增 0 个，共 1 个') '黑名单：只算本站点的，没有新增'
    Check ($o.good -match '已上传 S3，大小一致' -and $o.good -match '文件头正常') '备份：S3 名称和大小一致'
    Check ($o.good -match '5xx 共 0 次（总请求 3）') '错误日志：30 小时前的记录不计入，日志目录自动找到'
    Check ($o.good -match '登录成功 6 次，失败约 0 次') '登录：找回密码不算登录'
    Check ($o.good -match '数据库连接失败 0 次') '网站日志：30 小时前的不计入'
    Check ($o.good -match '程序未处理异常 \d+ 次') '能读事件日志'
    Check ((Get-Mail good).Subject -match '网站安全日报') '日报进入待发队列（收件人为空，没有发出）'

    Write-Host '== 异常场景'
    Check ($o.bad -match '🟡 存储空间：') '磁盘超过提醒线'
    Check ($o.bad -match '🔴 IP 黑名单：公司 IP 39\.155\.157\.194') '公司 IP 被网段误封'
    Check ($o.bad -match '🔴 IP 黑名单：198\.51\.100\.9 在 2026-12-20 解封后又被封禁') '解封后又被封'
    Check ($o.bad -match '🟡 IP 黑名单：新增 2 个，共 2 个') '新增封禁，允许规则和其他站点的不算'
    $bl = Get-Content -Raw "$work\bad\blocklist.json" | ConvertFrom-Json -AsHashtable
    Check ($bl.Removed.Contains('198.51.100.10') -and -not $bl.Removed.Contains('198.51.100.9')) '记住今天解封的 IP'
    Check ($o.bad -match '🟡 数据库备份：a2\.bak 不是 SQL Server 备份的文件头') '备份文件头不对'
    Check ($o.bad -match '🟡 数据库备份：备份比上一份小了 9\d%') '备份明显变小'
    Check ($o.bad -match '🔴 数据库备份：a2\.bak 没有上传到 S3') '没有上传 S3'
    Check ($o.bad -match '🔴 数据库备份：备份目录里没有备份文件：.*z\*') '某个库没有备份'
    Check ($o.bad -match '🟡 关键服务：服务 NoSuchService\* 未检查' -and $o.bad -match '🟡 关键服务：计划任务 NoSuchTask 不存在') '服务 / 任务不存在时报 🟡'
    Check ($o.bad -match '🟡 CPU / 内存：CPU 从 .* 起持续 10 分钟以上 > 85%') 'CPU 持续 10 分钟'
    Check ($o.bad -match '🟡 错误日志：5xx 共 25 次.*平时每天约 5 次.*/boom') '5xx 超过平时 2 倍'
    Check ($o.bad -match '🔴 错误日志：数据库连接失败 12 次') '数据库连接失败，一条异常只算一次'
    $html = (Get-Mail bad).Html
    Check ($html -match '&lt;b&gt;' -and $html -notmatch '<b>（') '邮件里的攻击路径已转义'
    Check ($o.bad -match '🔴 登录：陌生 IP 203\.0\.113\.21') '陌生 IP 登录成功'
    Check ($o.bad -notmatch '陌生 IP (203\.0\.113\.22|172\.17|58\.210)') '以前登录过的 IP、内网、公司 IP 不报'
    Check ($o.bad -match '🟡 登录：203\.0\.113\.23 登录失败约 29 次' -and $o.bad -match '🔴 登录：203\.0\.113\.23 多次失败后登录成功') '失败次数，以及失败后成功'
    Check ($o.bad -match '🟡 登录：198\.51\.100\.8 登录失败约 22 次') 'M 不在网址里的也算登录'
    Check ($o.bad -notmatch '198\.51\.100\.7') '已封禁 IP 的 403 不算登录失败'
    Check ($o.bad -match '🟡 登录：2 次请求（共 125 次）的来源记录成了负载均衡的 IP' -and $o.good -notmatch '负载均衡') '用户 IP 被负载均衡挡住时提示，只有健康检查时不提示'
    Check ($o.bad -match '🟡 登录：198\.51\.100\.55 登录失败约 21 次' -and $o.bad -notmatch '1\.1\.1\.1|198\.51\.100\.66') '经过负载均衡时取真实 IP，伪造的 X-Forwarded-For 不算'
    Check ($o.bad -match '🟡 登录：1 次登录（共 6 次）在 SYS_USER_LOG 里记的是负载均衡的 IP') '登录记录存的是负载均衡 IP 时提示'
    Check ($o.bad -match '🔴 登录：出现未知管理员账号 ZZROLEADMIN' -and $o.bad -notmatch 'ZZDISABLED|ZZNORMAL') '未知管理员（含 Admin 角色，不含停用账号）'

    Write-Host '== 查不到数据时不能显示正常'
    Check ($o.stale -match '🔴 数据库备份：最近 24 小时没有新备份') '备份过期'
    Check ($o.stale -match '🟡 数据库备份：S3 查询失败') 'S3 查询失败'
    Check ($o.stale -match '🟡 登录：检查没有完成' -and $o.stale -match '🔴 关键服务：数据库 异常（连不上') '数据库连不上'
    Check ($o.stale -match '🟡 错误日志：5xx 未检查' -and $o.stale -match '🟡 错误日志：网站日志不存在') '没有 IIS 日志、网站日志'
    Check ($o.stale -match '🟡 CPU / 内存：没有最近的') '没有采样数据'
    Check ($o.cert -match '🟡 HTTPS 证书：hudata\.crownbio\.com 证书剩余 \d+ 天') '证书到期提醒（真实站点）'
    Check ($o.cert -notmatch '证书校验不通过') '证书链校验通过'
    Check ($o.cert -match '✅ 网站访问：响应时间') '真实登录页能通过内容检查'
    Check ($o.cert -match 'IP 黑名单：首次运行，已记录 \d+ 个') '能读防火墙规则'
    Check ($o.cert -match '🟡 数据库备份：没有配置备份目录' -and $o.cert -match '🟡 数据库备份：没有配置 S3') '备份没有配置'
    if ($sevenZip) { Check ($o.archive -match '🔴 数据库备份：x\.7z 损坏' -and $o.archive -match '🔴 数据库备份：S3 上的 x\.7z 大小与本地不一致') '压缩包损坏、S3 大小不一致' }
    else { $script:skip++; Write-Host '  [SKIP] 本机没有 7-Zip' -ForegroundColor Yellow }
    Check ($o.dry -match '网站安全日报' -and @(Get-ChildItem "$work\dry" -Recurse -File).Count -eq $before) '-DryRun 不写任何文件'
}

try {
    Invoke-Sql $master "CREATE DATABASE [$dbName]"
    Invoke-Sql $cs @'
CREATE TABLE SYS_USER (USER_ID decimal, USER_CODE nvarchar(50), IS_AVAILABLE nvarchar(10), IS_ADMIN nvarchar(10));
CREATE TABLE SYS_ROLE (ROLE_NO nvarchar(20), ROLE_NAME nvarchar(50));
CREATE TABLE SYS_USER_ROLE (USER_ID decimal, ROLE_NO nvarchar(20));
CREATE TABLE SYS_USER_LOG (USER_CODE nvarchar(50), IP nvarchar(50), LOGIN_TIME datetime);
INSERT SYS_USER VALUES (1,'ZZOLDADMIN','Y','Y'),(2,'ZZROLEADMIN','Y','N'),(3,'ZZDISABLED','N','Y'),(4,'ZZNORMAL','Y','N');
INSERT SYS_ROLE VALUES ('R00001','Admin'),('R00002','Other');
INSERT SYS_USER_ROLE VALUES (2,'R00001'),(4,'R00002');
INSERT SYS_USER_LOG VALUES ('u','203.0.113.22',GETDATE()),('u','203.0.113.22',GETDATE()-3),('u','203.0.113.23',GETDATE()),('u','203.0.113.23',GETDATE()-3),
 ('u','172.17.1.1',GETDATE()),('u','10.9.3.4',GETDATE()),('u','58.210.198.250',GETDATE()),('u','203.0.113.21',GETDATE()),('u','203.0.113.21',GETDATE()-10);
'@
    $site = Start-FakeSite $port
    foreach ($shell in $Shells) {
        Write-Host "######## $shell"
        $work = "$root\$shell"
        Invoke-Suite
    }
}
finally {
    foreach ($x in $site, $rtSite) { if ($x) { Stop-FakeSite $x } }
    try { Invoke-Sql $master "ALTER DATABASE [$dbName] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$dbName]"; Write-Host "已删除临时库 $dbName" } catch { Write-Host "临时库 $dbName 没有删掉: $($_.Exception.Message)" -ForegroundColor Yellow }
    if ($fail -eq 0) { Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue } else { Write-Host "保留现场: $root" }
}
Write-Host "==== $pass passed, $fail failed, $skip skipped ===="
exit ($fail ? 1 : $skip ? 2 : 0)
