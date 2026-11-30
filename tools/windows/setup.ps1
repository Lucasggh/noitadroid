[CmdletBinding()]
param(
    [string]$Distro = "Ubuntu-24.04",
    [string]$Repository = (Join-Path $PSScriptRoot "..\.."),
    [string]$SdkDirectory
)

$ErrorActionPreference = "Stop"
$repo = [System.IO.Path]::GetFullPath($Repository)
if (-not (Test-Path (Join-Path $repo ".git"))) {
    throw "Repository not found at '$repo'. Pass the checkout path with -Repository."
}

$null = Get-Command wsl.exe -ErrorAction Stop
& wsl.exe --status *> $null
if ($LASTEXITCODE -ne 0) {
    throw "WSL is unavailable. Install/enable WSL2, then install Ubuntu with: wsl --install -d Ubuntu-24.04"
}

function ConvertTo-WslPath([string]$Path) {
    $converted = & wsl.exe -d $Distro -- wslpath -a $Path
    if ($LASTEXITCODE -ne 0 -or -not $converted) {
        throw "Could not convert '$Path' to a WSL path. Check that '$Distro' is installed."
    }
    return ($converted | Select-Object -Last 1).Trim()
}

$repoWsl = ConvertTo-WslPath $repo
$wslArgs = @("-d", $Distro, "--cd", $repoWsl, "--", "bash", "tools/windows/setup.sh")
if ($SdkDirectory) {
    $wslArgs += @("--sdk-root", $SdkDirectory)
}

Write-Host "Preparing Android build dependencies in WSL distribution '$Distro'."
& wsl.exe @wslArgs
if ($LASTEXITCODE -ne 0) {
    throw "WSL setup failed (exit $LASTEXITCODE). Review the error above and rerun after fixing it."
}
Write-Host "WSL build environment is ready. Run tools/windows/build.ps1 to build an APK."
