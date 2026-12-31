# Build the native Sonara Liquid Glass Windows installer (stub + packer) and
# optionally pack a Release bundle into a single-file setup executable.
# Usage:
#   powershell -File scripts/build-installer.ps1 -Arch x64
#   powershell -File scripts/build-installer.ps1 -Arch x64 -SourceDir <dir> -Version 1.7.6 -OutputExe <exe>
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('x64', 'arm64')]
    [string]$Arch,
    [string]$SourceDir = '',
    [string]$Version = '',
    [string]$OutputExe = '',
    [string]$WebView2CacheDir = '',
    [switch]$WriteSha256
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Invoke-Checked([string]$Command, [string[]]$Arguments) {
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Command failed with exit code $LASTEXITCODE"
    }
}

function Find-CMake {
    $cmd = Get-Command cmake -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    $candidates = @(
        'C:\VSBuildTools2022\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe',
        "${env:ProgramFiles}\CMake\bin\cmake.exe",
        "${env:ProgramFiles(x86)}\CMake\bin\cmake.exe"
    )
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path $vswhere) {
        $vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null
        if ($vsPath) {
            $candidates = @((Join-Path $vsPath 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe')) + $candidates
        }
    }
    foreach ($path in $candidates) {
        if ($path -and (Test-Path $path)) { return $path }
    }
    throw 'cmake.exe was not found. Install Visual Studio C++ CMake tools or add CMake to PATH.'
}

$desktopRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$installerSrc = Join-Path $desktopRoot 'windows\installer'
$buildDir = Join-Path $desktopRoot "build\windows\installer\$Arch"
$cmake = Find-CMake
$vsArch = if ($Arch -eq 'arm64') { 'ARM64' } else { 'x64' }

$configArgs = @(
    '-S', $installerSrc,
    '-B', $buildDir,
    '-G', 'Visual Studio 17 2022',
    '-A', $vsArch
)
if ($WebView2CacheDir) {
    $configArgs += "-DYPM_WEBVIEW2_ROOT=$WebView2CacheDir"
}

Write-Host "Configuring native Sonara installer ($Arch) using $cmake"
Invoke-Checked $cmake $configArgs
Invoke-Checked $cmake @('--build', $buildDir, '--config', 'Release', '--parallel')

$stubExe = Join-Path $buildDir 'Release\SonaraSetupStub.exe'
$packerExe = Join-Path $buildDir 'Release\sonara_installer_packer.exe'
if (-not (Test-Path $stubExe) -or -not (Test-Path $packerExe)) {
    throw "Installer build outputs missing under $buildDir\Release"
}

Write-Host "Built installer stub:   $stubExe"
Write-Host "Built installer packer: $packerExe"

if ($SourceDir -or $OutputExe -or $Version) {
    if (-not $SourceDir -or -not $OutputExe -or -not $Version) {
        throw 'When packing, -SourceDir, -Version, and -OutputExe must all be provided.'
    }
    $absSource = (Resolve-Path $SourceDir).Path
    $outParent = Split-Path -Parent $OutputExe
    if ($outParent) {
        New-Item -ItemType Directory -Force $outParent | Out-Null
    }
    Invoke-Checked $packerExe @(
        '--stub', $stubExe,
        '--source', $absSource,
        '--output', $OutputExe,
        '--version', $Version,
        '--arch', $Arch
    )
    if ($WriteSha256) {
        $hash = (Get-FileHash $OutputExe -Algorithm SHA256).Hash.ToLowerInvariant()
        $fileName = Split-Path -Leaf $OutputExe
        "$hash  $fileName" | Set-Content "$OutputExe.sha256" -Encoding ascii
    }
    Write-Host "Created native $Arch installer: $OutputExe"
}
