[CmdletBinding()]
param(
    [ValidateSet("Public", "Game")]
    [string]$Mode = "Public",
    [string]$Repository = (Join-Path $PSScriptRoot "..\.."),
    [string]$OutputDirectory,
    [string]$NoitaDirectory,
    [string]$Distro = "Ubuntu-24.04",
    [switch]$Release
)

$ErrorActionPreference = "Stop"
$repo = [System.IO.Path]::GetFullPath($Repository)
if (-not (Test-Path (Join-Path $repo ".git"))) {
    throw "Repository not found at '$repo'. Pass the checkout path with -Repository."
}
if ($Mode -eq "Game" -and -not $NoitaDirectory) {
    throw "Game mode requires -NoitaDirectory pointing to the supported GOG 20250125-1640 installation."
}
if ($Mode -eq "Game" -and $Release) {
    throw "-Release applies to public APKs only. Development APKs are built with the existing debug Gradle task."
}

$null = Get-Command wsl.exe -ErrorAction Stop
& wsl.exe --status *> $null
if ($LASTEXITCODE -ne 0) {
    throw "WSL is unavailable. Install/enable WSL2 and Ubuntu 24.04 before building."
}

function ConvertTo-WslPath([string]$Path) {
    $converted = & wsl.exe -d $Distro -- wslpath -a $Path
    if ($LASTEXITCODE -ne 0 -or -not $converted) {
        throw "Could not convert '$Path' to a WSL path. Check that '$Distro' is installed."
    }
    return ($converted | Select-Object -Last 1).Trim()
}

if (-not $OutputDirectory) {
    $OutputDirectory = Join-Path $repo "build\windows"
}
$OutputDirectory = [System.IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null

$repoWsl = ConvertTo-WslPath $repo
$outputWsl = ConvertTo-WslPath $OutputDirectory
$wslArgs = @(
    "-d", $Distro, "--cd", $repoWsl, "--",
    "bash", "tools/windows/build.sh",
    "--mode", $Mode.ToLowerInvariant(),
    "--output", $outputWsl
)
if ($NoitaDirectory) {
    $gameWsl = ConvertTo-WslPath ([System.IO.Path]::GetFullPath($NoitaDirectory))
    $wslArgs += @("--noita-dir", $gameWsl)
}
if ($Release) {
    $wslArgs += "--release"
}

Write-Host "Building $Mode APK in WSL distribution '$Distro'."
& wsl.exe @wslArgs
if ($LASTEXITCODE -ne 0) {
    throw "Build failed (exit $LASTEXITCODE). See the build log in '$OutputDirectory'."
}
Write-Host "Build finished. Artifact and detailed log: $OutputDirectory"
