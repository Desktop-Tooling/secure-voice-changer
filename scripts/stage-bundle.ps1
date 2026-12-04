[CmdletBinding()]
param(
    [string]$DuplicatorRoot = "$PSScriptRoot\..\..\audio-device-duplicator",
    [string]$VelloBridgeDir = $(if ($env:VELLO_BRIDGE_DIR) { $env:VELLO_BRIDGE_DIR } else { "Z:\code\github.com\dlang-supplemental\vello-d\vello_bridge\target\release" })
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = (Resolve-Path "$PSScriptRoot\..").Path
$addRoot  = (Resolve-Path $DuplicatorRoot).Path

$suiteStage = Join-Path $repoRoot "dist\stage-suite"
$soloStage  = Join-Path $repoRoot "dist\stage-solo"

foreach ($d in @($suiteStage, $soloStage)) {
    if (Test-Path $d) { Remove-Item -Recurse -Force $d }
    New-Item -ItemType Directory -Force -Path $d | Out-Null
}
New-Item -ItemType Directory -Force -Path (Join-Path $suiteStage "driver") | Out-Null

$svcFiles = @(
    (Join-Path $repoRoot "bin\secure-voice-changer.exe"),
    (Join-Path $repoRoot "bin\secure-voice-changer-gui.exe"),
    (Join-Path $VelloBridgeDir "vello_bridge.dll"),
    (Join-Path $repoRoot "help.sdl")
)
foreach ($f in $svcFiles) {
    if (-not (Test-Path $f)) { throw "Missing Secure Voice Changer artifact: $f" }
    Copy-Item -Path $f -Destination $suiteStage -Force
    Copy-Item -Path $f -Destination $soloStage -Force
}

$addFiles = @(
    (Join-Path $addRoot "bin\audio-device-duplicator.exe"),
    (Join-Path $addRoot "bin\audio-device-duplicator-gui.exe"),
    (Join-Path $addRoot "bin\add_apo.dll")
)
foreach ($f in $addFiles) {
    if (-not (Test-Path $f)) { throw "Missing bundled Audio Device Duplicator artifact: $f" }
    Copy-Item -Path $f -Destination $suiteStage -Force
}

Copy-Item -Path (Join-Path $addRoot "help.sdl") -Destination (Join-Path $suiteStage "audio-device-duplicator.help.sdl") -Force
Copy-Item -Path (Join-Path $addRoot "driver\AddVirtualCable.inf") -Destination (Join-Path $suiteStage "driver") -Force
Copy-Item -Path (Join-Path $addRoot "driver\README.md") -Destination (Join-Path $suiteStage "driver") -Force

Write-Host "Staged Solo  -> $soloStage"
Write-Host "Staged Suite -> $suiteStage (includes bundled Audio Device Duplicator)"
