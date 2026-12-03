<#
.SYNOPSIS
  HuData 发布后复查脚本（措施 ⑥ ⑩ ⑪）。发布完成后在服务器上运行；任何一项失败退出码为 1。

.EXAMPLE
  .\Verify-Deployment.ps1 -BaseUrl https://hudata.crownbio.com -SitePath D:\WebSites\HuData
  .\Verify-Deployment.ps1 -BaseUrl https://hudata.crownbio.com -SitePath D:\WebSites\HuData -Baseline D:\Publish\HuData.baseline.json
#>
param(
    [Parameter(Mandatory = $true)][string]$BaseUrl,
    [string]$SitePath,
    [string]$UploadRoot,
    [string]$Baseline
)

$ErrorActionPreference = 'Stop'
$BaseUrl = $BaseUrl.TrimEnd('/')
$failed = 0
function Pass($m) { Write-Host "[PASS] $m" -ForegroundColor Green }
function Fail($m) { Write-Host "[FAIL] $m" -ForegroundColor Red; $script:failed++ }

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Net.Http
$handler = New-Object System.Net.Http.HttpClientHandler
$handler.AllowAutoRedirect = $false
$handler.UseCookies = $false
$client = New-Object System.Net.Http.HttpClient($handler)
$client.Timeout = [TimeSpan]::FromSeconds(30)

function Invoke-Probe([string]$method, [string]$path, $content = $null) {
    $req = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::new($method), "$BaseUrl$path")
    if ($content) { $req.Content = $content }
    $resp = $client.SendAsync($req).GetAwaiter().GetResult()
    $body = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
    return [pscustomobject]@{ Status = [int]$resp.StatusCode; Body = $body; Location = $resp.Headers.Location }
}

Write-Host "== 1. 匿名访问处理程序必须被拒绝（401）=="
foreach ($p in @('/HuData/importDB.ashx?M=ImportProgress', '/HuData/Getdatagrid.ashx?M=getdgRequest2', '/HuData/Person.ashx',
                 '/HuData/GetGenedata.ashx', '/HuData/ProjectConsultingApi.ashx?M=getdgProjectConsulting', '/HuData/UserFunction.ashx', '/HuData/GetHighCharts.ashx')) {
    $r = Invoke-Probe 'GET' $p
    if ($r.Status -eq 401) { Pass "$p -> 401" } else { Fail "$p -> $($r.Status) (应为 401)" }
}

Write-Host "== 2. 匿名上传必须被拒绝 =="
$form = New-Object System.Net.Http.MultipartFormDataContent
$file = New-Object System.Net.Http.ByteArrayContent(,[Text.Encoding]::ASCII.GetBytes('<%@ Page Language="C#" %>test'))
$form.Add($file, 'Filedata', 'probe.aspx')
$r = Invoke-Probe 'POST' '/HuData/importDB.ashx?M=importRevival' $form
if ($r.Status -eq 401) { Pass "importDB 匿名上传 -> 401" } else { Fail "importDB 匿名上传 -> $($r.Status)" }
$form2 = New-Object System.Net.Http.MultipartFormDataContent
$csvBytes = New-Object System.Net.Http.ByteArrayContent(,[Text.Encoding]::ASCII.GetBytes('a,b'))
$form2.Add($csvBytes, 'file', 'probe.csv')
$r = Invoke-Probe 'POST' '/actionapi/Hudata/updateInfo' $form2
if ($r.Status -in 404, 405) { Pass "/actionapi/Hudata/updateInfo 不再暴露 -> $($r.Status)" } else { Fail "/actionapi/Hudata/updateInfo -> $($r.Status)（应为 404/405）" }
$r = Invoke-Probe 'POST' '/actionapi/Hudata/importAnimalInfo' $form2
if ($r.Status -eq 401) { Pass "/actionapi/Hudata/importAnimalInfo 无 API Key -> 401" } else { Fail "/actionapi/Hudata/importAnimalInfo -> $($r.Status)" }

Write-Host "== 3. 已删除的旧页面/测试页面必须不存在 =="
foreach ($p in @('/HuData/WebForm1.aspx', '/HuData/WebForm2.aspx', '/HuData/WebForm3.aspx', '/HuData/AnimalTree2.aspx', '/HuData/CDXModel.aspx',
                 '/HuData/ImportAnimalInfo.aspx', '/HuData/Request.aspx', '/Common/uploadifive-v1.2.2-standard/uploadifive.php',
                 '/site_media/uploadify/uploadify.php', '/Common/bin/gzip.exe')) {
    $r = Invoke-Probe 'GET' $p
    if ($r.Status -eq 404) { Pass "$p -> 404" } else { Fail "$p -> $($r.Status) (应为 404，发布目录中残留旧文件？)" }
}

Write-Host "== 4. 匿名访问业务页面应跳转到登录超时页 =="
$r = Invoke-Probe 'GET' '/HuData/AnimalInfo.aspx'
if ($r.Body -match 'ErrorMsg\.aspx\?LoginType=1') { Pass "AnimalInfo.aspx 未登录 -> 跳转" } else { Fail "AnimalInfo.aspx 未登录未跳转 (status $($r.Status))" }
$r = Invoke-Probe 'GET' '/HuData/Login.aspx'
if ($r.Status -eq 200) { Pass "Login.aspx 可匿名访问" } else { Fail "Login.aspx -> $($r.Status)" }

Write-Host "== 5. 详细错误页 / trace.axd / 目录浏览 必须关闭 =="
$r = Invoke-Probe 'GET' '/trace.axd'
if ($r.Status -ne 200 -or $r.Body -notmatch 'Application Trace') { Pass "trace.axd 不可用 ($($r.Status))" } else { Fail "trace.axd 可访问" }
$r = Invoke-Probe 'GET' '/HuData/Login.aspx?x=<script>'   # 触发请求验证异常
if ($r.Body -notmatch 'Stack Trace|堆栈跟踪|Version Information|版本信息|Server Error in') { Pass "异常时不显示详细错误" }
elseif (([Uri]$BaseUrl).IsLoopback) { Write-Host "[WARN] 本机访问会显示详细错误（customErrors=RemoteOnly / httpErrors=DetailedLocalOnly 的预期行为），请从其它机器再运行一次此项" -ForegroundColor Yellow }
else { Fail "异常时显示了详细错误/堆栈" }
foreach ($p in @('/site_media/', '/Common/', '/UploadUser/', '/File/')) {
    $r = Invoke-Probe 'GET' $p
    if ($r.Body -notmatch '\[To Parent Directory\]|<title>.*- /') { Pass "$p 无目录列表 ($($r.Status))" } else { Fail "$p 开启了目录浏览" }
}

if ($SitePath) {
    Write-Host "== 6. 服务器文件与配置检查 =="
    $cfgPath = Join-Path $SitePath 'Web.config'
    [xml]$cfg = Get-Content -LiteralPath $cfgPath -Raw
    $sw = $cfg.configuration.'system.web'
    $comp = @($sw | ForEach-Object { $_.compilation } | Where-Object { $_ })[0]
    if ($comp.debug -ne 'true') { Pass "compilation debug=false" } else { Fail "compilation debug=true" }
    $ce = @($sw | ForEach-Object { $_.customErrors } | Where-Object { $_ })[0]
    if ($ce -and $ce.mode -ne 'Off') { Pass "customErrors mode=$($ce.mode)" } else { Fail "customErrors mode=Off" }
    $ws = $cfg.configuration.'system.webServer'
    if ($ws.directoryBrowse.enabled -ne 'true') { Pass "directoryBrowse 关闭" } else { Fail "directoryBrowse 开启" }
    if ($ws.httpErrors.errorMode -ne 'Detailed') { Pass "httpErrors errorMode=$($ws.httpErrors.errorMode)" } else { Fail "httpErrors errorMode=Detailed" }
    foreach ($loc in @('UploadUser', 'File')) {
        $node = $cfg.configuration.location | Where-Object { $_.path -eq $loc }
        if ($node -and $node.'system.webServer'.handlers.accessPolicy -eq 'Read') { Pass "$loc handlers accessPolicy=Read" } else { Fail "$loc 未设置只读（handlers accessPolicy=Read）" }
    }
    $sa = Select-String -LiteralPath $cfgPath -Pattern '(user id|uid)\s*=\s*sa\s*;' -AllMatches
    if (-not $sa) { Pass "Web.config 中没有 sa 连接" } else { Fail "Web.config 中仍有 sa 连接字符串" }

    if (-not $UploadRoot) {
        $ur = ($cfg.configuration.appSettings.add | Where-Object { $_.key -eq 'UploadRoot' }).value
        $UploadRoot = if ($ur) { $ur } else { Join-Path (Split-Path (Resolve-Path $SitePath).Path -Parent) 'HudataUploads' }
    }
    $siteFull = (Resolve-Path $SitePath).Path.TrimEnd('\') + '\'
    if (-not ([IO.Path]::GetFullPath($UploadRoot).TrimEnd('\') + '\').StartsWith($siteFull, [StringComparison]::OrdinalIgnoreCase)) {
        Pass "上传目录在网站目录之外: $UploadRoot"
    } else { Fail "上传目录在网站目录之内: $UploadRoot" }

    Write-Host "== 7. WebShell 特征扫描（网站目录 + 上传目录）=="
    $scan = Join-Path $PSScriptRoot 'Scan-WebShell.ps1'
    $args2 = @{ Path = $SitePath }
    if (Test-Path $UploadRoot) { $args2.ExtraPath = @($UploadRoot) }
    if ($Baseline) { $args2.Baseline = $Baseline }
    & $scan @args2
    if ($LASTEXITCODE -eq 0) { Pass "WebShell 扫描通过" } else { Fail "WebShell 扫描发现问题（见上表）" }
}

Write-Host ""
if ($failed -eq 0) { Write-Host "ALL CHECKS PASSED" -ForegroundColor Green; exit 0 }
Write-Host "$failed CHECK(S) FAILED" -ForegroundColor Red
exit 1
