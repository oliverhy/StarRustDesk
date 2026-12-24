# Build the attended PC demo only. Signing, installation and pairing are separate.
param([switch]$Offline, [ValidateSet('off', 'session', 'acl')][string]$Desktop = 'off')
$ErrorActionPreference = 'Stop'
$old = $env:SESAME_PC_HOST_DEMO
$oldDesktop = $env:SESAME_PC_HOST_DESKTOP
Push-Location (Split-Path $PSScriptRoot -Parent)
try {
    if ($env:SESAME_STREAM_TEST_BUILD -eq '1' -or $env:SESAME_PC_CLIPBOARD_ACL -eq '1') {
        throw 'Do not combine PC host, clipboard ACL or streaming variants.'
    }
    $env:SESAME_PC_HOST_DEMO = '1'
    $env:SESAME_PC_HOST_DESKTOP = $Desktop
    if (!$Offline) {
        & ohpm install --all
        if ($LASTEXITCODE) { throw 'Failed to resolve OHPM dependencies.' }
    }
    $rust = 'experiments/harmony-pc-lan-host'
    $cargo = Join-Path $HOME '.cargo/bin/cargo.exe'
    if (!(Test-Path -LiteralPath $cargo)) { $cargo = (Get-Command cargo -CommandType Application).Source }
    if ($Desktop -eq 'acl') {
        & $cargo build --locked --offline --release --manifest-path entry/src/main/rust/Cargo.toml --config entry/src/main/rust/.cargo/config.toml --target aarch64-unknown-linux-ohos --target-dir entry/src/main/rust/target/pc-home --features pc-home
        if ($LASTEXITCODE) { throw 'PC controller compilation failed.' }
    }
    $argsRust = @('--locked', '--manifest-path', "$rust/Cargo.toml")
    if ($Offline) { $argsRust += '--offline' }
    & (Join-Path $PSScriptRoot 'test-pc-host-native.ps1') -Offline:$Offline
    & $cargo build @argsRust --config entry/src/main/rust/.cargo/config.toml --target aarch64-unknown-linux-ohos --target-dir "$rust/target/ohos"
    if ($LASTEXITCODE) { throw 'ARM64 host compilation failed.' }
    & hvigorw --mode module -p product=default -p module=entry@default -p buildMode=debug assembleHap --no-daemon --no-parallel
    if ($LASTEXITCODE) { throw 'PC HAP build failed.' }
    $kind = if ($Desktop -eq 'off') { 'demo' } else { $Desktop }
    & node tools/test-pc-host-demo.cjs "--package=$kind"
    if ($LASTEXITCODE) { throw 'PC HAP verification failed.' }
} finally {
    $env:SESAME_PC_HOST_DEMO = $old
    $env:SESAME_PC_HOST_DESKTOP = $oldDesktop
    Pop-Location
}
