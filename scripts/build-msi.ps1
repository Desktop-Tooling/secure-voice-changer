[CmdletBinding()]
param(
    [string]$Version = (Get-Content -Raw "$PSScriptRoot\..\VERSION").Trim()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot   = (Resolve-Path "$PSScriptRoot\..").Path
$suiteStage = Join-Path $repoRoot "dist\stage-suite"
$soloStage  = Join-Path $repoRoot "dist\stage-solo"

if (-not (Test-Path $suiteStage) -or -not (Test-Path $soloStage)) {
    throw "Run scripts\stage-bundle.ps1 before scripts\build-msi.ps1."
}

$suiteMsi = Join-Path $repoRoot "dist\SecureVoiceChanger-Suite-$Version-x64.msi"
$soloMsi  = Join-Path $repoRoot "dist\SecureVoiceChanger-Solo-$Version-x64.msi"

& wix build (Join-Path $repoRoot "packaging\wix\SecureVoiceChanger-Suite.wxs") -arch x64 -d "StageDir=$suiteStage" -o $suiteMsi
if ($LASTEXITCODE -ne 0) { throw "wix build (Suite) failed with exit code $LASTEXITCODE" }

& wix build (Join-Path $repoRoot "packaging\wix\SecureVoiceChanger-Solo.wxs") -arch x64 -d "StageDir=$soloStage" -o $soloMsi
if ($LASTEXITCODE -ne 0) { throw "wix build (Solo) failed with exit code $LASTEXITCODE" }

Write-Host "Built Suite MSI : $suiteMsi"
Write-Host "Built Solo MSI  : $soloMsi"
