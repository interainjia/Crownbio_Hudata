<#
.SYNOPSIS
  HuData 服务器部署后整理脚本：把 Deploy/SERVER-SETUP.md 第 1、2、4 节的服务器操作合成一步。
  在服务器上用“管理员身份”运行；可重复执行，已完成的步骤会跳过。

.DESCRIPTION
  默认只检查、显示将要做的改动，不修改任何东西；确认无误后加 -Apply 再执行一次。

   1. WebShell 扫描网站目录和上传目录；发现问题立即停止，不做任何改动
   2. 创建上传目录、日志目录，给应用池账号授予修改权限（-RemoveUsersAcl：去掉继承的 BUILTIN\Users 权限）；
      禁止应用池账号执行上传目录中的文件（icacls /deny (OI)(IO)(X)）
   3. 修改 Web.config：UploadRoot 指向上传目录，log4net 日志路径改到日志目录（修改前自动备份）
   4. 回收应用程序池，使日志文件解除占用
   5. 把网站目录里的 ServerLog.txt 移到日志目录；把旧目录 DBtable、template、UserControls、UploadUser 移到归档目录
   6. 指定 -BaseUrl 时运行 Verify-Deployment.ps1 做最终复查

  整个过程记录到 <日志目录>\PostDeploy-<时间>.log。

.EXAMPLE
  # 1) 先检查（不改动）
  .\Server-PostDeploy.ps1
  # 2) 执行，并做发布后复查
  .\Server-PostDeploy.ps1 -Apply -RemoveUsersAcl -BaseUrl https://hudata.crownbio.com -Baseline D:\HuData\wwwroot.baseline.json
#>
param(
    [string]$SitePath = 'D:\HuData\wwwroot',
    [string]$UploadRoot = 'D:\HuData\HudataUploads',
    [string]$LogDir = 'D:\HuData\Logs',
    [string]$ArchiveDir = ('D:\HuData\Archive_' + (Get-Date -Format 'yyyyMMdd')),
    [string]$AppPool = 'hudata',
    [string[]]$OldFolders = @('DBtable', 'template', 'UserControls', 'UploadUser'),
    [string]$BaseUrl,
    [string]$Baseline,
    [switch]$RemoveUsersAcl,
    [switch]$Apply
)

$ErrorActionPreference = 'Stop'
$ts = Get-Date -Format 'yyyyMMddHHmmss'
$poolAccount = "IIS AppPool\$AppPool"
$appcmd = Join-Path $env:windir 'System32\inetsrv\appcmd.exe'

function Step($m) { Write-Host ""; Write-Host "== $m ==" -ForegroundColor Cyan }
function Info($m) { Write-Host "   $m" }
function Todo($m) { if ($Apply) { Write-Host "   [执行] $m" -ForegroundColor Yellow } else { Write-Host "   [将执行] $m" -ForegroundColor Yellow } }
function Ok($m)   { Write-Host "   [OK] $m" -ForegroundColor Green }
function Stop-Script($m) { Write-Host "   [停止] $m" -ForegroundColor Red; if ($script:transcript) { Stop-Transcript | Out-Null }; exit 1 }

# ---------- 0. 前置检查 ----------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { Write-Host "请用“以管理员身份运行”的 PowerShell 执行此脚本。" -ForegroundColor Red; exit 1 }
if (-not (Test-Path -LiteralPath $SitePath)) { Write-Host "网站目录不存在: $SitePath" -ForegroundColor Red; exit 1 }
$webConfig = Join-Path $SitePath 'Web.config'
if (-not (Test-Path -LiteralPath $webConfig)) { Write-Host "找不到 $webConfig" -ForegroundColor Red; exit 1 }

$siteFull = (Resolve-Path -LiteralPath $SitePath).Path.TrimEnd('\') + '\'
foreach ($d in @($UploadRoot, $LogDir, $ArchiveDir)) {
    if (([IO.Path]::GetFullPath($d).TrimEnd('\') + '\').StartsWith($siteFull, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Host "$d 在网站目录之内，必须放到网站目录之外。" -ForegroundColor Red; exit 1
    }
}

$script:transcript = $false
if ($Apply) {
    if (-not (Test-Path -LiteralPath $LogDir)) { New-Item -ItemType Directory -Path $LogDir | Out-Null }
    Start-Transcript -Path (Join-Path $LogDir "PostDeploy-$ts.log") | Out-Null
    $script:transcript = $true
}
Write-Host ("模式: " + $(if ($Apply) { '执行 (-Apply)' } else { '仅检查，不改动；确认后加 -Apply 再运行' })) -ForegroundColor Magenta
Info "网站目录: $SitePath    应用池: $AppPool"
Info "上传目录: $UploadRoot    日志目录: $LogDir    归档目录: $ArchiveDir"

# ---------- 1. WebShell 扫描 ----------
Step '1. WebShell 扫描（网站目录 + 上传目录）'
$scan = Join-Path $PSScriptRoot 'Scan-WebShell.ps1'
if (-not (Test-Path -LiteralPath $scan)) { Stop-Script "找不到 $scan，请把 Deploy\Security 整个目录复制到服务器" }
$scanArgs = @{ Path = $SitePath }
if (Test-Path -LiteralPath $UploadRoot) { $scanArgs.ExtraPath = @($UploadRoot) }
& $scan @scanArgs
if ($LASTEXITCODE -ne 0) {
    Stop-Script "扫描发现可疑文件（见上表）。请先逐个排查；如确认为入侵，保留现场并上报，不要继续执行本脚本。"
}

# ---------- 2. 目录与权限 ----------
Step '2. 上传目录、日志目录与应用池权限'
foreach ($d in @($UploadRoot, $LogDir)) {
    if (-not (Test-Path -LiteralPath $d)) {
        Todo "创建目录 $d"
        if ($Apply) { New-Item -ItemType Directory -Path $d | Out-Null }
    } else { Ok "目录已存在 $d" }

    $acl = if (Test-Path -LiteralPath $d) { (& icacls $d) -join "`n" } else { '' }
    if ($acl -match [regex]::Escape("IIS APPPOOL\$AppPool") + ':\(OI\)\(CI\)\(M\)') {
        Ok "$poolAccount 已有修改权限: $d"
    } else {
        Todo "icacls `"$d`" /grant `"${poolAccount}:(OI)(CI)M`""
        if ($Apply) { & icacls $d /grant "${poolAccount}:(OI)(CI)M" | Out-Null; if ($LASTEXITCODE -ne 0) { Stop-Script "授权失败，请确认应用池名称是否为 $AppPool" } }
    }

    if ($RemoveUsersAcl -and ($acl -match 'BUILTIN\\Users' -or -not $acl)) {
        Todo "停止继承并去掉 BUILTIN\Users 权限: $d"
        if ($Apply) {
            & icacls $d /inheritance:d | Out-Null
            & icacls $d /remove:g 'BUILTIN\Users' | Out-Null
        }
    }
}

# 上传目录中的文件禁止执行：对应用池账号拒绝“执行”权限。
# (OI)(IO) 表示只作用于文件、不作用于目录本身，所以不影响进入目录；读写、删除文件不受影响（读取 Excel 不需要执行权限）。
# icacls 会把这条继承权限同时应用到目录中已有的文件。
$denyAcl = if (Test-Path -LiteralPath $UploadRoot) { & icacls $UploadRoot } else { @() }
$denyRegex = [regex]::Escape("IIS APPPOOL\$AppPool") + ':\(OI\)\(IO\)\(DENY\)\(X\)'
if ($denyAcl | Where-Object { $_ -match $denyRegex }) {
    Ok "$poolAccount 已被禁止执行上传目录中的文件: $UploadRoot"
} else {
    Todo "icacls `"$UploadRoot`" /deny `"${poolAccount}:(OI)(IO)(X)`""
    if ($Apply) { & icacls $UploadRoot /deny "${poolAccount}:(OI)(IO)(X)" | Out-Null; if ($LASTEXITCODE -ne 0) { Stop-Script "设置禁止执行失败: $UploadRoot" } }
}
if ($Apply) { foreach ($d in @($UploadRoot, $LogDir)) { Info "icacls $d"; & icacls $d | Select-Object -First 8 | ForEach-Object { Info "  $_" } } }

# ---------- 3. Web.config ----------
Step '3. Web.config：UploadRoot 与 log4net 日志路径'
# 只替换需要改的那几处文本，文件其余内容（格式、注释、编码）保持原样；XmlDocument 只用于读取和校验
$bytes = [IO.File]::ReadAllBytes($webConfig)
$hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
$enc = New-Object System.Text.UTF8Encoding($hasBom)
$text = [IO.File]::ReadAllText($webConfig, [Text.Encoding]::UTF8)
$nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
$doc = New-Object System.Xml.XmlDocument
$doc.LoadXml($text)
$changed = $false
function XmlAttr([string]$s) { return [Security.SecurityElement]::Escape($s) }

if (-not $doc.SelectSingleNode('/configuration/appSettings')) { Stop-Script "Web.config 中没有 <appSettings>，请手工检查" }
$ur = $doc.SelectSingleNode("/configuration/appSettings/add[@key='UploadRoot']")
$urRegex = '(<add\s+key\s*=\s*"UploadRoot"\s+value\s*=\s*")[^"]*(")'
if ($ur -and $ur.GetAttribute('value') -eq $UploadRoot) {
    Ok "UploadRoot = $UploadRoot"
} elseif ($ur) {
    if (-not [regex]::IsMatch($text, $urRegex)) { Stop-Script "UploadRoot 的写法无法自动修改，请手工改为 $UploadRoot" }
    Todo ("UploadRoot: '" + $ur.GetAttribute('value') + "' -> '$UploadRoot'")
    $v = XmlAttr $UploadRoot
    $text = [regex]::Replace($text, $urRegex, { param($m) $m.Groups[1].Value + $v + $m.Groups[2].Value }, 'IgnoreCase')
    $changed = $true
} else {
    Todo "新增 <add key=`"UploadRoot`" value=`"$UploadRoot`" />"
    $m = [regex]::Match($text, '([ \t]*)</appSettings>')
    if (-not $m.Success) { Stop-Script "找不到 </appSettings>，请手工添加 UploadRoot" }
    $line = $m.Groups[1].Value + '  <add key="UploadRoot" value="' + (XmlAttr $UploadRoot) + '" />' + $nl
    $text = $text.Insert($m.Index, $line)
    $changed = $true
}

$fileNodes = $doc.SelectNodes('/configuration/log4net/appender/file[@value]')
if ($fileNodes.Count -eq 0) { Info "未找到 log4net <file value=...>，跳过" }
$l4s = $text.IndexOf('<log4net>'); $l4e = $text.IndexOf('</log4net>')
foreach ($n in $fileNodes) {
    $old = $n.GetAttribute('value')
    $target = Join-Path $LogDir ([IO.Path]::GetFileName($old))
    if ($old -eq $target) { Ok "log4net 日志 = $target"; continue }
    if ($l4s -lt 0 -or $l4e -lt $l4s) { Stop-Script "无法定位 <log4net> 节，请手工把日志路径改为 $target" }
    Todo "log4net 日志: '$old' -> '$target'"
    $section = $text.Substring($l4s, $l4e - $l4s)
    $pattern = '(<file\s+value\s*=\s*")' + [regex]::Escape((XmlAttr $old)) + '(")'
    $t = XmlAttr $target
    $newSection = [regex]::Replace($section, $pattern, { param($m) $m.Groups[1].Value + $t + $m.Groups[2].Value })
    if ($newSection -eq $section) { Stop-Script "log4net <file> 的写法无法自动修改，请手工改为 $target" }
    $text = $text.Substring(0, $l4s) + $newSection + $text.Substring($l4e)
    $l4e = $text.IndexOf('</log4net>')
    $changed = $true
}

if ($changed) {
    try { $null = (New-Object System.Xml.XmlDocument).LoadXml($text) } catch { Stop-Script "修改后的 Web.config 不是合法 XML，未保存：$($_.Exception.Message)" }
}
if ($changed -and $Apply) {
    $bak = "$webConfig.bak-$ts"
    Copy-Item -LiteralPath $webConfig -Destination $bak
    Info "已备份: $bak（网站目录中的 .bak 不会被 IIS 提供下载，确认无误后可移到归档目录）"
    [IO.File]::WriteAllText($webConfig, $text, $enc)
    Ok "Web.config 已保存（应用会自动重启）"
}

# 只报告、不自动修改的安全项（由 Verify-Deployment.ps1 判定）
$sw = $doc.SelectSingleNode('/configuration/system.web')
$comp = if ($sw) { $sw.SelectSingleNode('compilation') } else { $null }
if ($comp -and $comp.GetAttribute('debug') -eq 'true') { Write-Host "   [注意] compilation debug=true，请手工改为 false" -ForegroundColor Red }
if (Select-String -LiteralPath $webConfig -Pattern '(user id|uid)\s*=\s*sa\s*;' -Quiet) { Write-Host "   [注意] 连接字符串仍使用 sa，DBA 执行 DB-Hardening.sql 后改为 hudata_app" -ForegroundColor Red }

# ---------- 4. 回收应用程序池 ----------
Step '4. 回收应用程序池（解除对旧日志文件的占用）'
$oldLog = Join-Path $SitePath 'ServerLog.txt'
if ($changed -or (Test-Path -LiteralPath $oldLog)) {
    if (Test-Path -LiteralPath $appcmd) {
        Todo "appcmd recycle apppool /apppool.name:$AppPool"
        if ($Apply) { & $appcmd recycle apppool "/apppool.name:$AppPool" | ForEach-Object { Info $_ }; Start-Sleep -Seconds 3 }
    } else { Info "未找到 appcmd.exe，请在 IIS 管理器中手工回收应用程序池 $AppPool" }
} else { Ok "无需回收" }

# ---------- 5. 移动日志与旧目录 ----------
Step '5. 移动 ServerLog.txt 与旧目录'
foreach ($f in Get-ChildItem -LiteralPath $SitePath -File -Filter 'ServerLog*.txt' -ErrorAction SilentlyContinue) {
    $dest = Join-Path $LogDir $f.Name
    if (Test-Path -LiteralPath $dest) { $dest = Join-Path $LogDir ($f.BaseName + "-site-$ts" + $f.Extension) }
    Todo "移动 $($f.FullName) -> $dest"
    if ($Apply) {
        $moved = $false
        for ($i = 0; $i -lt 5 -and -not $moved; $i++) {
            try { Move-Item -LiteralPath $f.FullName -Destination $dest; $moved = $true } catch { Start-Sleep -Seconds 2 }
        }
        if (-not $moved) { Write-Host "   [失败] $($f.Name) 被占用，稍后手工移动" -ForegroundColor Red }
    }
}

foreach ($name in $OldFolders) {
    $src = Join-Path $SitePath $name
    if (-not (Test-Path -LiteralPath $src)) { Ok "网站目录中没有 $name"; continue }
    $files = @(Get-ChildItem -LiteralPath $src -Recurse -File -Force -ErrorAction SilentlyContinue)
    $newest = $files | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    Info ("$name：{0} 个文件，最近修改 {1}" -f $files.Count, $(if ($newest) { $newest.LastWriteTime } else { '-' }))
    $dest = Join-Path $ArchiveDir $name
    if (Test-Path -LiteralPath $dest) { $dest = "$dest-$ts" }
    Todo "移动 $src -> $dest"
    if ($Apply) {
        if (-not (Test-Path -LiteralPath $ArchiveDir)) { New-Item -ItemType Directory -Path $ArchiveDir | Out-Null }
        Move-Item -LiteralPath $src -Destination $dest
    }
}

# ---------- 6. 发布后复查 ----------
Step '6. 发布后复查'
if (-not $Apply) {
    Info "仅检查模式，跳过复查。"
} elseif ($BaseUrl) {
    $verify = Join-Path $PSScriptRoot 'Verify-Deployment.ps1'
    $vArgs = @{ BaseUrl = $BaseUrl; SitePath = $SitePath; UploadRoot = $UploadRoot }
    if ($Baseline) { $vArgs.Baseline = $Baseline }
    & $verify @vArgs
    if ($LASTEXITCODE -ne 0) { Write-Host "   复查有失败项，见上文。" -ForegroundColor Red }
} else {
    Info "未指定 -BaseUrl，跳过。可单独运行: .\Verify-Deployment.ps1 -BaseUrl https://<站点地址> -SitePath $SitePath"
}

Write-Host ""
if ($Apply) {
    Write-Host "完成。请登录网站，在 Revival 页面导入一个 Excel，确认 $UploadRoot\tempFile 下生成了新文件；访问 /ServerLog.txt 应为 404。" -ForegroundColor Green
    Write-Host "执行完后，在 Deploy/SERVER-SETUP.md 的操作日志中把对应条目改为“已完成”。" -ForegroundColor Green
    Stop-Transcript | Out-Null
} else {
    Write-Host "以上为将要执行的操作。确认无误后加 -Apply 再运行一次。" -ForegroundColor Magenta
}
exit 0
