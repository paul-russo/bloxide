# Idempotent setup for building bloxide on Windows without Visual Studio.
#
# This is the Windows counterpart of install.sh. It installs Rust's GNU
# toolchain and MinGW-w64 for the current user, then produces a debug build.
# It needs no administrator rights and is safe to run repeatedly.
#
# Machines that have the Visual C++ Build Tools do not need this script. Rust's
# default MSVC toolchain builds bloxide there with a plain `cargo build`.
$ErrorActionPreference = 'Stop'

$Toolchain = 'stable-x86_64-pc-windows-gnu'

# Rust's GNU toolchain bundles only part of MinGW-w64, and that part lacks the
# imm32 library that miniquad links. The msvcrt build is the one that matches
# the C runtime Rust's GNU target uses.
$MingwTag = '16.2.0posix-14.0.0-msvcrt-r2'
$MingwZip = 'winlibs-x86_64-posix-seh-gcc-16.2.0-mingw-w64msvcrt-14.0.0-r2.zip'
$MingwSha256 = '1b90ec73c96e6905a913746b56fb6b20122422787029810d3afc6a3b440f2322'
$MingwRoot = Join-Path $env:LOCALAPPDATA "Programs\winlibs-$MingwTag"
$MingwBin = Join-Path $MingwRoot 'mingw64\bin'

$CargoHome = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $env:USERPROFILE '.cargo' }
$CargoBin = Join-Path $CargoHome 'bin'

function Invoke-Native([string]$Program, [string[]]$Arguments) {
    # rustup and cargo report progress on stderr. Windows PowerShell can treat
    # that as an error, so only the exit code decides whether a step failed.
    $ErrorActionPreference = 'Continue'
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Program $Arguments failed with exit code $LASTEXITCODE"
    }
}

$Downloads = Join-Path ([IO.Path]::GetTempPath()) "bloxide-setup-$PID"
New-Item -ItemType Directory -Force $Downloads | Out-Null

try {
    $env:PATH = "$CargoBin;$env:PATH"
    if (-not (Get-Command rustup.exe -ErrorAction SilentlyContinue)) {
        $RustupInit = Join-Path $Downloads 'rustup-init.exe'
        Invoke-Native 'curl.exe' @('-sSfL', '--retry', '3', '-o', $RustupInit,
            'https://static.rust-lang.org/rustup/dist/x86_64-pc-windows-msvc/rustup-init.exe')
        Invoke-Native $RustupInit @('-y', '--default-toolchain', 'none', '--profile', 'minimal')
    }

    if (-not (Test-Path $MingwRoot)) {
        $Archive = Join-Path $Downloads $MingwZip
        Invoke-Native 'curl.exe' @('-sSfL', '--retry', '3', '-o', $Archive,
            "https://github.com/brechtsanders/winlibs_mingw/releases/download/$MingwTag/$MingwZip")
        if ((Get-FileHash $Archive -Algorithm SHA256).Hash -ne $MingwSha256) {
            throw "Checksum mismatch for $MingwZip"
        }

        # Use Windows' own tar by full path. The one that Git for Windows puts
        # on PATH cannot read zip files.
        $Staging = "$MingwRoot.partial"
        New-Item -ItemType Directory -Force $Staging | Out-Null
        Invoke-Native "$env:SystemRoot\System32\tar.exe" @('-xf', $Archive, '-C', $Staging)

        # Move the folder into place only once it is complete, so an
        # interrupted run is not mistaken for a finished install.
        Move-Item $Staging $MingwRoot
    }
}
finally {
    Remove-Item -Recurse -Force $Downloads
}

# rustc switches from its bundled MinGW subset to the full one when it finds
# that gcc on PATH, so new shells need it there too.
$env:PATH = "$MingwBin;$env:PATH"
$UserPath = [Environment]::GetEnvironmentVariable('Path', 'User')
if (($UserPath -split ';') -notcontains $MingwBin) {
    $NewPath = (@($UserPath, $MingwBin) | Where-Object { $_ }) -join ';'
    [Environment]::SetEnvironmentVariable('Path', $NewPath, 'User')
}

Invoke-Native 'rustup' @('toolchain', 'install', $Toolchain, '--profile', 'minimal',
    '--component', 'clippy', '--no-self-update')
Invoke-Native 'rustup' @('default', $Toolchain)

Set-Location (Split-Path $PSScriptRoot)
Invoke-Native 'cargo' @('build')
