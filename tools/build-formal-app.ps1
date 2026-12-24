param(
  [Parameter(Mandatory=$true)][string]$OutputDirectory,
  [string]$DevEcoPath = 'C:\Program Files\Huawei\DevEco Studio',
  [string]$SigningDirectory,
  [switch]$PcBeta
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if ([string]::IsNullOrWhiteSpace($SigningDirectory)) {
  $SigningDirectory = Join-Path $root 'signing'
}
$java = Join-Path $DevEcoPath 'jbr\bin\java.exe'
$signer = Join-Path $DevEcoPath 'sdk\default\openharmony\toolchains\lib\hap-sign-tool.jar'
if (-not $env:STARRUSTDESK_SIGN_PASSWORD) { throw 'Set STARRUSTDESK_SIGN_PASSWORD for this process before signing.' }
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$metadata = Get-Content (Join-Path $root 'AppScope\app.json5') -Raw | ConvertFrom-Json
$displayResources = Get-Content -LiteralPath (Join-Path $root 'AppScope\resources\base\element\string.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$displayName = ($displayResources.string | Where-Object { $_.name -eq 'app_name' }).value
if (-not $displayName -or $displayName.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) { throw 'Invalid public app name.' }
$prefix = "$displayName-v$($metadata.app.versionName)-$($metadata.app.versionCode)"
$output = [IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Force $output | Out-Null
$unsignedHap = Join-Path $output "$prefix-unsigned.hap"
$signedHap = Join-Path $output 'entry-default.hap'
$presigned = Join-Path $output "$prefix-presigned.app"
$final = Join-Path $output "$prefix-AppGallery-final.app"
if ($PcBeta) {
  $source = Join-Path $root 'build/pc-beta'
  & node (Join-Path $root 'tools/verify-pc-beta-pack.cjs')
  if ($LASTEXITCODE) { throw 'Build and verify the device pack before signing.' }
  $names = @('entry-mobile','entry-pc')
  $appSource = Join-Path $source 'StarRustDesk-pc-beta-unsigned.app'
  $unsignedHap = Join-Path $source 'entry-pc.hap'
} else {
  $names = @('entry-default')
  $appSource = Join-Path $root 'build\outputs\default\StarRustDesk-default-unsigned.app'
  Copy-Item -LiteralPath (Join-Path $root 'entry\build\default\outputs\default\entry-default-unsigned.hap') -Destination $unsignedHap
  $info = & tar -xOf $unsignedHap pack.info | ConvertFrom-Json
  if ($LASTEXITCODE -or $info.packages[0].name -ne 'entry-default') { throw 'Unexpected single-HAP input; use -PcBeta for the device pack.' }
}
function Sign-Package([string]$InputPath, [string]$OutputPath) {
  & $java -jar $signer sign-app -mode localSign -keyAlias StarRustDesk2026 `
    -keyPwd $env:STARRUSTDESK_SIGN_PASSWORD -keystorePwd $env:STARRUSTDESK_SIGN_PASSWORD `
    -appCertFile (Join-Path $SigningDirectory 'StarRustDesk.cer') `
    -profileFile (Join-Path $SigningDirectory 'StarRustDeskRelease.p7b') `
    -keystoreFile (Join-Path $SigningDirectory 'StarRustDesk.p12') `
    -inFile $InputPath -outFile $OutputPath -signAlg SHA256withECDSA -compatibleVersion 12 -inForm zip
  if ($LASTEXITCODE -ne 0) { throw "Signing failed: $OutputPath" }
}
function Verify-Package([string]$InputPath, [string]$Name) {
  # Windows PowerShell 5.1 can treat a verifier advisory on stderr as a
  # terminating error even when the signature verifies successfully.
  $ErrorActionPreference = 'Continue'
  $cert = Join-Path $output "$Name-cert.cer"
  $profilePath = Join-Path $output "$Name-profile.p7b"
  & $java -jar $signer verify-app -inFile $InputPath `
    -outCertChain $cert -outProfile $profilePath -inForm zip
  if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $cert -PathType Leaf) -or !(Test-Path -LiteralPath $profilePath -PathType Leaf)) {
    throw "Signature verification failed: $InputPath"
  }
}
foreach ($name in $names) {
  $inputHap = if ($PcBeta) { Join-Path $source "$name.hap" } else { $unsignedHap }
  $signedHap = Join-Path $output "$name.hap"
  if ([IO.Path]::GetFullPath($inputHap) -eq [IO.Path]::GetFullPath($signedHap)) {
    throw 'Signing output must be separate from build artifacts.'
  }
  Sign-Package $inputHap $signedHap
}
Copy-Item -LiteralPath $appSource -Destination $presigned
# Preserve the verified HAP bytes: the generic app packer may remove HAP signatures.
$archive = [IO.Compression.ZipFile]::Open($presigned, [IO.Compression.ZipArchiveMode]::Update)
try {
  $haps = @($archive.Entries | Where-Object { $_.FullName.EndsWith('.hap') })
  if ($haps.Count -ne $names.Count) { throw 'Unexpected APP module layout.' }
  foreach ($name in $names) {
    $member = $archive.GetEntry("$name.hap")
    if (!$member) { throw "Missing $name in source APP." }
    $member.Delete()
    [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, (Join-Path $output "$name.hap"), "$name.hap") | Out-Null
  }
} finally { $archive.Dispose() }
Sign-Package $presigned $final
Verify-Package $final 'outer'
$archive = [IO.Compression.ZipFile]::OpenRead($final)
try {
  foreach ($name in $names) {
    $tag = if ($PcBeta) { "inner-$name" } else { 'inner' }
    $inner = Join-Path $output "verified-$tag.hap"
    [IO.Compression.ZipFileExtensions]::ExtractToFile($archive.GetEntry("$name.hap"), $inner, $true)
    if ((Get-FileHash $inner).Hash -ne (Get-FileHash (Join-Path $output "$name.hap")).Hash) {
      throw 'Inner HAP bytes changed while packaging.'
    }
    Verify-Package $inner $tag
    if ($PcBeta -and ((Get-FileHash (Join-Path $output "$tag-profile.p7b")).Hash -ne
        (Get-FileHash (Join-Path $output 'outer-profile.p7b')).Hash)) {
      throw 'Mismatch between APP and HAP profiles.'
    }
  }
} finally { $archive.Dispose() }
& $java -jar $signer verify-profile -inFile (Join-Path $output "$tag-profile.p7b") -outFile (Join-Path $output 'verified-profile.json')
if ($LASTEXITCODE -ne 0) { throw 'Profile verification failed.' }
$profile = Get-Content (Join-Path $output 'verified-profile.json') -Raw | ConvertFrom-Json
if (-not $profile.verifiedPassed -or $profile.content.type -ne 'release') {
  throw 'Expected verified release provisioning profile.'
}
if ($PcBeta) {
  $acl = $profile.acls.'allowed-acls'
  foreach ($permission in @('ohos.permission.CONTROL_DEVICE','ohos.permission.CUSTOM_SCREEN_RECORDING','ohos.permission.READ_PASTEBOARD')) {
    if ($acl -notcontains $permission) { throw "Release profile missing $permission." }
  }
}
Write-Output "FORMAL_APP=$final"
Write-Output "UNSIGNED_HAP=$unsignedHap"
Get-FileHash $final,$unsignedHap | Format-List Path,Hash
