# Build and verify the two device-specific Release HAPs. No signing, install or upload.
param([string]$DevEcoPath = 'C:\Program Files\Huawei\DevEco Studio')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$java = Join-Path $DevEcoPath 'jbr\bin\java.exe'
$packer = Join-Path $DevEcoPath 'sdk\default\openharmony\toolchains\lib\app_packing_tool.jar'
$hvigor = Join-Path $DevEcoPath 'tools\hvigor\bin\hvigorw.bat'
$old = $env:SESAME_RELEASE_DEVICE
Push-Location $root
try {
    $out = Join-Path $root 'build/pc-beta'
    New-Item -ItemType Directory -Path $out -Force | Out-Null
    $rust = 'experiments/harmony-pc-lan-host'
    $cargo = Join-Path $HOME '.cargo/bin/cargo.exe'
    if (!(Test-Path $cargo)) { $cargo = (Get-Command cargo -CommandType Application).Source }
    & $cargo build --locked --offline --release --manifest-path "$rust/Cargo.toml" --config entry/src/main/rust/.cargo/config.toml --target aarch64-unknown-linux-ohos --target-dir "$rust/target/ohos"
    if ($LASTEXITCODE) { throw 'Secure host compilation failed.' }
    & $cargo build --locked --offline --release --manifest-path entry/src/main/rust/Cargo.toml --config entry/src/main/rust/.cargo/config.toml --target aarch64-unknown-linux-ohos --target-dir entry/src/main/rust/target/pc-home --features pc-home
    if ($LASTEXITCODE) { throw 'PC controller compilation failed.' }
    foreach ($device in @('mobile', 'pc')) {
        $env:SESAME_RELEASE_DEVICE = $device
        & $hvigor --mode module -p product=default -p module=entry@default -p buildMode=release assembleHap --no-daemon --no-parallel --no-incremental
        if ($LASTEXITCODE) { throw "Failed to build $device." }
        $hap = Join-Path $out "entry-$device.hap"
        Copy-Item -LiteralPath 'entry/build/default/outputs/default/entry-default-unsigned.hap' -Destination $hap
        & node tools/test-pc-host-demo.cjs "--package=$device" $hap
        if ($LASTEXITCODE) { throw "Invalid $device package." }
    }
    $app = Join-Path $out 'StarRustDesk-pc-beta-unsigned.app'
    & $java -jar $packer --mode multiApp --hap-list "$out/entry-mobile.hap,$out/entry-pc.hap" --out-path $app --force true
    if ($LASTEXITCODE) { throw 'Release pack validation failed.' }
    # multiApp rewrites the embedded pack.info with the combined distribution map.
    # Only these post-assembly bytes can be fed to the official signing process.
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($app)
    try {
        foreach ($name in 'entry-mobile.hap','entry-pc.hap') {
            [IO.Compression.ZipFileExtensions]::ExtractToFile($archive.GetEntry($name), (Join-Path $out $name), $true)
        }
    } finally { $archive.Dispose() }
    & node tools/verify-pc-beta-pack.cjs
    if ($LASTEXITCODE) { throw 'Device package integrity check failed.' }
    Write-Output "UNSIGNED_APP=$app"
} finally {
    $env:SESAME_RELEASE_DEVICE = $old
    Pop-Location
}
