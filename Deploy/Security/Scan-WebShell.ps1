<#
.SYNOPSIS
  扫描源码仓库、发布包或线上网站目录中的 WebShell / 后门特征（措施 ⑤ ⑥）。

.DESCRIPTION
  发布前对仓库和发布包（如 CrownbioHubase\obj\Release\Package\PackageTmp 或 FolderProfile 发布目录）各扫一次，
  发布后对服务器网站目录和上传目录再扫一次。发现问题时退出码为 1，可直接用于 CI / 发布流水线。

  检查内容：
   1. 文件内容特征：GeorgHello、Request.Form["pwd"]、ProcessStartInfo、cmd.exe、eval(Request...)、
      Assembly.Load(Convert.FromBase64String…)、蚁剑/冰蝎/哥斯拉常见特征等；
   2. 不应出现的服务端脚本和可执行文件：.asp .php .jsp .cer .asa .cdx .shtml .soap .rem 等，
      以及 .exe .bat .cmd .ps1 .psm1 .vbs .vbe .wsf .jse .hta .scr .com；
   3. 上传目录（UploadUser、File、tempFile、Husbandry、HudataUploads）中出现的任何可执行脚本（.aspx .ashx .asmx .config .dll …）；
   4. 可选：与基线清单（-Baseline，上一版发布时生成的 SHA256 清单）比较，列出新增/被修改的 .aspx/.ashx/.asmx/.dll/.config 文件。

.EXAMPLE
  # 扫描仓库
  .\Scan-WebShell.ps1 -Path ..\..
  # 扫描发布包，并生成基线
  .\Scan-WebShell.ps1 -Path D:\Publish\HuData -WriteBaseline D:\Publish\HuData.baseline.json
  # 发布后扫描线上目录，并与基线比较
  .\Scan-WebShell.ps1 -Path D:\WebSites\HuData -Baseline D:\Publish\HuData.baseline.json -ExtraPath D:\WebSites\HudataUploads
#>
param(
    [Parameter(Mandatory = $true)][string]$Path,
    [string[]]$ExtraPath = @(),
    [string]$Baseline,
    [string]$WriteBaseline
)

$ErrorActionPreference = 'Stop'
$findings = New-Object System.Collections.Generic.List[object]
function Add-Finding($type, $file, $detail) { $findings.Add([pscustomobject]@{ Type = $type; File = $file; Detail = $detail }) }

# 内容特征（正则，不区分大小写）
$signatures = @(
    'GeorgHello',                                   # reGeorg 隧道
    'Request\.Form\s*\[\s*"?pwd"?\s*\]',
    'Request\.(Form|QueryString|Params|Item)?\s*\[\s*"(pass|password|z|z0|z1|cmd|exec|ant)"\s*\]',
    'ProcessStartInfo',
    'cmd\.exe',
    'powershell(\.exe)?\s+-(e|enc|encodedcommand|nop|w\s+hidden)',
    'eval\s*\(\s*Request',
    'Assembly\.Load\s*\(\s*(Convert\.FromBase64String|Request)',
    'System\.Reflection\.Assembly\.Load\(',
    'Microsoft\.JScript\.Eval',
    'CreateObject\s*\(\s*"WScript\.Shell"',
    'Server\.CreateObject\s*\(\s*"(WScript|Shell|Scripting\.FileSystemObject)',
    'Response\.Write\s*\(\s*Request',
    'e45e329feb5d925b',                             # 冰蝎默认密钥
    'rebeyond',
    'AntSword',
    'Godzilla',
    'xp_cmdshell',
    'sp_oacreate'
)
$sigRegex = [regex]::new(($signatures -join '|'), 'IgnoreCase')

# 允许包含上述字符串的已知文件（第三方库/本脚本自身），按需补充
$allowList = @(
    'sh_main.min.js',   # poshytip 自带的语法高亮库，eval(request 为误报
    'Scan-WebShell.ps1', 'Verify-Deployment.ps1', 'DB-Hardening.sql', 'DB-Audit.sql', 'SECURITY-HARDENING.md', 'ChangeLogs.md'
)

$scanExt = @('.aspx', '.ashx', '.asmx', '.ascx', '.master', '.asax', '.cs', '.vb', '.config', '.cshtml', '.vbhtml', '.svc',
             '.asp', '.asa', '.cer', '.cdx', '.php', '.jsp', '.jspx', '.shtml', '.stm', '.soap', '.rem', '.txt', '.js', '.html', '.htm', '.xml', '.json', '.ps1', '.bat', '.cmd')
$forbiddenExt = @('.asp', '.asa', '.cer', '.cdx', '.php', '.php5', '.phtml', '.jsp', '.jspx', '.shtml', '.stm', '.soap', '.rem', '.exe', '.bat', '.cmd', '.ps1', '.vbs',
                  '.wsf', '.vbe', '.jse', '.hta', '.scr', '.com', '.psm1')   # Windows 可直接执行的脚本/程序
$uploadDirNames = @('UploadUser', 'tempFile', 'Husbandry', 'HudataUploads', 'File', 'TempImageFiles')
$executableExt = @('.aspx', '.ashx', '.asmx', '.ascx', '.asax', '.master', '.config', '.cshtml', '.vbhtml', '.svc', '.dll', '.exe', '.asp', '.php', '.jsp', '.cer', '.asa', '.soap', '.rem', '.shtml')

$skipDirs = '\\(\.git|\.vs|node_modules|packages|obj\\(Debug|Release)\\(?!Package))\\'

$roots = @($Path) + $ExtraPath | Where-Object { $_ -and (Test-Path $_) } | ForEach-Object { (Resolve-Path $_).Path }
foreach ($root in $roots) {
    Write-Host "Scanning $root ..."
    Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
        $f = $_
        $full = $f.FullName
        if ($full -match $skipDirs -and $full -notmatch 'PackageTmp') { return }
        $ext = $f.Extension.ToLowerInvariant()
        $rel = $full.Substring($root.Length).TrimStart('\')

        # 2. 不应出现的服务端脚本 / 可执行文件
        if ($forbiddenExt -contains $ext -and $allowList -notcontains $f.Name -and $rel -notmatch '^Deploy\\') {
            Add-Finding 'ForbiddenFileType' $full $ext
        }
        # 双扩展名、NTFS 备用数据流伪装（如 a.aspx;.jpg / a.aspx.xlsx）
        if ($f.Name -match '\.(aspx|ashx|asmx|asp|php|cer|asa)([;\s]|\.(?!(cs|vb|designer\.cs|designer\.vb|resx)$))') {
            Add-Finding 'SuspiciousName' $full $f.Name
        }

        # 3. 上传/文件目录中的可执行脚本
        $inUpload = $false
        foreach ($d in $uploadDirNames) { if ($full -match "\\$d\\") { $inUpload = $true; break } }
        if ($inUpload -and $executableExt -contains $ext) {
            Add-Finding 'ScriptInUploadDir' $full $ext
        }

        # 1. 内容特征
        if ($scanExt -contains $ext -and $f.Length -lt 20MB -and $allowList -notcontains $f.Name) {
            $text = $null
            try { $text = [System.IO.File]::ReadAllText($full) } catch { }
            if ($text) {
                $m = $sigRegex.Matches($text)
                if ($m.Count -gt 0) {
                    $hits = ($m | ForEach-Object { $_.Value } | Select-Object -Unique) -join ', '
                    Add-Finding 'Signature' $full $hits
                }
            }
        }
    }
}

# 4. 基线比较 / 生成
$watchExt = @('.aspx', '.ashx', '.asmx', '.ascx', '.asax', '.master', '.config', '.dll', '.svc', '.cshtml')
function Get-Manifest($root) {
    $h = @{}
    Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $watchExt -contains $_.Extension.ToLowerInvariant() } |
        ForEach-Object { $h[$_.FullName.Substring($root.Length).TrimStart('\')] = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
    return $h
}
$rootMain = (Resolve-Path $Path).Path
if ($WriteBaseline) {
    Get-Manifest $rootMain | ConvertTo-Json | Set-Content -LiteralPath $WriteBaseline -Encoding UTF8
    Write-Host "Baseline written: $WriteBaseline"
}
if ($Baseline) {
    $base = @{}
    (Get-Content -LiteralPath $Baseline -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $base[$_.Name] = $_.Value }
    $now = Get-Manifest $rootMain
    foreach ($k in $now.Keys) {
        if (-not $base.ContainsKey($k)) { Add-Finding 'NewFileSinceBaseline' (Join-Path $rootMain $k) 'not in baseline' }
        elseif ($base[$k] -ne $now[$k]) {
            # 根目录 Web.config 在服务器上本来就与发布包不同（连接字符串、UploadRoot 等），不计为问题
            if ($k -eq 'Web.config') { Write-Host "Note: Web.config differs from baseline (expected on server)."; continue }
            Add-Finding 'ModifiedSinceBaseline' (Join-Path $rootMain $k) 'hash differs'
        }
    }
}

if ($findings.Count -eq 0) {
    Write-Host "OK: no WebShell indicators found." -ForegroundColor Green
    exit 0
}
$findings | Sort-Object Type, File | Format-Table -AutoSize -Wrap
Write-Host ("FOUND {0} issue(s). Review every item before publishing." -f $findings.Count) -ForegroundColor Red
exit 1
