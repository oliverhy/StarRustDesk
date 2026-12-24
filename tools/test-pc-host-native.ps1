# kcp-sys generates target-specific bindings for the Windows loopback tests.
param([switch]$Offline, [ValidateRange(0,3600)][int]$SoakSeconds=0, [string]$DevEcoPath='C:\Program Files\Huawei\DevEco Studio')
$ErrorActionPreference = 'Stop'
$oldSoak = $env:SESAME_PC_SOAK_SECONDS
$oldClang = $env:LIBCLANG_PATH
$oldArgs = $env:BINDGEN_EXTRA_CLANG_ARGS_x86_64_pc_windows_msvc
try {
    if (!$oldClang) {
        $env:LIBCLANG_PATH = Join-Path $DevEcoPath 'sdk\default\openharmony\native\llvm\bin'
    }
    if (!$oldArgs) {
        $headers = Get-ChildItem (Join-Path $env:LIBCLANG_PATH '..\lib\clang') -Directory | Sort-Object Name -Descending | Select-Object -First 1
        if (!$env:INCLUDE) {
            $installer = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
            $vs = & $installer -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
            & (Join-Path $vs 'Common7\Tools\Launch-VsDevShell.ps1') -Arch amd64 -HostArch amd64 -SkipAutomaticLocation | Out-Null
        }
        $paths = @((Join-Path $headers.FullName 'include')) + $env:INCLUDE.Split(';')
        $includes = ($paths | Where-Object {$_} | ForEach-Object { '-I"' + $_.Replace('\','/') + '"' }) -join ' '
        $env:BINDGEN_EXTRA_CLANG_ARGS_x86_64_pc_windows_msvc = "--target=x86_64-pc-windows-msvc -fms-extensions -fms-compatibility $includes"
    }
    $cargo = Join-Path $HOME '.cargo/bin/cargo.exe'
    if (!(Test-Path $cargo)) { $cargo = (Get-Command cargo -CommandType Application).Source }
    $arguments = @('--locked','--manifest-path',(Join-Path $PSScriptRoot '../experiments/harmony-pc-lan-host/Cargo.toml'))
    if ($Offline) { $arguments += '--offline' }
    if ($SoakSeconds) {
        $env:SESAME_PC_SOAK_SECONDS = $SoakSeconds.ToString()
        $arguments += @('encrypted_socket_', '--', '--nocapture', '--test-threads=3')
    }
    & $cargo test @arguments
    if ($LASTEXITCODE) { throw 'PC host tests failed.' }
} finally {
    $env:SESAME_PC_SOAK_SECONDS = $oldSoak
    $env:LIBCLANG_PATH = $oldClang
    $env:BINDGEN_EXTRA_CLANG_ARGS_x86_64_pc_windows_msvc = $oldArgs
}
