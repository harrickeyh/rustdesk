# Creates the fork's permanent Android signing key and its sync deploy key, then walks you through
# pasting them into GitHub. Values go to the clipboard and are never printed.
# Running it again reuses the keys already created.
#   -GenerateOnly   create the keys and stop
param([switch]$GenerateOnly, [string]$Dir = (Join-Path $HOME 'rustdesk-fork-keys'))

$ErrorActionPreference = 'Stop'
$Repo = 'https://github.com/harrickeyh/rustdesk'
$Alias = 'rustdesk-fork'

$openssl = (Get-Command openssl -ErrorAction SilentlyContinue).Source
if (-not $openssl) {
    $git = (Get-Command git).Source
    $openssl = foreach ($up in '..\..', '..\..\..') {
        $candidate = Join-Path (Split-Path $git) "$up\mingw64\bin\openssl.exe"
        if (Test-Path $candidate) { $candidate; break }
    }
    if (-not $openssl) { $openssl = Join-Path (& git --exec-path) '..\..\bin\openssl.exe' }
}
if (-not (Test-Path $openssl)) { throw 'openssl was not found; it comes with Git for Windows.' }

New-Item -ItemType Directory -Path $Dir -Force | Out-Null
& icacls $Dir /inheritance:r /grant:r "$([Security.Principal.WindowsIdentity]::GetCurrent().Name):(OI)(CI)F" | Out-Null

$store = Join-Path $Dir 'android-signing.p12'
$passFile = Join-Path $Dir 'android-signing-password.txt'
$deployKey = Join-Path $Dir 'sync-deploy-key'

if (-not (Test-Path $store)) {
    $bytes = New-Object byte[] 24
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($bytes)
    $rng.Dispose()
    [IO.File]::WriteAllText($passFile, (-join ($bytes | ForEach-Object { $_.ToString('x2') })))
    $key = Join-Path $Dir 'tmp-key.pem'
    $cert = Join-Path $Dir 'tmp-cert.pem'
    # Windows PowerShell turns a program's stderr output into an error under 'Stop'.
    $ErrorActionPreference = 'Continue'
    try {
        & $openssl req -x509 -newkey rsa:4096 -sha256 -days 10950 -nodes -subj "/CN=$Alias" -keyout $key -out $cert 2>$null
        if ($LASTEXITCODE) { throw 'Could not create the Android signing key.' }
        & $openssl pkcs12 -export -inkey $key -in $cert -name $Alias -out $store -passout "file:$passFile"
        if ($LASTEXITCODE) { throw 'Could not create the Android keystore.' }
    } finally {
        Remove-Item $key, $cert -Force -ErrorAction SilentlyContinue
    }
    $ErrorActionPreference = 'Stop'
}
if (-not (Test-Path $deployKey)) {
    # cmd passes the empty passphrase the same way under every PowerShell version.
    & cmd /c "ssh-keygen -q -t ed25519 -N `"`" -C rustdesk-fork-sync -f `"$deployKey`""
    if ($LASTEXITCODE) { throw 'Could not create the deploy key.' }
}
Write-Host "Keys are in $Dir"
Write-Host 'Back that folder up somewhere private: without it, a future phone update needs a reinstall.'
if ($GenerateOnly) { return }

$password = [IO.File]::ReadAllText($passFile)

Write-Host "`n1 of 6: the deploy key. On the page that opens, enter any title, paste into Key,"
Write-Host 'tick "Allow write access", then click Add key.'
Set-Clipboard ([IO.File]::ReadAllText("$deployKey.pub").Trim())
Start-Process "$Repo/settings/keys/new"
Read-Host 'Press Enter when it is added'

$secrets = [ordered]@{
    FORK_SYNC_DEPLOY_KEY      = [IO.File]::ReadAllText($deployKey)
    ANDROID_ALIAS             = $Alias
    ANDROID_KEY_STORE_PASSWORD = $password
    ANDROID_KEY_PASSWORD      = $password
    ANDROID_SIGNING_KEY       = [Convert]::ToBase64String([IO.File]::ReadAllBytes($store))
}
$i = 2
foreach ($name in $secrets.Keys) {
    Write-Host "`n$i of 6: on the page that opens, type the name $name, paste into Secret, click Add secret."
    Set-Clipboard $secrets[$name]
    Start-Process "$Repo/settings/secrets/actions/new"
    Read-Host 'Press Enter when it is added'
    $i++
}
Set-Clipboard ' '
Write-Host "`nAll set. If you use Windows clipboard history (Win+V), clear it now."
