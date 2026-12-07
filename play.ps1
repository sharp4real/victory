# Starts the game with the recommended settings and writes a log for every run.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\play.ps1 -Game "D:\Games\GTA VI\game_scarlett_master.exe"
#
# The game path is remembered in play.local.txt (not committed), so later runs need no argument.
# Each run writes logs\<date_time>\err.txt (the runtime's log) and out.txt. Share err.txt when reporting a crash.
param(
    [string]$Game = '',
    [switch]$Release,            # use target\release instead of target\diag
    [switch]$SeriesX,            # run as the larger console (about half the frame rate of the default Series S mode)
    [switch]$LowMem,             # an 8 GB card and a 16 GB PC (RTX 4060, 16 GB DDR4): less room for copies, more for textures
    [switch]$NoWarm,             # skip the shader warm-up even if this build has not done it
    [switch]$Warm                # redo the shader warm-up even if this build already did it
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$remember = Join-Path $root 'play.local.txt'
if (-not $Game -and (Test-Path $remember)) { $Game = (Get-Content $remember -Raw).Trim() }
if (-not $Game) { throw 'Pass -Game "<path to game_scarlett_master.exe>" once.' }
if (-not (Test-Path $Game)) { throw "Game executable not found: $Game" }
Set-Content -Path $remember -Value $Game -Encoding utf8

$build = if ($Release) { 'release' } else { 'diag' }
$exe = Join-Path $root "target\$build\victory.exe"
if (-not (Test-Path $exe)) {
    throw "Not built yet: $exe. Build first: cargo build --locked --profile diag -p victory --features diagnostics"
}

# Recommended preset (shadowdog00's, tested on an RTX 5060 Ti and an RX 6700 XT 12 GB).
# Cache and saves default to %LOCALAPPDATA%\victory.
$env:VICTORY_DISPLAY_MODE        = '1280x720'   # indoor walls draw with this
$env:VICTORY_SHADER_LOOP_LIMIT   = '256'        # without it the GPU hangs in the open world
$env:VICTORY_RELAY               = '2'
$env:VICTORY_INDIRECT_WINDOW     = '1'          # if the game loses the GPU, remove this first
$env:VICTORY_LATE_WAIT           = '3'
$env:VICTORY_WIDE_BACK           = '1'
$env:VICTORY_CARD_BUFFERS_MIN_MB = '1'
$env:VICTORY_CARD_BUFFERS_MB     = '1024'
$env:VICTORY_JOIN_COPIES         = '1'
$env:VICTORY_CARD_REHASH_RUNS    = '1'
# The diagnostics build logs how the process's 18 GB of memory are laid out by
# walking its address space: 0.6 s on a thread of its own, and every query of a
# region of gigabytes holds up the other threads' memory calls (89 ms for the
# 6.2 GB page pool). The line is a diagnostic only; leaving the walk out costs
# nothing but that line.
$env:VICTORY_MEMORY_MAP          = '0'
# An 8 GB card and a 16 GB PC: the card-side copies of the title's big buffers
# take half the room they take on the 12 GB cards this preset was measured on
# (the rest is for textures, which are what an 8 GB card runs out of first).
#
# VICTORY_ASK_ONCE=1 is deliberately not set here: it asks the kernel once about
# the memory a submission refreshes instead of once per group of refreshes
# (some 2,600 askings a frame, 25-50 ms, and 219 ms in the lines where the pass
# over the heap's views ran long), but memory another title thread writes while
# a submission is being prepared is then seen by the next submission and not by
# this one's later groups (see `crate::watch::once`): a texture another thread
# writes at that moment can be drawn once as it was. Set it yourself to try it;
# take it back out if you ever see a texture that lags or shows stale pixels.
if ($LowMem) {
    $env:VICTORY_CARD_BUFFERS_MB  = '512'
    # Snapshot buffers kept for reuse between submissions: they are the PC's
    # memory (up to 512 MB by default). The 128 MB limit applies to idle
    # buffers; active snapshots still use the memory their ranges require.
    # Below 1 GB of free physical memory the idle pool is released.
    $env:VICTORY_SNAPSHOT_POOL_MB = '128'
}
$console = if ($SeriesX) { 'series-x' } else { 'series-s' }

# Shader warm-up: without it every shader is translated and compiled while the game runs, behind a
# black screen (the loading screen included). Run once per build of victory.exe: on the first run
# and after every update or rebuild (a new exe can translate differently). Same settings as the
# game, so it fills the entries the game looks up. -NoWarm skips it; -Warm forces it.
$exeInfo = Get-Item $exe
$stamp = "$($exeInfo.Length)|$($exeInfo.LastWriteTimeUtc.Ticks)|$env:VICTORY_SHADER_LOOP_LIMIT"
$stampFile = Join-Path $root 'play.local.warm'
$warmed = (Test-Path $stampFile) -and ((Get-Content $stampFile -Raw).Trim() -eq $stamp)
if ($Warm -or (-not $NoWarm -and -not $warmed)) {
    $gameDir = Split-Path -Parent $Game
    Write-Host "Translating the game's shaders for this build (once per build; 5-15 min the first time)..."
    & $exe warm "$gameDir"
    if ($LASTEXITCODE -eq 0) {
        Set-Content -Path $stampFile -Value $stamp -Encoding utf8
    } else {
        Write-Warning "Shader warm-up failed (exit code $LASTEXITCODE); the game will translate shaders while it runs."
    }
}

$log = Join-Path $root ('logs\' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
New-Item -ItemType Directory -Force $log | Out-Null
"victory $build | console $console | $([Environment]::OSVersion.VersionString) | game $Game" | Set-Content (Join-Path $log 'run.txt') -Encoding utf8
Write-Host "Log: $log\err.txt"
$p = Start-Process -FilePath $exe -WorkingDirectory $root -PassThru `
    -ArgumentList 'run', "`"$Game`"", '--console', $console, '--execute' `
    -RedirectStandardError (Join-Path $log 'err.txt') -RedirectStandardOutput (Join-Path $log 'out.txt')
$p.WaitForExit()
"exit code $($p.ExitCode)" | Add-Content (Join-Path $log 'run.txt')
Write-Host "Game exited with code $($p.ExitCode). Log: $log\err.txt"
