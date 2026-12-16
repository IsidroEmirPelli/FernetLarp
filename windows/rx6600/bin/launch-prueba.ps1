# Starts the game with the program in this folder, in its window, and waits for it to end. Started by
# series-x.cmd (the game sees an Xbox Series X) and series-s.cmd (which passes -SeriesS); both hand on
# -Intro, which keeps the game's intro video.
#
# The game's folder is read from game-dir.txt (configure.cmd writes it), the frame-rate cap and the
# stream budget from options.ini, both in the package's folder, at each launch. The shader cache, the
# game's saves and settings, and the log stay there too: cache\, data\, logs\play.log (written anew at
# each launch).
param([switch]$Intro, [switch]$SeriesS, [switch]$CheckProfile, [switch]$MeasureGpu)
$ErrorActionPreference = 'Stop'
$bin = $PSScriptRoot
$here = Split-Path -Parent $bin
if (!$CheckProfile -and (Get-Process -Name larp -ErrorAction SilentlyContinue)) {
    throw 'Esta partida de LARP sigue abierta.'
}

$gameFile = Join-Path $here 'game-dir.txt'
if (-not (Test-Path $gameFile)) { throw 'no game-dir.txt: run configure.cmd first' }
$gameDir = (Get-Content $gameFile -TotalCount 1).Trim()
$title = Join-Path $gameDir 'game_scarlett_master.exe'
if (-not (Test-Path $title)) { throw "no game at ${title}: run configure.cmd again" }

# options.ini: `key = value` lines, `;` starts a comment. A key left out keeps the value below.
$ini = Join-Path $here 'options.ini'
$opt = @{ frame_rate = '30'; stream_budget = '2304'; resolution = '1920x1080'; fsr = 'performance'; generation = 'off'; threads = 'auto'; shadows = 'off'; headroom = 'off'; fsr_fg_version = 'default' }
if (Test-Path $ini) {
    foreach ($line in Get-Content $ini) {
        $t = ($line -replace '[;#].*$', '').Trim()
        if (-not $t) { continue }
        $k, $v = $t -split '=', 2 | ForEach-Object { $_.Trim().ToLowerInvariant() }
        # A key this version does not know (left from an older package, as wave_lanes) is skipped, not fatal.
        if ($null -eq $v -or -not $opt.ContainsKey($k)) { Write-Warning "${ini}: skipped, not an option of this version: $line"; continue }
        $opt[$k] = $v
    }
}
if ($opt['frame_rate'] -notin '30', '40', '60') {
    throw "${ini}: frame_rate is 30, 40 or 60, not $($opt['frame_rate'])"
}
if ($opt['stream_budget'] -notmatch '^(default|[1-9][0-9]{0,6})$') {
    throw "${ini}: stream_budget is default or a number of MB (as 2000), not $($opt['stream_budget'])"
}
if ($opt['fsr_fg_version'] -notmatch '^(default|[0-9]+(\.[0-9]+){0,2})$') {
    throw "${ini}: fsr_fg_version is default or a version (as 3.1), not $($opt['fsr_fg_version'])"
}

# Only these switches: none taken over from the shell this is started in.
Get-ChildItem env:LARP_* | ForEach-Object { Remove-Item "env:$($_.Name)" }
$env:LARP_CACHE_DIR = Join-Path $here 'cache'
$env:LARP_DATA_DIR = Join-Path $here 'data'
$env:LARP_FRAME_RATE = $opt['frame_rate']
$env:LARP_DLSS_PATH = Join-Path $bin 'dlss'
$env:LARP_FSR_PATH = Join-Path $bin 'fsr'
$env:LARP_DS_TRIGGERS = '1'
$env:LARP_PROMPTS = 'auto'
# LARP selects the pool from the CPU, available memory and adapter vendor.
# Forcing a worker count here also overrides its Radeon driver limit.
$env:LARP_DEFER_CACHED_COMPUTE = '1'
$env:LARP_PIPELINE_HOLD_PRIORITY = 'normal'
$env:LARP_LOG = 'warn,larp_gpu::pipeline::make=info,larp_gpu::pager=info,larp_gpu::barriers=info,ram_trim=info,empty_list=info'
if ($MeasureGpu) {
    # Timestamp queries only for the measurement run. Keep the normal queue depth.
    $env:LARP_CARD_TIMES = '1'
    $env:LARP_LOG += ',larp_gpu::host=info,larp_gpu::cardzones=info,larp_gpu::framewaits=info'
    # Report adjacency of heap copies already counted by CARD_TIMES, without extra GPU fences.
    $env:LARP_LOG += ',larp_gpu::heapfeed=info'
}
$valid = @{
    resolution = '^(1280x720|1600x900|1920x1080|2560x1440|3840x2160)$'
    fsr = '^(off|performance|balanced|quality|native)$'
    generation = '^(off|2x)$'
    threads = '^(auto|[1-8])$'
    shadows = '^(on|off)$'
    headroom = '^(on|off)$'
}
foreach ($k in $valid.Keys) {
    if ($opt[$k] -notmatch $valid[$k]) { throw "Valor incorrecto en options.ini para $k" }
}
if ($opt['headroom'] -eq 'on' -and $opt['stream_budget'] -ne '2304') {
    throw 'El modo adaptativo requiere stream_budget = 2304.'
}
$env:LARP_RESOLUTION = $opt['resolution']
if ($opt['fsr'] -eq 'off') { $env:LARP_UPSCALER = 'off' }
else {
    $env:LARP_UPSCALER = 'fsr'
    $env:LARP_UPSCALER_SCALE = $opt['fsr']
}
if ($opt['threads'] -ne 'auto') { $env:LARP_PRELOAD_THREADS = $opt['threads'] }
if ($opt['generation'] -eq '2x') { $env:LARP_FRAME_GENERATOR = 'fsr' }
$env:LARP_FRAME_GENERATION = $opt['generation']
$settings = Join-Path $env:LARP_DATA_DIR '7952987A\settings.ini'
if (!(Test-Path -LiteralPath $settings)) { throw 'Falta settings.ini. Volve a preparar el perfil.' }
$raw = [IO.File]::ReadAllText($settings)
$line = 'rt_dynamic_shadows = ' + $opt['shadows']
if ($raw -match '(?im)^[ \t]*rt_dynamic_shadows[ \t]*=') {
    $updated = $raw -replace '(?im)^[ \t]*rt_dynamic_shadows[ \t]*=[^\r\n]*', $line
} elseif ($raw -match '(?im)^\[untested\][ \t]*\r?$') {
    $updated = $raw -replace '(?im)^\[untested\][ \t]*\r?$', ("[untested]" + "`n" + $line)
} else { $updated = $raw + "`n[untested]`n" + $line + "`n" }
if (!$CheckProfile -and $raw -cne $updated) { [IO.File]::WriteAllText($settings,$updated) }
$env:LARP_D3D12_DRED = '0'
$env:LARP_EMPTY_LIST_RETURN = '1'
$env:LARP_KEEP_DRAWN_PIPELINES = '0'
$env:LARP_PACK_COPIES = '1'
$env:LARP_RAM_TRIM = '1'
$env:LARP_DSTORAGE_STAGING_MB = '24'
$env:MIMALLOC_EAGER_COMMIT = '0'
$env:MIMALLOC_PURGE_DELAY = '10'
$env:MIMALLOC_ARENA_PURGE_MULT = '2'
$env:MIMALLOC_ABANDONED_PAGE_PURGE = '1'
$env:LARP_PIPELINE_BLOBS_MEMORY_MB = '64'
if ($opt['headroom'] -eq 'on') { $env:LARP_STREAM_HEADROOM = '1' }
$env:LARP_TRAINER = '1'
if ($opt['fsr_fg_version'] -ne 'default') { $env:LARP_FSR_FG_VERSION = $opt['fsr_fg_version'] }
# Optional: uncomment to enable MFGUnlocker (DLSS FG on RTX 30-series) or HDR10 output:
# $env:LARP_MFG_UNLOCKER = '1'
# $env:LARP_HDR = '1'

if ($CheckProfile) {
    [pscustomobject]@{ resolution=$env:LARP_RESOLUTION; fps=$env:LARP_FRAME_RATE; fsr=$env:LARP_UPSCALER_SCALE
        generation=$env:LARP_FRAME_GENERATION; threads=$env:LARP_PRELOAD_THREADS; shadow=$line
        budget=$opt['stream_budget']; adaptive=$env:LARP_STREAM_HEADROOM
        cardTimes=$env:LARP_CARD_TIMES; logFilter=$env:LARP_LOG }
    return
}
$logs = Join-Path $here 'logs'
if ($MeasureGpu) { $logs = Join-Path $logs ('ms-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + $PID) }
New-Item -ItemType Directory -Force $env:LARP_CACHE_DIR, $env:LARP_DATA_DIR, $logs | Out-Null
$log = Join-Path $logs 'play.log'
& (Join-Path $bin 'guardar-interrupcion.ps1') -Logs $logs
Set-Location $here
$args_ = @('run', "`"$title`"", '--execute')
if ($SeriesS) { $args_ += @('--console', 'series-s') }
if ($opt['stream_budget'] -ne 'default') { $args_ += @('--stream-budget', $opt['stream_budget']) }
$args_ += '--'
if (-not $Intro) { $args_ += '-skipToIIS' }
# LarpCity build line
$buildFile = Join-Path $here 'BUILD.txt'
if (Test-Path -LiteralPath $buildFile) { Write-Host ((Get-Content -LiteralPath $buildFile -TotalCount 1) + ' - official builds: github.com/larpcity/larp/releases') }
Write-Host "game: $title, as an Xbox Series $(if ($SeriesS) { 'S' } else { 'X' })"
Write-Host "options.ini: $($opt['frame_rate']) frames a second, stream budget $($opt['stream_budget']), FSR frame generation version $($opt['fsr_fg_version'])"
Write-Host "log:  $log"
$p = Start-Process -FilePath (Join-Path $bin 'larp.exe') -ArgumentList $args_ -NoNewWindow -PassThru `
    -RedirectStandardOutput $log -RedirectStandardError "$log.err"
$null = $p.Handle
$runStart = $p.StartTime
. (Join-Path $bin 'ram-guard.ps1')
$lastAvailable = -1L
while ($true) {
    $guardResult = Wait-LarpWithRamGuard -Game $p -GuardLog (Join-Path $logs 'ram-guard.log') -LastAvailable ([ref]$lastAvailable)
    if ($guardResult) { break }
    $child = Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id) AND Name='larp.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.ExecutablePath -eq (Join-Path $bin 'larp.exe') -and $_.CommandLine -match '--execute' } |
        Select-Object -First 1
    if (!$child) { break }
    $next = Get-Process -Id $child.ProcessId -ErrorAction SilentlyContinue
    if (!$next -or $next.Path -ne (Join-Path $bin 'larp.exe')) { break }
    $p = $next
    $null = $p.Handle
    $runStart = $p.StartTime
}
if ($guardResult) { Write-Host $guardResult }
Get-Content "$log.err" | Add-Content $log
Remove-Item -LiteralPath "$log.err"
if ($p.ExitCode -ne 0) {
    try {
        $runFolder = Join-Path $logs ('memoria-' + $p.Id)
        $titleReport = Get-ChildItem -LiteralPath (Join-Path $env:LARP_DATA_DIR '7952987A\temp') -Filter "*-$($p.Id).crash.log" -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -ge $runStart } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        & (Join-Path $bin 'registrar-cierre.ps1') -PlayLog $log -RunFolder $runFolder -GameId $p.Id -ExitCode $p.ExitCode -TitleReport $titleReport -AvailableBytes $lastAvailable -RamGuard:([bool]$guardResult)
    } catch { Write-Warning "No se pudo guardar el diagnostico del cierre: $_" }
}
Write-Host "exit $($p.ExitCode)"
exit $p.ExitCode
