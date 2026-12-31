# Run the native x64 overlay tests without building or starting the Flutter app.
# Usage: pwsh -File scripts/test-windows-overlays.ps1
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if ($LASTEXITCODE -ne 0 -or !$vs) { throw 'Visual Studio x64 C++ tools are required.' }
& "$vs\Common7\Tools\Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation
if ($LASTEXITCODE -ne 0 -or $env:VSCMD_ARG_TGT_ARCH -notin 'x64', 'amd64') {
    throw 'Could not initialize the x64 Visual Studio developer shell.'
}

$src = Join-Path $PSScriptRoot '..\windows'
$out = Join-Path $PSScriptRoot '..\build\windows\overlay-tests\x64'
New-Item -ItemType Directory -Force -Path $out | Out-Null

function Invoke-OverlayTest([string]$Name, [string[]]$ExtraSources = @()) {
    # Both tests use assert, including for operations that exercise the window.
    & cl.exe /nologo /EHsc /std:c++17 /utf-8 /DUNICODE /D_UNICODE /DNOMINMAX /UNDEBUG `
        "/I$src\runner" "$src\test\$Name.cc" @ExtraSources "/Fe$Name.exe" `
        user32.lib gdi32.lib advapi32.lib ole32.lib gdiplus.lib d2d1.lib dwrite.lib
    if ($LASTEXITCODE -ne 0) { throw "Compiling $Name failed with exit code $LASTEXITCODE" }
    & ".\$Name.exe"
    if ($LASTEXITCODE -ne 0) { throw "$Name failed with exit code $LASTEXITCODE" }
}

Push-Location -LiteralPath $out
try {
    Invoke-OverlayTest 'desktop_lyrics_alignment_test' "$src\runner\desktop_lyrics_window.cpp"
    # The banner test includes its implementation to substitute in-memory settings.
    Invoke-OverlayTest 'track_banner_window_test'
} finally {
    Pop-Location
}
