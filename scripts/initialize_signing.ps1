param([string]$SigningDirectory = (Join-Path $env:USERPROFILE '.arcshelf\signing'))
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Path $SigningDirectory -Force | Out-Null
$keystore = Join-Path $SigningDirectory 'arcshelf-community-release-2026.jks'
$credential = Join-Path $SigningDirectory 'arcshelf-community-release-credentials.clixml'
if ((Test-Path -LiteralPath $keystore) -or (Test-Path -LiteralPath $credential)) {
    throw 'Community signing files already exist; never replace an existing release identity.'
}
$keytool = Join-Path $env:JAVA_HOME 'bin\keytool.exe'
if (-not (Test-Path -LiteralPath $keytool)) { throw 'Set JAVA_HOME to JDK 21 first.' }
$bytes = New-Object byte[] 48
[Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
$password = [Convert]::ToBase64String($bytes)
try {
    $env:ARCSHELF_COMMUNITY_INIT_PASSWORD = $password
    & $keytool -genkeypair -keystore $keystore -alias arcshelf-community-release `
        -keyalg RSA -keysize 3072 -validity 12000 `
        -dname 'CN=ArcShelf Community, OU=Open Source, O=ArcShelf' `
        -storepass:env ARCSHELF_COMMUNITY_INIT_PASSWORD -keypass:env ARCSHELF_COMMUNITY_INIT_PASSWORD
    if ($LASTEXITCODE -ne 0) { throw 'Community keystore generation failed.' }
    $secure = ConvertTo-SecureString $password -AsPlainText -Force
    [PSCredential]::new('arcshelf-community-release', $secure) | Export-Clixml -LiteralPath $credential
    Write-Output 'Community signing identity created outside the repository. Back it up securely before moving this workstation.'
} finally {
    Remove-Item Env:ARCSHELF_COMMUNITY_INIT_PASSWORD -ErrorAction SilentlyContinue
    $password = $null
    [Array]::Clear($bytes, 0, $bytes.Length)
}
