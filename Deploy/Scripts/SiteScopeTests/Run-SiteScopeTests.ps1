<#
.SYNOPSIS
    CBUK 站点隔离的验收程序（2026-12-16）。编译并运行 SiteScopeTests.cs。

.DESCRIPTION
    运行时用的 appSettings（UserViewRight / UserEditRight / SiteRegions）和连接串，
    由本脚本从指定的 Web.config 里抽出来，所以验的就是那套配置本身 ——
    服务器 Web.config 漏改 CBUK 项，这里会直接报出来。

    生成的 exe 和配置都放在本目录的 bin\ 下，.gitignore 的 [Bb]in/ 已经把它排除掉了。

.PARAMETER WebConfig
    要验的 Web.config。默认是仓库里的 CrownbioHubase\Web.config。
    验服务器时指向服务器那份（如 \\server\d$\HuData\wwwroot\Web.config），或先复制到本地。

.PARAMETER Bin
    编译时引用的程序集目录，需要 PDXmodelBase.dll 及其依赖。
    默认是 CrownbioHubase\bin（本地 Debug 编译产物）；验发布包时指向发布目录的 bin。

.PARAMETER ConnectionString
    覆盖 Web.config 里的连接串。验 Prod 时建议用这个传一个集成验证的串，
    避免把带密码的连接串落到磁盘上。

.PARAMETER SkipDatabase
    只跑不连库的 A 组。

.EXAMPLE
    .\Run-SiteScopeTests.ps1

.EXAMPLE
    # 验 Prod：用发布包的 bin 和服务器的 Web.config，连接串单独给
    .\Run-SiteScopeTests.ps1 -WebConfig D:\HuData\wwwroot\Web.config `
                             -Bin D:\HuData\wwwroot\bin `
                             -ConnectionString "Data Source=PRODSQL;Initial Catalog=HuData;Integrated Security=True;"
#>
[CmdletBinding()]
param(
    [string] $WebConfig,
    [string] $Bin,
    [string] $ConnectionString,
    [switch] $SkipDatabase
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$repo = Resolve-Path (Join-Path $here '..\..\..')

if (-not $WebConfig) { $WebConfig = Join-Path $repo 'CrownbioHubase\Web.config' }
if (-not $Bin)       { $Bin       = Join-Path $repo 'CrownbioHubase\bin' }

if (-not (Test-Path $WebConfig)) { throw "找不到 Web.config：$WebConfig" }
if (-not (Test-Path $Bin))       { throw "找不到程序集目录：$Bin（先编译一次 PDXmodelBase）" }

$mainDll = Join-Path $Bin 'PDXmodelBase.dll'
if (-not (Test-Path $mainDll)) { throw "$Bin 下没有 PDXmodelBase.dll，先编译 PDXmodelBase。" }

Write-Host "Web.config : $WebConfig"
Write-Host "程序集目录 : $Bin"

# ---- 1. 从目标 Web.config 抽配置 ----
[xml] $cfg = Get-Content -LiteralPath $WebConfig

function Get-AppSetting([string] $key) {
    $node = $cfg.configuration.appSettings.add | Where-Object { $_.key -eq $key }
    if ($node) { return [string] $node.value }
    return ''
}

$viewRight  = Get-AppSetting 'UserViewRight'
$editRight  = Get-AppSetting 'UserEditRight'
$siteRegion = Get-AppSetting 'SiteRegions'

$missing = @()
if (-not $viewRight)  { $missing += 'UserViewRight' }
if (-not $editRight)  { $missing += 'UserEditRight' }
if (-not $siteRegion) { $missing += 'SiteRegions' }
if ($missing.Count -gt 0) {
    Write-Warning ("这份 Web.config 缺少 appSettings：{0}。测试会照此运行并报失败 —— 这正是要发现的问题。" -f ($missing -join ', '))
}

if (-not $ConnectionString -and -not $SkipDatabase) {
    $csNode = $cfg.configuration.connectionStrings.add | Where-Object { $_.name -eq 'YLYConnectionstring' }
    if ($csNode) { $ConnectionString = [string] $csNode.connectionString }
}
if ($SkipDatabase) { $ConnectionString = '' }
if (-not $ConnectionString) {
    Write-Warning '没有连接串，只跑不连库的 A 组。'
}

# ---- 2. 准备输出目录（bin\ 已被 .gitignore 排除）----
$out = Join-Path $here 'bin'
if (Test-Path $out) { Remove-Item $out -Recurse -Force }
New-Item -ItemType Directory -Path $out | Out-Null

Get-ChildItem -LiteralPath $Bin -Filter *.dll | ForEach-Object {
    Copy-Item $_.FullName $out -Force -ErrorAction SilentlyContinue
}

# ---- 3. 生成运行时配置 ----
function Esc([string] $s) { return [System.Security.SecurityElement]::Escape($s) }

$csXml = ''
if ($ConnectionString) {
    $csXml = @"
  <connectionStrings>
    <add name="YLYConnectionstring" connectionString="$(Esc $ConnectionString)" providerName="System.Data.SqlClient" />
  </connectionStrings>
"@
}

@"
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <appSettings>
    <add key="UserViewRight" value="$(Esc $viewRight)" />
    <add key="UserEditRight" value="$(Esc $editRight)" />
    <add key="SiteRegions" value="$(Esc $siteRegion)" />
  </appSettings>
$csXml
</configuration>
"@ | Set-Content -LiteralPath (Join-Path $out 'SiteScopeTests.exe.config') -Encoding UTF8

# ---- 4. 编译 ----
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
if (-not (Test-Path $csc)) { throw '找不到 csc.exe（需要 .NET Framework 4.x）。' }

$exe = Join-Path $out 'SiteScopeTests.exe'
$refs = @('PDXmodelBase.dll', 'Crownbio.BLL.dll', 'Crownbio.Model.dll', 'Crownbio.Common.dll') |
        ForEach-Object { '/r:' + (Join-Path $out $_) }

& $csc /nologo /target:exe /out:$exe @refs /r:System.Configuration.dll /r:System.Data.dll `
       (Join-Path $here 'SiteScopeTests.cs')
if ($LASTEXITCODE -ne 0) { throw "编译失败（csc 退出码 $LASTEXITCODE）。" }

# ---- 5. 运行 ----
Write-Host ''
Push-Location $out
try {
    & $exe 2>&1 | Where-Object { $_ -notmatch 'log4net:ERROR' }
    $code = $LASTEXITCODE
}
finally { Pop-Location }

Write-Host ''
if ($code -eq 0) { Write-Host '验收通过。' -ForegroundColor Green }
else { Write-Host '验收未通过，见上面的 FAIL。' -ForegroundColor Red }
exit $code
