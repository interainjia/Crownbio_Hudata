<#
.SYNOPSIS
  一次性安装（正式服务器，管理员 PowerShell）。可以重复运行，不会覆盖服务器上已改过的配置。
    1. 建目录，只允许 Administrators 和 SYSTEM 访问（任务以 SYSTEM 运行，别人能改脚本就等于拿到 SYSTEM 权限）
    2. 拷脚本和配置
    3. 注册计划任务 HuData-DailyCheck（每天 08:00 北京时间）和 HuData-RealtimeCheck（每 5 分钟）
.EXAMPLE
  .\Install-DailyCheckTask.ps1 -WhatIfOnly
#>
param(
    # 必须在网站目录之外
    [string]$InstallDir = 'D:\Task Scheduler\DailyCheck',
    [switch]$WhatIfOnly
)
$ErrorActionPreference = 'Stop'

$me = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $WhatIfOnly -and -not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Write-Host '必须以管理员身份运行。' -ForegroundColor Red; exit 2 }

# 服务器不一定是北京时区，换算成本机时间
$cn = [datetime]::SpecifyKind([datetime]::UtcNow.AddHours(8).Date.AddHours(8), 'Unspecified')
$at = [TimeZoneInfo]::ConvertTime($cn, [TimeZoneInfo]::FindSystemTimeZoneById('China Standard Time'), [TimeZoneInfo]::Local)
$today = [datetime]::Today.Add($at.TimeOfDay)
Write-Host "目录 $InstallDir；日报时间：北京时间 08:00 = 本机 $($today.ToString('HH:mm'))（$([TimeZoneInfo]::Local.Id)）"
if ([TimeZoneInfo]::Local.SupportsDaylightSavingTime) { Write-Host '注意：本机时区有夏令时，切换后日报会差 1 小时，重新运行本脚本即可改正。' -ForegroundColor Yellow }
if ($WhatIfOnly) { Write-Host '（-WhatIfOnly，没有改动）'; exit 0 }

New-Item -ItemType Directory -Force $InstallDir | Out-Null
# S-1-5-32-544 = Administrators，S-1-5-18 = SYSTEM；用 SID 不受系统语言影响
& icacls.exe $InstallDir /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' | Out-Null
if ($LASTEXITCODE -ne 0) { throw "设置目录权限失败（icacls 退出码 $LASTEXITCODE）" }

foreach ($f in 'DailyCheck.ps1', 'dailycheck.config.json', 'Install-DailyCheckTask.ps1') {
    $src = Join-Path $PSScriptRoot $f; $dst = Join-Path $InstallDir $f
    if ($src -eq $dst) { continue }
    if ($f -like '*.json' -and (Test-Path $dst)) { Write-Host "保留服务器上的 $f"; continue }
    Copy-Item $src $dst -Force
    Write-Host "已拷贝 $f"
}

$exe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$daily = New-ScheduledTaskTrigger -Daily -At $today
# 错开整点，避免和日报同时开始
$realtime = New-ScheduledTaskTrigger -Once -At ([datetime]::Today.AddMinutes(2)) -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration (New-TimeSpan -Days 3650)
foreach ($t in @(@('HuData-DailyCheck', 'Daily', $daily, 60), @('HuData-RealtimeCheck', 'Realtime', $realtime, 10))) {
    $action = New-ScheduledTaskAction -Execute $exe -WorkingDirectory $InstallDir `
        -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$InstallDir\DailyCheck.ps1`" -Mode $($t[1])"
    $set = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes $t[3])
    Register-ScheduledTask -TaskName $t[0] -Action $action -Trigger $t[2] -Settings $set -User 'SYSTEM' -RunLevel Highest -Force | Out-Null
    # Register-ScheduledTask 失败时不一定抛异常，以任务实际存在为准
    if (-not (Get-ScheduledTask -TaskName $t[0] -ErrorAction SilentlyContinue)) { throw "计划任务 $($t[0]) 没有建出来" }
    Write-Host "已注册 $($t[0])" -ForegroundColor Green
}
Write-Host "`n下一步：填 $InstallDir\dailycheck.config.json 里的 Mail.To、Backup.Dir、Backup.Patterns 和 Backup.S3，然后试跑（不发信）："
Write-Host "  powershell -NoLogo -ExecutionPolicy Bypass -File `"$InstallDir\DailyCheck.ps1`" -Mode Daily -DryRun"
