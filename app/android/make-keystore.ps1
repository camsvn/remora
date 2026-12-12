# Creates the family release keystore and android/key.properties, once per family.
#
#   pwsh -File app/android/make-keystore.ps1
#
# The password is random (24 letters/digits), never printed, and copied to the
# clipboard so you can paste it into a password manager. Refuses to overwrite
# an existing keystore or key.properties: replacing the key would stop every
# installed copy of the app from accepting updates.
param(
    [string]$StoreFile = (Join-Path $HOME '.android-keys\tvremote.jks'),
    [string]$PropertiesFile = (Join-Path $PSScriptRoot 'key.properties'),
    [switch]$NoClipboard
)
$ErrorActionPreference = 'Stop'

$keytool = Join-Path $env:ProgramFiles 'Android\Android Studio\jbr\bin\keytool.exe'
if (-not (Test-Path $keytool)) { throw "keytool not found at $keytool (it ships with Android Studio)." }
if (Test-Path $StoreFile) { throw "A keystore already exists at $StoreFile. Not replacing it." }
if (Test-Path $PropertiesFile) { throw "$PropertiesFile already exists. Not replacing it." }

# Letters and digits only: no character that needs escaping in a .properties
# file, and no look-alikes (0/O, 1/l/I) if it ever has to be typed by hand.
$chars = [char[]]'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'
$password = -join (1..24 | ForEach-Object {
        $chars[[Security.Cryptography.RandomNumberGenerator]::GetInt32($chars.Length)]
    })

New-Item -ItemType Directory -Force (Split-Path $StoreFile) | Out-Null
try {
    # Passed through an environment variable so it never appears on a command line.
    $env:KS_PASS = $password
    & $keytool -genkeypair -keystore $StoreFile -alias tvremote -keyalg RSA -keysize 2048 `
        -validity 10000 -dname 'CN=Remora' -storepass:env KS_PASS -keypass:env KS_PASS
    if ($LASTEXITCODE -ne 0) { throw "keytool failed (exit $LASTEXITCODE)." }
}
finally {
    Remove-Item Env:KS_PASS -ErrorAction SilentlyContinue
}

# Forward slashes: a backslash is an escape character in .properties files.
# PKCS12 keystores have one password, so keyPassword = storePassword.
@(
    "storePassword=$password"
    "keyPassword=$password"
    'keyAlias=tvremote'
    "storeFile=$($StoreFile -replace '\\', '/')"
) | Set-Content -Encoding ascii $PropertiesFile

Write-Host "Keystore:       $StoreFile"
Write-Host "key.properties: $PropertiesFile"
if ($NoClipboard) {
    Write-Host 'The password is in key.properties.'
}
else {
    Set-Clipboard $password
    Write-Host 'The password is on your clipboard: paste it into your password manager now.'
}
Write-Host 'Back up the keystore file too. Without both, the app can never be updated in place.'
