# Sets up the weekly RustDesk update task. Asks for administrator approval once.
#   install-updater.ps1            install or refresh the task
#   install-updater.ps1 -Remove    remove the task and its files
param([switch]$Remove)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$TaskName = 'RustDesk fork updater'
$Dir = Join-Path $env:ProgramFiles 'RustDeskForkUpdater'

$me = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $arguments = "-NoProfile -ExecutionPolicy Bypass -NoExit -File `"$PSCommandPath`""
    if ($Remove) { $arguments += ' -Remove' }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $arguments
    return
}

if ($Remove) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    if (Test-Path $Dir) { Remove-Item $Dir -Recurse -Force }
    Write-Host 'Removed the updater. RustDesk itself was not changed.'
    return
}

New-Item -ItemType Directory -Path $Dir -Force | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'update.ps1') $Dir -Force

# Keep the October build, which this PC runs now, as the first version to fall back to.
$current = Join-Path $Dir 'current.msi'
if (-not (Test-Path $current)) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $seed = Join-Path $Dir 'seed.msi'
    Invoke-WebRequest 'https://github.com/harrickeyh/rustdesk/releases/download/nightly/rustdesk-1.5.0-x86_64.msi' -OutFile $seed -UseBasicParsing
    if ((Get-FileHash $seed -Algorithm SHA256).Hash -ne '94e2458b4701124bbd5a830121fe92bf1d1ee8694eb9e98af9afb5a19d88ea91') {
        Remove-Item $seed -Force
        throw 'The fallback installer does not match its known checksum.'
    }
    Move-Item $seed $current
}

$powershell = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$action = New-ScheduledTaskAction -Execute $powershell -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Dir\update.ps1`""
$trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday -At '4:30 AM'
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -RunOnlyIfNetworkAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 4) -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null

Write-Host "Done. It checks every Monday at 4:30 AM. Log: $Dir\update.log"
& $powershell -NoProfile -ExecutionPolicy Bypass -File "$Dir\update.ps1" -Check
