# Installs the fork's latest published release. Runs as SYSTEM from a scheduled task, so it must
# stay in a folder only administrators can write to: install-updater.ps1 puts it there.
#
#   update.ps1             install a newer release if nobody is connected
#   update.ps1 -Check      report what would happen and change nothing
#   update.ps1 -Rollback   go back to the previous installer and skip the current release
param([switch]$Check, [switch]$Rollback)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Repo = 'harrickeyh/rustdesk'
$StateFile = Join-Path $PSScriptRoot 'state.json'
$LogFile = Join-Path $PSScriptRoot 'update.log'
$CurrentMsi = Join-Path $PSScriptRoot 'current.msi'
$PreviousMsi = Join-Path $PSScriptRoot 'previous.msi'
$NewMsi = Join-Path $PSScriptRoot 'new.msi'

function Write-Log([string]$Text) {
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Text"
    Write-Output $line
    if (-not $Check) { Add-Content -Path $LogFile -Value $line -Encoding UTF8 }
}

function Get-State {
    $state = @{ installed = ''; bad = '' }
    if (Test-Path $StateFile) {
        $saved = Get-Content $StateFile -Raw | ConvertFrom-Json
        $state.installed = [string]$saved.installed
        $state.bad = [string]$saved.bad
    }
    $state
}

function Save-State($State) { $State | ConvertTo-Json | Set-Content $StateFile -Encoding UTF8 }

function Get-RustDeskProcess([string]$Argument) {
    Get-CimInstance Win32_Process -Filter "Name='rustdesk.exe'" |
        Where-Object { $_.CommandLine -match "$Argument(\s|`"|$)" }
}

# RustDesk keeps a --cm process open while someone is connected to this PC.
function Test-Connected { [bool](Get-RustDeskProcess '--cm') }

function Test-Healthy {
    $deadline = (Get-Date).AddMinutes(3)
    $good = 0
    while ((Get-Date) -lt $deadline) {
        $service = Get-Service RustDesk -ErrorAction SilentlyContinue
        if ($service -and $service.Status -eq 'Running' -and (Get-RustDeskProcess '--server')) { $good++ } else { $good = 0 }
        if ($good -ge 6) { return $true }
        Start-Sleep -Seconds 5
    }
    $false
}

function Invoke-Msi([string]$Arguments) {
    $p = Start-Process "$env:SystemRoot\System32\msiexec.exe" -ArgumentList "$Arguments /qn /norestart" -Wait -PassThru
    $p.ExitCode
}

function Install-Msi([string]$Path) {
    $options = 'LAUNCH_TRAY_APP=N'
    if (-not (Get-Printer -Name 'RustDesk*' -ErrorAction SilentlyContinue)) { $options += ' INSTALLPRINTER=0' }
    Invoke-Msi "/i `"$Path`" $options"
}

# The installer refuses downgrades, so an older one needs the current one removed first.
function Restore-Msi([string]$Path) {
    Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' |
        Where-Object { $_.GetValue('DisplayName') -eq 'RustDesk' -and $_.GetValue('WindowsInstaller') -eq 1 } |
        ForEach-Object { Write-Log "Uninstall exit code: $(Invoke-Msi "/x $($_.PSChildName)")" }
    Write-Log "Reinstall exit code: $(Install-Msi $Path)"
    Test-Healthy
}

try {
    $state = Get-State

    if ($Rollback) {
        if (-not (Test-Path $PreviousMsi)) { throw 'There is no previous installer to go back to.' }
        Write-Log "Rolling back from '$($state.installed)'."
        $healthy = Restore-Msi $PreviousMsi
        $state.bad = $state.installed
        $state.installed = 'rolled-back'
        Move-Item $PreviousMsi $CurrentMsi -Force
        Save-State $state
        Write-Log "Rollback finished; RustDesk is running: $healthy"
        exit ([int](-not $healthy))
    }

    try {
        $release = Invoke-RestMethod "https://api.github.com/repos/$Repo/releases/latest" -Headers @{ 'User-Agent' = 'rustdesk-fork-updater' }
    } catch {
        if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404) {
            Write-Log 'The fork has no published release yet.'
            exit 0
        }
        throw
    }
    $tag = [string]$release.tag_name
    if ($tag -notmatch '^fork-') { Write-Log "Ignoring release '$tag'."; exit 0 }
    if ($tag -eq $state.installed) { Write-Log "Up to date ($tag)."; exit 0 }
    if ($tag -eq $state.bad) { Write-Log "Skipping $tag, which failed or was rolled back."; exit 0 }

    $asset = @($release.assets | Where-Object { $_.name -match 'x86_64\.msi$' })
    if ($asset.Count -ne 1) { throw "Expected one x86_64 MSI in $tag, found $($asset.Count)." }
    if ($asset[0].digest -notmatch '^sha256:([0-9a-f]{64})$') { throw "$tag has no SHA-256 checksum." }
    $sha256 = $Matches[1]

    if ($Check) { Write-Log "Would install $tag ($($asset[0].name)). Someone connected: $(Test-Connected)"; exit 0 }

    Write-Log "Downloading $tag."
    Invoke-WebRequest $asset[0].browser_download_url -OutFile $NewMsi -UseBasicParsing
    if ((Get-FileHash $NewMsi -Algorithm SHA256).Hash -ne $sha256) { throw "Checksum mismatch for $tag." }

    $giveUp = (Get-Date).AddHours(3)
    while (Test-Connected) {
        if ((Get-Date) -gt $giveUp) { Write-Log 'Someone is still connected; trying again next time.'; exit 0 }
        Start-Sleep -Seconds 300
    }

    $code = Install-Msi $NewMsi
    Write-Log "Install exit code for ${tag}: $code"
    if (Test-Healthy) {
        if ($code -notin 0, 1641, 3010) { throw "$tag did not install; the old version is still running." }
        if (Test-Path $CurrentMsi) { Move-Item $CurrentMsi $PreviousMsi -Force }
        Move-Item $NewMsi $CurrentMsi -Force
        $state.installed = $tag
        Save-State $state
        Write-Log "Updated to $tag."
        exit 0
    }

    $state.bad = $tag
    Save-State $state
    if (-not (Test-Path $CurrentMsi)) { throw "$tag is not running and there is no earlier installer to restore." }
    Write-Log "$tag is not running; restoring the earlier version."
    Write-Log "Restored; RustDesk is running: $(Restore-Msi $CurrentMsi)"
    exit 1
} catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    exit 1
} finally {
    if (-not $Check) { Remove-Item $NewMsi -Force -ErrorAction SilentlyContinue }
}
