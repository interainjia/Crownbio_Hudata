<#
.SYNOPSIS
  HuData 网站安全性每日提醒。按《网站安全性每日提醒.md》第 2 节的 9 项检查，两种模式：
    Daily     每天 08:00（北京时间）：跑全部 9 项，发日报；全部正常也发。
    Realtime  每 5 分钟：网站打不开 / 服务停止 / 数据库连不上 / 磁盘 > 95% 立即告警，恢复时再发一封；
              同时采一次 CPU、内存，供日报判断"持续 10 分钟"。

  只读检查：不改站点、数据库、封禁规则，只写自己目录下的状态和日志。
  查不到的项目一律报 🟡，不会被当成正常。说明见 README.md。
  Windows PowerShell 5.1 和 PowerShell 7 都能运行。

.EXAMPLE
  .\DailyCheck.ps1 -Mode Daily -DryRun     # 只看结果：不发信、不写状态

.NOTES
  退出码：0 = 脚本正常跑完（哪怕查出了问题）；1 = 有检查项执行出错或发信失败；2 = 配置错误，没有跑。
#>
param(
    [ValidateSet('Daily', 'Realtime')][string]$Mode = 'Daily',
    [string]$ConfigFile = (Join-Path $PSScriptRoot 'dailycheck.config.json'),
    [switch]$DryRun,
    # 核对过管理员名单之后执行一次：把当前管理员记为"已知"，不再告警
    [switch]$AcceptAdmins
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Data, System.Net.Http
$script:HadError = $false
$now = Get-Date
$dayAgo = $now.AddHours(-24)
$TimeFormat = 'yyyy-MM-dd HH:mm:ss'
$inv = [cultureinfo]::InvariantCulture

function Write-Log([string]$msg, [switch]$Err) {
    $line = "[$(Get-Date -Format $TimeFormat)] [$Mode] $(if ($Err) { 'ERROR ' })$msg"
    Write-Host $line
    if ($Err) { $script:HadError = $true }
    if ($DryRun -or -not $script:DataDir) { return }
    try {
        $f = Join-Path $script:DataDir 'run.log'
        if ((Test-Path $f) -and (Get-Item $f).Length -gt 5MB) { Move-Item $f "$f.1" -Force }
        Add-Content $f $line -Encoding UTF8
    } catch { }   # 日志写不进去不能让检查停下来
}

# ---------------------------------------------------------------------------
# 配置
# ---------------------------------------------------------------------------
try {
    # 5.1 的 ConvertFrom-Json 不认注释，先去掉整行注释
    $cfg = (Get-Content -Raw -Encoding UTF8 $ConfigFile) -replace '(?m)^\s*//.*$', '' | ConvertFrom-Json
    $script:DataDir = if ($cfg.DataDir) { $cfg.DataDir } else { $PSScriptRoot }
    # 负载均衡的内网网段；没配置时用与网站 ClientIp.cs 相同的默认值
    $script:lbRange = @($cfg.Login.BalancerIps | Where-Object { $_ }); if (-not $script:lbRange) { $script:lbRange = @('10.200.226.0/24') }
    if (-not (Test-Path $script:DataDir)) { throw "DataDir 不存在: $($script:DataDir)" }
}
catch { Write-Log "读配置失败: $($_.Exception.Message)" -Err; exit 2 }

function Get-SiteSettings {
    if ($script:site) { return $script:site }
    $x = [xml]::new(); $x.Load((Join-Path $cfg.SitePath 'Web.config'))
    $app = @{}
    foreach ($n in $x.SelectNodes('/configuration/appSettings/add')) { $app[$n.GetAttribute('key')] = $n.GetAttribute('value') }
    $conn = $x.SelectSingleNode("/configuration/connectionStrings/add[@name='YLYConnectionstring']")
    $log = $x.SelectSingleNode('/configuration/log4net//file/@value')
    # 与 GraphMailSender.cs 一致：环境变量优先
    $secret = @($env:GRAPHMAIL_CLIENTSECRET, $app['GraphMailClientSecret']) | Where-Object { $_ } | Select-Object -First 1
    $script:site = [pscustomobject]@{
        Xml = $x; App = $app; Secret = $secret
        ConnectionString = $(if ($conn) { $conn.GetAttribute('connectionString') }); LogFile = $(if ($log) { $log.Value })
    }
    $script:site
}

# 先写临时文件再替换，避免中途断掉留下半个文件
function Save-Json($obj, [string]$name) {
    if ($DryRun) { return }
    $f = Join-Path $script:DataDir $name
    [IO.File]::WriteAllText("$f.tmp", (ConvertTo-Json -InputObject $obj -Depth 8))
    Move-Item "$f.tmp" $f -Force
}
function ConvertTo-Hash($o) {
    if ($o -is [Management.Automation.PSCustomObject]) { $h = @{}; foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = ConvertTo-Hash $p.Value }; return $h }
    $o
}
function Read-Json([string]$name) {
    $f = Join-Path $script:DataDir $name
    if (-not (Test-Path $f)) { return $null }
    try { $v = Get-Content -Raw -Encoding UTF8 $f | ConvertFrom-Json; foreach ($i in $v) { ConvertTo-Hash $i } }
    catch { Write-Log "$name 损坏，按空处理: $($_.Exception.Message)" -Err; $null }
}

# 运行外部程序。5.1 里 ErrorActionPreference=Stop 时，程序往 stderr 写一行就会变成异常，所以单独处理
function Invoke-Native([string]$exe, [string[]]$arguments) {
    $ErrorActionPreference = 'Continue'
    $all = @(& $exe @arguments 2>&1)
    [pscustomobject]@{
        Code = $LASTEXITCODE
        Out  = (@($all | Where-Object { $_ -isnot [Management.Automation.ErrorRecord] }) -join "`n").Trim()
        Err  = (@($all | Where-Object { $_ -is [Management.Automation.ErrorRecord] }) -join "`n").Trim()
    }
}

# ---------------------------------------------------------------------------
# 发信（与网站同一个 Graph 应用和共享邮箱）。
# 发不出去的存进 mail-pending.json，由之后每 5 分钟的 Realtime 补发
# ---------------------------------------------------------------------------
function Send-GraphMail([string]$Subject, [string]$Html) {
    $to = @($cfg.Mail.To | Where-Object { $_ })
    if (-not $to) { throw '没有配置收件人（dailycheck.config.json 的 Mail.To）' }
    $s = Get-SiteSettings
    if (-not $s.Secret) { throw '拿不到 GraphMailClientSecret（环境变量和站点 Web.config 都没有）' }
    $sender = $s.App['GraphMailSenderAddress']
    $token = Invoke-RestMethod -Method Post -TimeoutSec 60 `
        -Uri "https://login.microsoftonline.com/$($s.App['GraphMailTenantId'])/oauth2/v2.0/token" `
        -Body @{ client_id = $s.App['GraphMailClientId']; client_secret = $s.Secret; scope = 'https://graph.microsoft.com/.default'; grant_type = 'client_credentials' }
    $payload = @{
        message         = @{
            subject      = $Subject
            body         = @{ contentType = 'HTML'; content = $Html }
            from         = @{ emailAddress = @{ address = $sender; name = 'Hudata' } }
            toRecipients = @($to | ForEach-Object { @{ emailAddress = @{ address = $_ } } })
        }
        saveToSentItems = $true
    } | ConvertTo-Json -Depth 10
    Invoke-RestMethod -Method Post -TimeoutSec 60 -Uri "https://graph.microsoft.com/v1.0/users/$sender/sendMail" `
        -Headers @{ Authorization = "Bearer $($token.access_token)" } -ContentType 'application/json; charset=utf-8' `
        -Body ([Text.Encoding]::UTF8.GetBytes($payload)) | Out-Null
}

function Send-Queued([object[]]$NewMails) {
    if ($DryRun) { return }
    if (-not $cfg.Mail.Enabled) { if ($NewMails) { Write-Log 'Mail.Enabled=false，不发信' }; return }
    # 日报和实时告警可能同时运行，待发队列一次只让一个进程处理
    $mutex = [Threading.Mutex]::new($false, 'Global\HuData-DailyCheck-Mail')
    try { [void]$mutex.WaitOne(300000) } catch [Threading.AbandonedMutexException] { }
    try {
        $queue = @(@(Read-Json 'mail-pending.json') + @($NewMails) | Where-Object { $_ })
        if (-not $queue) { return }
        $left = @()
        foreach ($m in $queue) {
            try { Send-GraphMail $m.Subject $m.Html; Write-Log "已发信: $($m.Subject)" }
            catch { Write-Log "发信失败，5 分钟后重试: $($m.Subject) -> $($_.Exception.Message)" -Err; $left += $m }
        }
        $f = Join-Path $script:DataDir 'mail-pending.json'
        if ($left) { Save-Json @($left | Select-Object -Last 20) 'mail-pending.json' }
        elseif (Test-Path $f) { Remove-Item $f }
    }
    finally { try { $mutex.ReleaseMutex() } catch { }; $mutex.Dispose() }
}

function Protect-Html([string]$s) { [Net.WebUtility]::HtmlEncode($s) }

# ---------------------------------------------------------------------------
# 两种模式共用的探测
# ---------------------------------------------------------------------------
function Get-Disks {
    Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Where-Object Size | ForEach-Object {
        [pscustomobject]@{ Id = $_.DeviceID; Pct = [math]::Round((1 - $_.FreeSpace / $_.Size) * 100, 1); FreeGB = [math]::Round($_.FreeSpace / 1GB, 1) }
    }
}

# Level：0 正常 / 1 返回 4xx / 2 打不开、5xx 或内容不对
function Test-Site {
    $client = [Net.Http.HttpClient]::new(); $client.Timeout = [timespan]::FromSeconds(30)
    # 不带 User-Agent 的请求会被网站前面的防护拦下，返回 403
    [void]$client.DefaultRequestHeaders.TryAddWithoutValidation('User-Agent', 'HuData-DailyCheck/1.0')
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        $r = $client.GetAsync([string]$cfg.Site.Url).GetAwaiter().GetResult()
        $body = $r.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $code = [int]$r.StatusCode; $text = "HTTP $code"
        $level = if ($code -ge 500) { 2 } elseif ($code -ge 400) { 1 } else { 0 }
        if (-not $level -and $cfg.Site.MustContain -and $body.IndexOf($cfg.Site.MustContain, [StringComparison]::OrdinalIgnoreCase) -lt 0) {
            $level = 2; $text = "HTTP $code，但内容不是登录页（可能是出错页）"
        }
    }
    catch {
        $level = 2; $e = $_.Exception; while ($e.InnerException) { $e = $e.InnerException }
        $text = if ($e -is [Threading.Tasks.TaskCanceledException] -or $e -is [TimeoutException]) { '30 秒没有响应' } else { $e.Message }
    }
    finally { $client.Dispose() }
    [pscustomobject]@{ Level = $level; Seconds = [math]::Round($sw.Elapsed.TotalSeconds, 1); Text = $text }
}

function Open-Database {
    $cs = (Get-SiteSettings).ConnectionString
    if (-not $cs) { throw '站点 Web.config 里没有连接串 YLYConnectionstring' }
    $c = [Data.SqlClient.SqlConnection]::new($cs)
    try { $c.Open() } catch { $c.Dispose(); throw }
    $c
}

# 返回所有被监控的服务 / 数据库 / 应用池；Up = $null 表示查不到
function Get-ServiceStates {
    foreach ($pattern in $cfg.Services) {
        $found = @(Get-CimInstance Win32_Service | Where-Object { $_.Name -like $pattern -and $_.StartMode -ne 'Disabled' })
        if (-not $found) { [pscustomobject]@{ Name = "服务 $pattern"; Up = $null; Detail = '找不到这个服务或已被禁用，请核对配置 Services'; Started = $null }; continue }
        foreach ($s in $found) {
            $start = if ($s.ProcessId) { try { (Get-Process -Id $s.ProcessId).StartTime } catch { $null } }
            [pscustomobject]@{ Name = "服务 $($s.Name)"; Up = $s.State -eq 'Running'; Detail = $s.State; Started = $start }
        }
    }
    # 用站点自己的连接串实际连一次：库离线、账号被锁、网络不通都能发现
    $hasConn = $false; $why = $null
    try { $hasConn = [bool](Get-SiteSettings).ConnectionString } catch { $why = $_.Exception.Message }
    if (-not $hasConn) { [pscustomobject]@{ Name = '数据库'; Up = $null; Detail = "读不到站点连接串 $why"; Started = $null } }
    else {
        try {
            $conn = Open-Database
            # tempdb 每次启动都会重建，它的创建时间就是 SQL Server 的启动时间；换算成多少分钟前，避免两台机器时区不同
            try { $min = [int](Get-Rows $conn "SELECT DATEDIFF(MINUTE, create_date, GETDATE()) FROM sys.databases WHERE name = 'tempdb'")[0] } catch { $min = $null } finally { $conn.Dispose() }
            [pscustomobject]@{ Name = '数据库'; Up = $true; Detail = '可连接'; Started = $(if ($null -ne $min) { $now.AddMinutes(-$min) }) }
        }
        catch { [pscustomobject]@{ Name = '数据库'; Up = $false; Detail = "连不上：$($_.Exception.GetBaseException().Message)"; Started = $null } }
    }
    if ($cfg.AppPool) {
        $state = try { $r = Invoke-Native "$env:SystemRoot\System32\inetsrv\appcmd" @('list', 'apppool', $cfg.AppPool, '/text:state'); "$($r.Out)$($r.Err)" } catch { $_.Exception.Message }
        $up = if ($state -eq 'Started') { $true } elseif ($state -eq 'Stopped') { $false } else { $null }
        if (-not $state) { $state = '找不到这个应用池' }
        [pscustomobject]@{ Name = "应用池 $($cfg.AppPool)"; Up = $up; Detail = $state; Started = $null }
    }
}

# ---------------------------------------------------------------------------
# Realtime
# ---------------------------------------------------------------------------
function Get-UrgentProblems {
    $bad = [ordered]@{}
    $script:unknown = @()
    $site = Test-Site
    # 4xx 不算宕机，日报里会提示
    if ($site.Level -eq 2) { $bad['网站'] = "网站打不开：$($cfg.Site.Url) $($site.Text)" }
    foreach ($s in Get-ServiceStates) {
        if ($s.Up -eq $false) { $bad[$s.Name] = "$($s.Name) 异常：$($s.Detail)" }
        elseif ($null -eq $s.Up) { $script:unknown += $s.Name; Write-Log "$($s.Name)：$($s.Detail)" -Err }
    }
    foreach ($d in Get-Disks) { if ($d.Pct -gt $cfg.Disk.RedPct) { $bad["磁盘 $($d.Id)"] = "磁盘 $($d.Id) 已使用 $($d.Pct)%，剩余 $($d.FreeGB) GB" } }
    $bad
}

function Invoke-Realtime {
    # CPU 取几次平均；用 CIM 不用 Get-Counter，后者的计数器名随系统语言变化
    try {
        $cpu = (1..3 | ForEach-Object { (Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average).Average; Start-Sleep -Milliseconds 500 } | Measure-Object -Average).Average
        $os = Get-CimInstance Win32_OperatingSystem
        $mem = (1 - $os.FreePhysicalMemory / $os.TotalVisibleMemorySize) * 100
        if (-not $DryRun) {
            $f = Join-Path $script:DataDir 'metrics.csv'
            if ((Test-Path $f) -and (Get-Item $f).Length -gt 1MB) { $keep = Get-Content $f -Tail 2500; Set-Content $f $keep }
            Add-Content $f ([string]::Format($inv, '{0},{1:0.0},{2:0.0}', $now.ToString($TimeFormat), $cpu, $mem))
        }
    }
    catch { Write-Log "采集 CPU / 内存失败: $($_.Exception.Message)" -Err }

    $bad = Get-UrgentProblems
    if ($bad.Count) {
        # 发布、重启时会短暂不可用：等一会儿再查一次，两次都有问题才算
        Start-Sleep -Seconds $cfg.Realtime.ConfirmDelaySeconds
        $again = Get-UrgentProblems
        foreach ($k in @($bad.Keys)) { if (-not $again.Contains($k)) { $bad.Remove($k) } }
    }

    $state = Read-Json 'realtime-state.json'; if (-not $state) { $state = @{} }
    $alert = @(); $recovered = @()
    foreach ($k in $bad.Keys) {
        $old = $state[$k]
        $due = $old -and ($now - [datetime]::ParseExact($old.Notified, $TimeFormat, $inv)).TotalHours -ge $cfg.Realtime.RepeatHours
        if (-not $old) { $state[$k] = @{ Since = $now.ToString($TimeFormat); Notified = $now.ToString($TimeFormat) }; $alert += $bad[$k] }
        elseif ($due) { $old.Notified = $now.ToString($TimeFormat); $alert += "$($bad[$k])（从 $($old.Since) 起，仍未恢复）" }
        Write-Log "🔴 $($bad[$k])"
    }
    foreach ($k in @($state.Keys)) {
        # 查不到不等于恢复，等查得到了再说
        if (-not $bad.Contains($k) -and $script:unknown -notcontains $k) { $recovered += "$k（故障开始于 $($state[$k].Since)）"; $state.Remove($k); Write-Log "✅ 已恢复: $k" }
    }
    if (-not $bad.Count) { Write-Log '没有发现紧急问题' }

    $mails = @()
    $stamp = $now.ToString('yyyy-MM-dd HH:mm')
    if ($alert) {
        $li = ($alert | ForEach-Object { "<li>$(Protect-Html $_)</li>" }) -join ''
        $mails += @{ Subject = "【网站实时告警】HuData $stamp 🔴 $($alert.Count)"; Html = "<p>HuData 出现紧急问题，请立即处理：</p><ul>$li</ul>" }
    }
    if ($recovered) {
        $li = ($recovered | ForEach-Object { "<li>$(Protect-Html $_)</li>" }) -join ''
        $mails += @{ Subject = "【网站实时告警】HuData $stamp ✅ 已恢复"; Html = "<p>以下问题已恢复：</p><ul>$li</ul>" }
    }
    Save-Json $state 'realtime-state.json'
    Send-Queued $mails
}

# ---------------------------------------------------------------------------
# Daily：每项检查返回若干条 Finding（Level 0 正常说明 / 1 🟡 / 2 🔴）
# ---------------------------------------------------------------------------
function F([int]$Level, [string]$Text) { [pscustomobject]@{ Level = $Level; Text = $Text } }
function Get-Level([double]$value, [double]$yellow, [double]$red) { if ($value -gt $red) { 2 } elseif ($value -gt $yellow) { 1 } else { 0 } }

function Check-Disk {
    foreach ($d in Get-Disks) { F (Get-Level $d.Pct $cfg.Disk.YellowPct $cfg.Disk.RedPct) "$($d.Id) 已使用 $($d.Pct)%，剩余 $($d.FreeGB) GB" }
}

function Check-Cert {
    # 实际连一次 443 取线上正在用的证书，而不是看证书存储：换了证书没重新绑定也能发现
    $u = [uri]$cfg.Site.Url
    $tcp = [Net.Sockets.TcpClient]::new()
    try {
        if (-not $tcp.ConnectAsync($u.Host, [int]$cfg.Site.CertPort).Wait(10000)) { throw '连接超时' }
        $tcp.ReceiveTimeout = 15000
        $script:sslErrors = $null
        $ssl = [Net.Security.SslStream]::new($tcp.GetStream(), $false, { param($a, $b, $c, $e) $script:sslErrors = $e; $true })
        $ssl.AuthenticateAsClient($u.Host, $null, [Security.Authentication.SslProtocols]::Tls12, $false)
        $cert = [Security.Cryptography.X509Certificates.X509Certificate2]::new($ssl.RemoteCertificate)
        $ssl.Dispose()
    }
    finally { $tcp.Dispose() }
    $days = [math]::Floor(($cert.NotAfter - $now).TotalDays)
    F $(if ($days -le $cfg.Cert.RedDays) { 2 } elseif ($days -le $cfg.Cert.YellowDays) { 1 } else { 0 }) "$($u.Host) 证书剩余 $days 天（$($cert.NotAfter.ToString('yyyy-MM-dd')) 到期，$($cert.GetNameInfo('SimpleName', $false))）"
    if ("$($script:sslErrors)" -ne 'None') { F 2 "证书校验不通过：$($script:sslErrors)" }
}

# IP 转成可以比较大小的 16 进制串；IPv4 和 IPv6 长度不同，不会混
function ConvertTo-IpKey([string]$ip) {
    $a = $null
    if ([Net.IPAddress]::TryParse($ip, [ref]$a)) { ($a.GetAddressBytes() | ForEach-Object { $_.ToString('X2') }) -join '' }
}
# 名单里可以是单个 IP、1.2.3.4/24、1.2.3.4/255.255.255.0，或 1.2.3.4-1.2.3.9
function Test-InList([string]$ip, [object[]]$list) {
    $key = ConvertTo-IpKey $ip
    if (-not $key) { return $false }
    $x = [Net.IPAddress]::Parse($ip).GetAddressBytes()
    foreach ($e in $list) {
        if ($e -match '^(.+)-(.+)$') {
            $lo = ConvertTo-IpKey $Matches[1]; $hi = ConvertTo-IpKey $Matches[2]
            if ($lo -and $hi -and $lo.Length -eq $key.Length -and [string]::CompareOrdinal($key, $lo) -ge 0 -and [string]::CompareOrdinal($key, $hi) -le 0) { return $true }
            continue
        }
        $addr, $mask = $e -split '/'
        $k = ConvertTo-IpKey $addr
        if (-not $k -or $k.Length -ne $key.Length) { continue }
        if (-not $mask) { if ($k -eq $key) { return $true }; continue }
        $y = [Net.IPAddress]::Parse($addr).GetAddressBytes()
        $m = if ($mask -match '^\d+$') {
            for ($i = 0; $i -lt $x.Length; $i++) { $n = [math]::Max(0, [math]::Min(8, [int]$mask - 8 * $i)); 256 - [math]::Pow(2, 8 - $n) }
        }
        else { [Net.IPAddress]::Parse($mask).GetAddressBytes() }
        $same = $true
        for ($i = 0; $i -lt $x.Length; $i++) { if (($x[$i] -band [int]$m[$i]) -ne ($y[$i] -band [int]$m[$i])) { $same = $false; break } }
        if ($same) { return $true }
    }
    $false
}

function Get-AppHost {
    if ($script:appHost) { return $script:appHost }
    $x = [xml]::new(); $x.Load($(if ($cfg.ApplicationHostConfig) { $cfg.ApplicationHostConfig } else { "$env:SystemRoot\System32\inetsrv\config\applicationHost.config" }))
    $path = $cfg.SitePath.TrimEnd('\')
    $site = $x.SelectNodes('/configuration/system.applicationHost/sites/site') | Where-Object {
        foreach ($v in $_.SelectNodes("application[@path='/']/virtualDirectory[@path='/']")) { [Environment]::ExpandEnvironmentVariables($v.GetAttribute('physicalPath')).TrimEnd('\') -eq $path }
    } | Select-Object -First 1
    if (-not $site) { throw "IIS 配置里没有物理路径为 $path 的站点，请核对配置 SitePath" }
    $script:appHost = [pscustomobject]@{ Xml = $x; Site = $site; Name = $site.GetAttribute('name'); Id = $site.GetAttribute('id') }
    $script:appHost
}

# HuData 没有自动封禁程序，封禁来自 IIS 的"IP 地址和域限制"，或 Windows 防火墙的阻止规则
function Get-BlockedIps {
    $h = Get-AppHost
    $nodes = @($h.Xml.SelectNodes('/configuration/system.webServer/security/ipSecurity/add'))
    foreach ($l in $h.Xml.SelectNodes('/configuration/location')) {
        if ($l.GetAttribute('path') -in '', '.', $h.Name) { $nodes += @($l.SelectNodes('system.webServer/security/ipSecurity/add')) }
    }
    $nodes += @((Get-SiteSettings).Xml.SelectNodes('/configuration/system.webServer/security/ipSecurity/add'))
    foreach ($n in $nodes) {
        if ($n.GetAttribute('allowed') -eq 'true' -or -not $n.GetAttribute('ipAddress')) { continue }
        $mask = $n.GetAttribute('subnetMask')
        [pscustomobject]@{ Ip = $n.GetAttribute('ipAddress') + $(if ($mask -and $mask -ne '255.255.255.255') { "/$mask" }); Source = 'IIS' }
    }
    if ($cfg.Block.CheckFirewall) {
        foreach ($r in Get-NetFirewallRule -PolicyStore ActiveStore | Where-Object { "$($_.Direction)" -eq 'Inbound' -and "$($_.Action)" -eq 'Block' -and "$($_.Enabled)" -eq 'True' }) {
            foreach ($a in ($r | Get-NetFirewallAddressFilter).RemoteAddress) {
                if ($a -match '^[\da-fA-F.:]+([/-][\da-fA-F.:]+)?$') { [pscustomobject]@{ Ip = $a -replace '/(32|255\.255\.255\.255)$', ''; Source = "防火墙：$($r.DisplayName)" } }
            }
        }
    }
}

function Check-BlockList {
    $cur = @{}
    foreach ($b in Get-BlockedIps) { if (-not $cur[$b.Ip]) { $cur[$b.Ip] = $b.Source } }
    $old = Read-Json 'blocklist.json'
    $removed = if ($old -and $old.Removed) { $old.Removed } else { @{} }
    $script:newBlocks = @()
    if (-not $old) { F 0 "首次运行，已记录 $($cur.Count) 个封禁 IP，明天开始统计新增" }
    else {
        $before = @($old.Ips | Where-Object { $_ })
        $script:newBlocks = @($cur.Keys | Where-Object { $before -notcontains $_ } | Sort-Object | ForEach-Object { [pscustomobject]@{ Ip = $_; Source = $cur[$_] } })
        F $(if ($script:newBlocks) { 1 } else { 0 }) "新增 $($script:newBlocks.Count) 个，共 $($cur.Count) 个$(if ($script:newBlocks) { '（明细见下表）' })"
        foreach ($b in $script:newBlocks) {
            if ($removed[$b.Ip]) { F 2 "$($b.Ip) 在 $($removed[$b.Ip]) 解封后又被封禁，说明仍在攻击，建议永久封禁"; $removed.Remove($b.Ip) }
        }
        foreach ($ip in $before) { if (-not $cur.ContainsKey($ip)) { $removed[$ip] = $now.ToString('yyyy-MM-dd') } }
    }
    foreach ($ip in $cfg.Block.CompanyIps) { if (Test-InList $ip @($cur.Keys)) { F 2 "公司 IP $ip 在封禁规则里（误封）" } }
    Save-Json @{ Ips = @($cur.Keys); Removed = $removed } 'blocklist.json'
}

function Get-TaskFinding([string]$name, [double]$maxHours) {
    $t = @(Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue)
    if (-not $t) { return F 1 "计划任务 $name 不存在" }
    $i = $t[0] | Get-ScheduledTaskInfo
    $last = if ($i.LastRunTime) { $i.LastRunTime.ToString('MM-dd HH:mm') } else { '从未' }
    if ("$($t[0].State)" -eq 'Disabled') { return F 1 "计划任务 $name 被禁用" }
    if (-not $i.LastRunTime -or ($now - $i.LastRunTime).TotalHours -gt $maxHours) { return F 1 "计划任务 $name 没有按时运行，上次运行：$last" }
    if ($i.LastTaskResult -notin 0, 0x41301) { return F 1 ('计划任务 {0} 上次运行失败（{1}，0x{2:X}）' -f $name, $last, $i.LastTaskResult) }   # 0x41301 = 正在运行
    F 0 "计划任务 $name 正常（$last）"
}

function Test-BackupFile($file) {
    if ($file.Extension -in '.7z', '.zip', '.gz', '.rar') {
        if (-not (Test-Path $cfg.Backup.SevenZip)) { return F 1 "找不到 7-Zip（$($cfg.Backup.SevenZip)），没有验证 $($file.Name) 能否打开" }
        # 给一个假密码：加密包没有密码时 7z 会停下来等输入，计划任务会一直卡住
        $r = Invoke-Native $cfg.Backup.SevenZip @('t', '-p-', '-bd', '-y', $file.FullName)
        if ($r.Code -eq 0) { return F 0 "$($file.Name) 可以正常打开" }
        if ("$($r.Out)$($r.Err)" -match 'Wrong password|encrypted') { return F 1 "$($file.Name) 已加密，无法验证能否打开" }
        return F 2 "$($file.Name) 损坏，7z 测试失败（退出码 $($r.Code)）"
    }
    if ($file.Extension -in '.bak', '.dif', '.trn') {
        # SQL Server 备份以 TAPE（未压缩）或 MSSQLBAK（压缩）开头。完整校验要 RESTORE VERIFYONLY，网站账号没有这个权限
        $fs = [IO.File]::Open($file.FullName, 'Open', 'Read', 'ReadWrite, Delete')
        try { $b = [byte[]]::new(8); $n = $fs.Read($b, 0, 8) } finally { $fs.Dispose() }
        if ([Text.Encoding]::ASCII.GetString($b, 0, $n) -match '^(TAPE|MSSQLBAK)') { return F 0 "$($file.Name) 文件头正常（只查文件头，完整性靠每月恢复测试）" }
        return F 1 "$($file.Name) 不是 SQL Server 备份的文件头，可能已损坏或加密"
    }
    F 1 "不认识的备份文件类型 $($file.Name)，没有验证内容"
}

function Check-Backup {
    if ($cfg.Backup.TaskName) { Get-TaskFinding $cfg.Backup.TaskName 25 }
    $latest = @()
    if (-not $cfg.Backup.Dir) { F 1 '没有配置备份目录（Backup.Dir），备份文件未检查' }
    elseif (-not (Test-Path $cfg.Backup.Dir)) { F 2 "备份目录不存在：$($cfg.Backup.Dir)" }
    else {
        foreach ($pattern in $cfg.Backup.Patterns) {
            $files = @(Get-ChildItem $cfg.Backup.Dir -File -Recurse -Filter $pattern | Sort-Object LastWriteTime -Descending)
            if (-not $files) { F 2 "备份目录里没有备份文件：$($cfg.Backup.Dir)\$pattern"; continue }
            $file = $files[0]; $latest += $file
            $mb = [math]::Round($file.Length / 1MB, 1)
            if ($file.LastWriteTime -lt $dayAgo) { F 2 "最近 24 小时没有新备份，最新的是 $($file.Name)（$($file.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))）"; continue }
            if ($file.Length -eq 0) { F 2 "备份文件为 0 KB：$($file.Name)"; continue }
            F 0 "最新备份 $($file.Name)，$mb MB"
            Test-BackupFile $file
            if ($files.Count -gt 1 -and $files[1].Length -gt 0) {
                $drop = (1 - $file.Length / $files[1].Length) * 100
                if ($drop -gt $cfg.Backup.ShrinkPct) { F 1 "备份比上一份小了 $([math]::Round($drop))%（$($files[1].Name) $([math]::Round($files[1].Length / 1MB, 1)) MB → $($file.Name) $mb MB）" }
            }
        }
    }
    $s3 = $cfg.Backup.S3
    if (-not $s3.Bucket) { F 1 '没有配置 S3（Backup.S3.Bucket），是否已上传未检查'; return }
    if ($s3.CredentialsFile) { $env:AWS_SHARED_CREDENTIALS_FILE = $s3.CredentialsFile }
    $a = @('s3api', 'list-objects-v2', '--bucket', $s3.Bucket, '--prefix', [string]$s3.Prefix, '--query', 'Contents[].{K:Key,S:Size,T:LastModified}', '--output', 'json')
    if ($s3.Profile) { $a += '--profile', $s3.Profile }
    if ($s3.Region) { $a += '--region', $s3.Region }
    try { $r = Invoke-Native $s3.AwsExe $a } catch { F 1 "S3 查询失败，是否已上传未知：$($_.Exception.Message)"; return }
    if ($r.Code -ne 0) { F 1 "S3 查询失败，是否已上传未知：$($r.Err) $($r.Out)"; return }
    $parsed = if ($r.Out) { ConvertFrom-Json $r.Out }
    $objs = @($parsed | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ Key = $_.K; Size = [long]$_.S; Time = ([datetime]$_.T).ToLocalTime() } } | Sort-Object Time -Descending)
    if (-not $objs) { F 2 "S3 上没有备份：s3://$($s3.Bucket)/$($s3.Prefix)"; return }
    foreach ($file in $latest) {
        $hit = $objs | Where-Object { ($_.Key -split '/')[-1] -eq $file.Name } | Select-Object -First 1
        if (-not $hit) { F 2 "$($file.Name) 没有上传到 S3（S3 最新：$($objs[0].Key)，$($objs[0].Time.ToString('yyyy-MM-dd HH:mm'))）" }
        elseif ($hit.Size -ne $file.Length) { F 2 "S3 上的 $($file.Name) 大小与本地不一致（$($hit.Size) / $($file.Length) 字节）" }
        elseif ($hit.Time -lt $file.LastWriteTime.AddMinutes(-5)) { F 2 "S3 上的 $($file.Name) 是旧文件（$($hit.Time.ToString('yyyy-MM-dd HH:mm'))），今天的没有上传" }
        else { F 0 "$($file.Name) 已上传 S3，大小一致" }
    }
    if (-not $latest) {
        F $(if ($objs[0].Time -lt $dayAgo) { 2 } else { 0 }) "S3 最新备份 $($objs[0].Key)（$($objs[0].Time.ToString('yyyy-MM-dd HH:mm'))）"
    }
}

function Check-Site {
    $r = @(1..3 | ForEach-Object { $x = Test-Site; if ($x.Level) { Start-Sleep -Seconds 3 }; $x })
    $good = @($r | Where-Object Level -EQ 0)
    if (-not $good) { F $r[-1].Level "$($cfg.Site.Url) 打不开：$($r[-1].Text)"; return }
    # 取中位数：空闲后第一次访问要冷启动，单次偏慢不代表网站慢
    $sec = @($good | Sort-Object Seconds)[[math]::Floor(($good.Count - 1) / 2)].Seconds
    F $(if ($sec -gt $cfg.Site.SlowSeconds) { 1 } else { 0 }) "响应时间 $sec 秒"
    if ($good.Count -lt 3) { F 1 "3 次访问有 $(3 - $good.Count) 次失败：$(@($r | Where-Object Level)[0].Text)" }
}

function Get-IisLogDir {
    if ($cfg.Errors.IisLogDir) { return $cfg.Errors.IisLogDir }
    $h = Get-AppHost
    $dir = $h.Site.SelectSingleNode('logFile/@directory')
    if (-not $dir) { $dir = $h.Xml.SelectSingleNode('/configuration/system.applicationHost/sites/siteDefaults/logFile/@directory') }
    $base = if ($dir) { [Environment]::ExpandEnvironmentVariables($dir.Value) } else { "$env:SystemDrive\inetpub\logs\LogFiles" }
    Join-Path $base "W3SVC$($h.Id)"
}

# IIS 日志只读一遍，登录和 5xx 两项共用。日志时间是 UTC；字段位置以 #Fields 为准
function Get-IisStats {
    if ($script:iis) { return $script:iis }
    $dir = Get-IisLogDir
    if (-not (Test-Path $dir)) { throw "IIS 日志目录不存在：$dir" }
    $cut = $dayAgo.ToUniversalTime().ToString($TimeFormat)
    $isLb = @{}
    $s = @{ Total = 0; Err5xx = 0; Login = @{}; ErrPaths = @{}; ByIp = @{}; Balancer = @{} }
    $files = @(Get-ChildItem $dir -Filter 'u_ex*.log' -File | Where-Object { $_.LastWriteTime -ge $dayAgo.AddHours(-2) })
    if (-not $files) { throw "最近 24 小时没有 IIS 日志：$dir" }
    foreach ($f in $files) {
        # IIS 正在写当天的日志，必须允许共享读写
        $sr = [IO.StreamReader]::new([IO.File]::Open($f.FullName, 'Open', 'Read', 'ReadWrite, Delete'))
        try {
            $h = @(); $d = $t = $ip = $u = $q = $c = $ua = $x = -1
            while ($null -ne ($line = $sr.ReadLine())) {
                if ($line.StartsWith('#')) {
                    if ($line.StartsWith('#Fields:')) {
                        $h = $line.Substring(8).Trim() -split '\s+'
                        $d, $t, $ip, $u, $q, $c = 'date', 'time', 'c-ip', 'cs-uri-stem', 'cs-uri-query', 'sc-status' | ForEach-Object { [array]::IndexOf($h, $_) }
                        $ua = [array]::IndexOf($h, 'cs(User-Agent)'); $x = [array]::IndexOf($h, 'X-Forwarded-For')
                        if (($d, $t, $ip, $u, $q, $c) -contains -1) { throw 'IIS 日志缺少字段，需要 date time c-ip cs-uri-stem cs-uri-query sc-status' }
                    }
                    continue
                }
                $p = $line.Split(' ')
                if ($c -lt 0 -or $p.Length -ne $h.Length -or [string]::CompareOrdinal($p[$d] + ' ' + $p[$t], $cut) -lt 0) { continue }
                # 负载均衡的健康检查请求，来源就是负载均衡自己的 IP
                if ($ua -ge 0 -and $p[$ua].StartsWith('ELB-HealthChecker')) { $s.Balancer[$p[$ip]] = 1; continue }
                # 经过负载均衡的请求，真实 IP 在 X-Forwarded-For 最右边（与网站的 ClientIp.cs 一致；左边的可以伪造）
                $from = $p[$ip]
                if ($x -ge 0 -and $p[$x] -ne '-') {
                    if (-not $isLb.ContainsKey($from)) { $isLb[$from] = Test-InList $from $script:lbRange }
                    if ($isLb[$from]) { $real = ($p[$x] -split ',')[-1].Trim('+', ' ') -replace '^(\d+\.\d+\.\d+\.\d+):\d+$', '$1'; if (ConvertTo-IpKey $real) { $from = $real } }
                }
                $s.Total++; $s.ByIp[$from]++
                if ($p[$c].StartsWith('5')) { $s.Err5xx++; $s.ErrPaths[$p[$u]]++ }
                # 登录失败也返回 200，只能按次数推算。M 不在网址里（放在表单里）时看不到是什么操作，也按登录算，避免漏掉脚本爆破
                if ($p[$c] -ne '403' -and $p[$u].EndsWith('/userLogin.ashx', [StringComparison]::OrdinalIgnoreCase) -and
                    ($p[$q] -match '(^|&)M=userLogin(Auto)?(&|$)' -or $p[$q] -notmatch '(^|&)M=')) { $s.Login[$from]++ }
            }
        }
        finally { $sr.Dispose() }
    }
    $script:iis = $s; $s
}

# 每行返回一个字符串数组
function Get-Rows($conn, [string]$sql) {
    $command = $conn.CreateCommand(); $command.CommandText = $sql; $command.CommandTimeout = 60
    $r = $command.ExecuteReader()
    try { while ($r.Read()) { , @(for ($i = 0; $i -lt $r.FieldCount; $i++) { if ($r.IsDBNull($i)) { '' } else { ([string]$r.GetValue($i)).Trim() } }) } } finally { $r.Dispose() }
}
function Test-Private([string]$ip) { $ip -match '^(10\.|127\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.|::1$|f[cd]|fe80)' }

function Check-Login {
    $conn = Open-Database
    try {
        $logins = @(Get-Rows $conn 'SELECT USER_CODE, IP FROM SYS_USER_LOG WHERE LOGIN_TIME >= DATEADD(DAY, -1, GETDATE())')
        $known = @{}
        Get-Rows $conn "SELECT DISTINCT IP FROM SYS_USER_LOG WHERE LOGIN_TIME < DATEADD(DAY, -1, GETDATE()) AND LOGIN_TIME >= DATEADD(DAY, -$([int]$cfg.Login.KnownIpDays), GETDATE())" |
            ForEach-Object { $known[$_[0]] = 1 }
        # 与网站的判断一致：IS_ADMIN = 'Y'，或者有 Admin 角色
        $admins = @(Get-Rows $conn "SELECT u.USER_CODE FROM SYS_USER u WHERE u.IS_AVAILABLE = 'Y' AND (u.IS_ADMIN = 'Y' OR EXISTS
            (SELECT 1 FROM SYS_USER_ROLE ur JOIN SYS_ROLE r ON r.ROLE_NO = ur.ROLE_NO WHERE ur.USER_ID = u.USER_ID AND r.ROLE_NAME = 'Admin'))" | ForEach-Object { $_[0] } | Sort-Object)
    }
    finally { $conn.Dispose() }

    # 1) 失败次数 = 登录请求数 - 登录成功数
    $okByIp = @{}; foreach ($l in $logins) { $okByIp[$l[1]]++ }
    $failed = @{}
    $s = $null
    try { $s = Get-IisStats } catch { F 1 "登录失败次数未检查：$($_.Exception.Message)" }
    if ($s) {
        $sum = 0
        foreach ($ip in $s.Login.Keys) {
            $n = [math]::Max(0, $s.Login[$ip] - [int]$okByIp[$ip]); $sum += $n
            if ($n -gt $cfg.Login.MaxFailuresPerIp) { $failed[$ip] = $n; F 1 "$ip 登录失败约 $n 次" }
        }
        F 0 "登录成功 $($logins.Count) 次，失败约 $sum 次"
        # 用户请求的来源也是负载均衡的 IP：IIS 和 SYS_USER_LOG 里都看不到真实 IP，下面按 IP 的判断会漏报
        # 健康检查不一定写进这个站点的日志，所以还要对照配置里的负载均衡网段
        $lb = @($s.Balancer.Keys) + $script:lbRange
        $viaLb = 0; foreach ($ip in $s.ByIp.Keys) { if (Test-InList $ip $lb) { $viaLb += $s.ByIp[$ip] } }
        if ($viaLb) { F 1 "$viaLb 次请求（共 $($s.Total) 次）的来源记录成了负载均衡的 IP，看不到真实 IP，陌生 IP 和失败次数的判断不可靠，需要在 IIS 日志里加上 X-Forwarded-For 字段" }
    }

    $hidden = @($logins | Where-Object { Test-InList $_[1] $script:lbRange }).Count
    if ($hidden) { F 1 "$hidden 次登录（共 $($logins.Count) 次）在 SYS_USER_LOG 里记的是负载均衡的 IP，陌生 IP 登录查不出来，需要发布带 ClientIp.cs 的网站版本" }

    # 2) 陌生 IP 登录成功。公司出口 IP 很多人共用，不能凭总次数说某个账号被破解
    $seen = @{}
    foreach ($l in $logins) {
        $user, $ip = $l
        if ($seen["$ip|$user"]) { continue }; $seen["$ip|$user"] = 1
        if ((Test-Private $ip) -or (Test-InList $ip $cfg.Block.CompanyIps)) { continue }
        if ($failed[$ip]) { F 2 "$ip 多次失败后登录成功，账号 $user，可能被破解" }
        elseif (-not $known[$ip]) { F $(if ($cfg.Login.NewIpLevel -eq 'yellow') { 1 } else { 2 }) "陌生 IP $ip 登录成功，账号 $user（近 $($cfg.Login.KnownIpDays) 天没有出现过）" }
    }

    # 3) 未知管理员：首次运行记下当前名单，之后多出来的一直报，直到用 -AcceptAdmins 确认
    $base = @(Read-Json 'known-admins.json' | Where-Object { $_ })
    if (-not $base -or $AcceptAdmins) {
        Save-Json @($admins) 'known-admins.json'
        F 0 "已记录 $($admins.Count) 个管理员，请核对：$($admins -join '、')"
    }
    else {
        foreach ($x in $admins) { if ($base -notcontains $x) { F 2 "出现未知管理员账号 $x（确认无误后运行 DailyCheck.ps1 -AcceptAdmins）" } }
        F 0 "管理员 $($admins.Count) 个"
    }
}

function Check-Service {
    $boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
    $rebooted = $boot -ge $dayAgo
    if ($rebooted) { F 1 "服务器在 $($boot.ToString('MM-dd HH:mm')) 重启过" }
    foreach ($s in Get-ServiceStates) {
        if ($null -eq $s.Up) { F 1 "$($s.Name) 未检查：$($s.Detail)" }
        elseif (-not $s.Up) { F 2 "$($s.Name) 异常（$($s.Detail)）" }
        elseif (-not $rebooted -and $s.Started -and $s.Started -ge $dayAgo) { F 1 "$($s.Name) 在 $($s.Started.ToString('MM-dd HH:mm')) 重启过" }
        else { F 0 "$($s.Name) 正常" }
    }
    foreach ($t in $cfg.Tasks) { Get-TaskFinding $t.Name $t.MaxAgeHours }
}

function Check-Load {
    $f = Join-Path $script:DataDir 'metrics.csv'
    $rows = @(if (Test-Path $f) {
            foreach ($l in Get-Content $f) {
                $p = $l -split ','
                $t = [datetime]::MinValue
                if ($p.Count -eq 3 -and [datetime]::TryParseExact($p[0], $TimeFormat, $inv, 'None', [ref]$t) -and $t -ge $dayAgo) {
                    [pscustomobject]@{ Time = $t; CPU = [double]::Parse($p[1], $inv); 内存 = [double]::Parse($p[2], $inv) }
                }
            }
        })
    if (-not $rows -or ($now - $rows[-1].Time).TotalMinutes -gt 30) { F 1 '没有最近的 CPU / 内存数据，请检查计划任务 HuData-RealtimeCheck（实时告警可能也停了）'; return }
    foreach ($k in 'CPU', '内存') {
        $level = 0; $at = $null
        foreach ($lim in @(@(1, $cfg.Load.YellowPct), @(2, $cfg.Load.RedPct))) {
            # 每 5 分钟一个样本；连续超限且首尾相隔约 10 分钟才算"持续 10 分钟"
            $start = $prev = $null
            foreach ($r in $rows) {
                if ($r.$k -le $lim[1]) { $start = $null }
                elseif (-not $start -or ($r.Time - $prev).TotalMinutes -gt 8) { $start = $r.Time }
                elseif (($r.Time - $start).TotalMinutes -ge 9.5 -and $level -lt $lim[0]) { $level = $lim[0]; $at = $start }
                $prev = $r.Time
            }
        }
        $m = $rows | Measure-Object $k -Average -Maximum
        $txt = "$k 平均 $([math]::Round($m.Average))%，最高 $([math]::Round($m.Maximum))%"
        if ($level) { $txt = "$k 从 $($at.ToString('MM-dd HH:mm')) 起持续 10 分钟以上 > $(if ($level -eq 2) { $cfg.Load.RedPct } else { $cfg.Load.YellowPct })%；$txt" }
        F $level $txt
    }
}

# 和前 7 天的平均值比，超过 2 倍才报；平时几乎为 0 时翻倍没有意义，另设最低次数
function Compare-History([string]$name, [int]$count, [string]$text, [string]$top) {
    $today = $now.ToString('yyyy-MM-dd')
    $all = Read-Json 'error-history.json'; if (-not $all) { $all = @{} }
    $hist = if ($all[$name]) { $all[$name] } else { @{} }
    $prev = @($hist.Keys | Where-Object { $_ -lt $today } | Sort-Object | Select-Object -Last 7 | ForEach-Object { [int]$hist[$_] })
    if ($prev.Count -lt 3) { F 0 "$text，平时水平还在统计（需要 3 天）" }
    else {
        $avg = ($prev | Measure-Object -Average).Average
        $hot = $count -gt 2 * $avg -and $count -ge $cfg.Errors.MinCount
        F $(if ($hot) { 1 } else { 0 }) "$text，平时每天约 $([math]::Round($avg)) 次$(if ($hot) { $top })"
    }
    $hist[$today] = $count
    $keep = @{}; $hist.Keys | Sort-Object | Select-Object -Last 30 | ForEach-Object { $keep[$_] = $hist[$_] }
    $all[$name] = $keep
    Save-Json $all 'error-history.json'
}

function Check-Errors {
    try {
        $s = Get-IisStats
        $top = '，最多的是 ' + (($s.ErrPaths.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Key)（$($_.Value)）" }) -join '、')
        Compare-History 'Http5xx' $s.Err5xx "5xx 共 $($s.Err5xx) 次（总请求 $($s.Total)）" $top
    }
    catch { F 1 "5xx 未检查：$($_.Exception.Message)" }

    # 站点用 ResponseRewrite 显示 Error.aspx，页面没有设置状态码，出错的请求在 IIS 日志里可能是 200。
    # 未处理的异常 ASP.NET 会写进事件日志（1309），所以再数一遍
    try {
        $ev = @(try { Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1309; StartTime = $dayAgo } | Where-Object ProviderName -Like 'ASP.NET*' }
            catch { if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { throw } })
        Compare-History 'Unhandled' $ev.Count "程序未处理异常 $($ev.Count) 次" '，明细见事件查看器 → 应用程序，事件 ID 1309'
    }
    catch { F 1 "程序未处理异常未检查：$($_.Exception.Message)" }

    $file = (Get-SiteSettings).LogFile
    if (-not $file -or -not (Test-Path $file)) { F 1 "网站日志不存在：$file，数据库连接失败未检查"; return }
    # 日志不分割，会一直变大，只读最后 50 MB。log4net 默认按系统 ANSI 编码写
    if ($PSVersionTable.PSVersion.Major -ge 6) { [Text.Encoding]::RegisterProvider([Text.CodePagesEncodingProvider]::Instance) }
    $n = 0; $cut = $dayAgo.ToString($TimeFormat); $first = $null; $max = 50MB
    $fs = [IO.File]::Open($file, 'Open', 'Read', 'ReadWrite, Delete')
    $sr = [IO.StreamReader]::new($fs, [Text.Encoding]::GetEncoding(0))
    try {
        $partial = $fs.Length -gt $max
        if ($partial) { [void]$fs.Seek(-$max, 'End') }
        $open = $false   # 当前这条日志在 24 小时内，而且还没计过数（一条异常会把同一句话重复好几行）
        while ($null -ne ($line = $sr.ReadLine())) {
            if ($line -match '^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d') { if (-not $first) { $first = $Matches[0] }; $open = [string]::CompareOrdinal($Matches[0], $cut) -ge 0 }
            if ($open -and $line -match 'establishing a connection to SQL Server|Login failed for user|Cannot open database|obtaining a connection from the pool|transport-level error|SQL Server 建立连接时|用户.+登录失败|无法打开登录所请求的数据库|从池中获取连接|传输级错误') { $n++; $open = $false }
        }
    }
    finally { $sr.Dispose() }
    F $(if ($n -ge $cfg.Errors.DbFailRed) { 2 } elseif ($n) { 1 } else { 0 }) "数据库连接失败 $n 次"
    if ($partial -and [string]::CompareOrdinal($first, $cut) -gt 0) { F 1 "网站日志 24 小时内超过 50 MB，只统计了 $first 之后的" }
}

function Invoke-Daily {
    $checks = @(
        @('存储空间', 'Check-Disk'), @('HTTPS 证书', 'Check-Cert'), @('IP 黑名单', 'Check-BlockList'),
        @('数据库备份', 'Check-Backup'), @('网站访问', 'Check-Site'), @('登录', 'Check-Login'),
        @('关键服务', 'Check-Service'), @('CPU / 内存', 'Check-Load'), @('错误日志', 'Check-Errors')
    )
    $results = foreach ($c in $checks) {
        # 某项出错时，保留它已经查出的问题，再补一条"未完成"
        $list = [Collections.Generic.List[object]]::new()
        try { & $c[1] | ForEach-Object { $list.Add($_) } }
        catch { $msg = $_.Exception.GetBaseException().Message; Write-Log "$($c[0]) 检查出错: $msg" -Err; $list.Add((F 1 "检查没有完成：$msg")) }
        [pscustomobject]@{ Name = $c[0]; Level = [int]($list | Measure-Object Level -Maximum).Maximum; Items = $list }
    }
    $icon = '✅', '🟡', '🔴'
    $issues = @(foreach ($lv in 2, 1) { foreach ($r in $results) { foreach ($i in $r.Items) { if ($i.Level -eq $lv) { [pscustomobject]@{ Level = $lv; Text = "$($r.Name)：$($i.Text)" } } } } })
    $red = @($issues | Where-Object Level -EQ 2).Count; $yellow = @($issues | Where-Object Level -EQ 1).Count
    $stamp = $now.ToString('yyyy-MM-dd HH:mm')
    $head = if ($issues) { (@($(if ($red) { "🔴 $red" }), $(if ($yellow) { "🟡 $yellow" })) | Where-Object { $_ }) -join '  ' } else { '✅ 全部正常' }
    $subject = "【网站安全日报】HuData $stamp  $head"

    Write-Log $subject
    foreach ($i in $issues) { Write-Log "  $($icon[$i.Level]) $($i.Text)" }
    foreach ($r in $results) { foreach ($i in $r.Items) { if ($i.Level -eq 0) { Write-Log "  ✅ $($r.Name)：$($i.Text)" } } }

    $td = "style='padding:4px 10px;border:1px solid #ddd;vertical-align:top'"
    $h = [Text.StringBuilder]::new("<div style='font-family:Microsoft YaHei,Segoe UI,sans-serif;font-size:14px'><p><b>$(Protect-Html $subject)</b></p>")
    if ($issues) { [void]$h.Append('<p>' + (($issues | ForEach-Object { "$($icon[$_.Level]) $(Protect-Html $_.Text)" }) -join '<br>') + '</p>') }
    if ($script:newBlocks) {
        [void]$h.Append("<p>新增封禁的 IP：</p><table style='border-collapse:collapse'><tr><th $td>IP</th><th $td>来源</th></tr>")
        foreach ($b in $script:newBlocks | Select-Object -First 100) { [void]$h.Append("<tr><td $td>$(Protect-Html $b.Ip)</td><td $td>$(Protect-Html $b.Source)</td></tr>") }
        [void]$h.Append('</table>')
        if ($script:newBlocks.Count -gt 100) { [void]$h.Append('<p>只列出前 100 个。</p>') }
    }
    [void]$h.Append("<p>全部检查项：</p><table style='border-collapse:collapse'>")
    foreach ($r in $results) { [void]$h.Append("<tr><td $td>$($icon[$r.Level]) $($r.Name)</td><td $td>$(($r.Items | ForEach-Object { Protect-Html $_.Text }) -join '<br>')</td></tr>") }
    [void]$h.Append("</table><p style='color:#888'>服务器 $env:COMPUTERNAME，计划任务 HuData-DailyCheck。</p></div>")

    Send-Queued @(@{ Subject = $subject; Html = $h.ToString() })
}

if ($Mode -eq 'Realtime') { Invoke-Realtime } else { Invoke-Daily }
exit $(if ($script:HadError) { 1 } else { 0 })
