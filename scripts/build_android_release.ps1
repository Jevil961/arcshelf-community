param(
    [ValidateSet('arm64-v8a', 'armeabi-v7a', 'x86_64')][string]$Architecture = 'arm64-v8a',
    [string]$SigningDirectory = (Join-Path $env:USERPROFILE '.arcshelf\signing'),
    [string]$UpdatePublicKeyFile,
    [string]$UpdateUrl = 'https://raw.githubusercontent.com/Jevil961/arcshelf-community/main/app-update.json'
)
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if (-not $UpdatePublicKeyFile) { $UpdatePublicKeyFile = Join-Path $root 'config\update-public-key.txt' }
$key = (Get-Content -LiteralPath $UpdatePublicKeyFile -Raw -Encoding UTF8).Trim()
if ($key -notmatch '^[A-Za-z0-9._-]{1,64}:[A-Za-z0-9+/]{43}=$') { throw 'Update key must be shell-safe key-id:base64.' }
if ($UpdateUrl -notmatch '^https://[^/@]+/') { throw 'Update channel must use HTTPS.' }
$keystore = Join-Path $SigningDirectory 'arcshelf-community-release-2026.jks'
$credentialFile = Join-Path $SigningDirectory 'arcshelf-community-release-credentials.clixml'
$apksigner = Join-Path $env:ANDROID_HOME 'build-tools\36.0.0\apksigner.bat'
$aapt = Join-Path $env:ANDROID_HOME 'build-tools\36.0.0\aapt.exe'
$keytool = Join-Path $env:JAVA_HOME 'bin\keytool.exe'
foreach ($file in @($keystore, $credentialFile, $apksigner, $aapt, $keytool)) {
    if (-not (Test-Path -LiteralPath $file)) { throw "Missing release input: $file" }
}
$version = (Get-Content (Join-Path $root 'pubspec.yaml') -Encoding UTF8 | Select-String '^version:\s*(\d+\.\d+\.\d+)\+(\d+)$').Matches
if ($version.Count -ne 1) { throw 'Use version x.y.z+build in pubspec.yaml.' }
$name = $version[0].Groups[1].Value
$code = $version[0].Groups[2].Value
$output = Join-Path $root "ArcShelf-Community-$name+$code-$Architecture-release.apk"
$symbols = Join-Path $env:USERPROFILE ".arcshelf\symbols\ArcShelf-Community-$name+$code-$Architecture"
if ((Test-Path -LiteralPath $output) -or (Test-Path -LiteralPath "$output.release.json")) { throw 'Release already exists. Increment both version name and build number.' }
New-Item -ItemType Directory -Path $symbols -Force | Out-Null
$certificatePath = Join-Path $symbols 'signer-public.der'
$password = (Import-Clixml -LiteralPath $credentialFile).GetNetworkCredential().Password
try {
    $env:ARCSHELF_ANDROID_KEYSTORE_PATH = $keystore
    $env:ARCSHELF_ANDROID_KEY_ALIAS = 'arcshelf-community-release'
    $env:ARCSHELF_ANDROID_STORE_PASSWORD = $password
    $env:ARCSHELF_ANDROID_KEY_PASSWORD = $password
    & $keytool -exportcert -keystore $keystore -alias arcshelf-community-release `
        -storepass:env ARCSHELF_ANDROID_STORE_PASSWORD -file $certificatePath
    if ($LASTEXITCODE -ne 0) { throw 'Cannot read community certificate.' }
    $pin = (Get-FileHash -LiteralPath $certificatePath -Algorithm SHA256).Hash.ToLowerInvariant()
    $platform = @{'arm64-v8a'='android-arm64';'armeabi-v7a'='android-arm';'x86_64'='android-x64'}[$Architecture]
    Push-Location $root
    try {
        & flutter build apk --release --obfuscate --extra-gen-snapshot-options=--strip "--split-debug-info=$symbols" "--target-platform=$platform" `
            "--dart-define=UPDATE_ED25519_PUBLIC_KEYS=$key" "--dart-define=UPDATE_TRUSTED_CERT_SHA256=$pin" `
            "--dart-define=COMMUNITY_UPDATE_URL=$UpdateUrl"
        if ($LASTEXITCODE -ne 0) { throw 'Flutter release build failed.' }
    } finally { Pop-Location }
    $pythonCommand = if ($env:ARCSHELF_BUILD_PYTHON) {$env:ARCSHELF_BUILD_PYTHON} else {'python'}
    & $pythonCommand (Join-Path $PSScriptRoot 'check_community_boundaries.py')
    if ($LASTEXITCODE -ne 0) { throw 'Community source boundary verification failed.' }
    & $pythonCommand (Join-Path $PSScriptRoot 'check_public_repository.py') --history
    if ($LASTEXITCODE -ne 0) { throw 'Public source audit failed.' }
    $intermediate = Join-Path $root 'build\app\outputs\flutter-apk\app-release.apk'
    $checks = @()
    foreach ($range in @(@(24,27), @(28,32), @(33,36))) {
        $proof = (& $apksigner verify --verbose --print-certs --min-sdk-version $range[0] --max-sdk-version $range[1] $intermediate 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) { throw "APK signature verification failed for API $($range[0])-$($range[1])." }
        $digests = @($proof -split "`r?`n" | Where-Object { $_ -match 'certificate SHA-256 digest:' } | ForEach-Object { ($_ -split ':',2)[1].Trim().ToLowerInvariant() })
        if ($digests.Count -ne 1 -or $digests[0] -ne $pin) { throw 'Unexpected APK signer.' }
        $checks += @{min_sdk=$range[0];max_sdk=$range[1];certificate_sha256=$pin}
    }
    $badging = (& $aapt dump badging $intermediate 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0 -or $badging -notmatch "package: name='com.arcshelf.community' versionCode='$code' versionName='$([Regex]::Escape($name))'") { throw 'APK identity/version mismatch.' }
    $pythonCommand = if ($env:ARCSHELF_BUILD_PYTHON) {$env:ARCSHELF_BUILD_PYTHON} else {'python'}
    $inspection = & $pythonCommand (Join-Path $PSScriptRoot 'inspect_android_apk.py') $intermediate --abi $Architecture --public-key $key --certificate $pin
    if ($LASTEXITCODE -ne 0) { throw 'Final APK inspection failed.' }
    $details = $inspection | ConvertFrom-Json
    if ($details.apk_size -ge 100MB) { throw 'Community APK exceeds the 100 MiB release budget.' }
    Copy-Item -LiteralPath $intermediate -Destination $output
    $record = [ordered]@{package_name='com.arcshelf.community';version_name=$name;version_code=[int]$code;architecture=$Architecture;
        apk_size=$details.apk_size;apk_sha256=$details.apk_sha256;signer_sha256=$pin;api_signatures=$checks;inspection=$details}
    [IO.File]::WriteAllText("$output.release.json", ($record | ConvertTo-Json -Depth 8) + "`n", [Text.UTF8Encoding]::new($false))
    Write-Output "APK=$output"
    Write-Output "SIZE=$($details.apk_size)"
    Write-Output "SHA256=$($details.apk_sha256)"
} finally {
    Remove-Item Env:ARCSHELF_ANDROID_KEYSTORE_PATH, Env:ARCSHELF_ANDROID_KEY_ALIAS, Env:ARCSHELF_ANDROID_STORE_PASSWORD, Env:ARCSHELF_ANDROID_KEY_PASSWORD -ErrorAction SilentlyContinue
    $password = $null
}
