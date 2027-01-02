# Build on a native Windows host and package a verified portable application.
# Usage: pwsh -File scripts/build-windows.ps1 -Arch arm64
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('x64', 'arm64')]
    [string]$Arch,
    [switch]$WithSetup
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Invoke-Checked([string]$Command, [string[]]$Arguments) {
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Command failed with exit code $LASTEXITCODE"
    }
}

Push-Location (Join-Path $PSScriptRoot '..')
try {
    if (-not $IsWindows) {
        throw 'Windows builds require Windows, Visual Studio C++ tools and Flutter.'
    }
    # Flutter selects the Windows target from the Dart SDK architecture. Refuse
    # an emulated x64 SDK when the requested product must be native ARM64.
    $dartVersion = (& dart --version 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0 -or $dartVersion -notmatch "windows_$Arch") {
        throw "Expected a native windows_$Arch Dart SDK; got: $dartVersion"
    }
    Invoke-Checked flutter @('pub', 'get')
    Invoke-Checked python @('scripts/verify-media-kit-libmpv.py', $Arch,
        '--build-root', "build/windows/$Arch")
    Invoke-Checked flutter @('build', 'windows', '--release')

    $bundle = "build/windows/$Arch/runner/Release"
    $packages = "build/windows/packages/$Arch"
    New-Item -ItemType Directory -Force $packages | Out-Null
    $versionLine = Get-Content pubspec.yaml | Where-Object { $_ -match '^version:' }
    $version = ($versionLine -replace '^version:\s*', '').Trim().Split('+')[0]
    $name = "Sonara-$version-windows-$Arch-portable"
    Invoke-Checked python @('scripts/verify-windows-bundle.py', $Arch, $bundle,
        '--report', "$packages/$name.architectures.json")

    $archive = "$packages/$name.zip"
    Compress-Archive -Path "$bundle/*" -DestinationPath $archive -Force
    $hash = (Get-FileHash $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  $name.zip" | Set-Content "$archive.sha256" -Encoding ascii
    Write-Host "Created native $Arch portable application: $archive"

    # The x64 release also ships the native Liquid Glass single-file installer.
    # Keep it next to the portable archive so CI tests the exact published file names.
    if ($WithSetup) {
        $installer = "Sonara-$version-windows-$Arch-setup"
        $setup = (Join-Path (Resolve-Path $packages).Path "$installer.exe")
        # PowerShell scripts need named parameters, not a native argv array.
        $installerParams = @{
            Arch = $Arch
            SourceDir = (Resolve-Path $bundle).Path
            Version = $version
            OutputExe = $setup
            WriteSha256 = $true
        }
        & (Join-Path $PSScriptRoot 'build-installer.ps1') @installerParams
    }
} finally {
    Pop-Location
}
