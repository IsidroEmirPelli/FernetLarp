# Standalone synthetic test. No process enumeration, real process or sleeps.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../windows/rx6600/bin/ram-guard.ps1')
$dir = Join-Path ([IO.Path]::GetTempPath()) ('larp-guard-' + [guid]::NewGuid())
[void][IO.Directory]::CreateDirectory($dir)
try {
    $file = Join-Path $dir 'inventory.csv'
    $sampler = New-LarpPressureSampler $file
    $t = [datetime]::UtcNow
    $rows = @(1..10 | ForEach-Object {
        [LarpPressureSampler+Row]@{ Id = $_; Name = "p$_"; Resident = $_ * 100; Private = $_ * 200 }
    })
    $sampler.Save(1, 4GB, $t, $rows)
    $rows = @($rows | ForEach-Object {
        [LarpPressureSampler+Row]@{ Id = $_.Id; Name = $_.Name; Resident = $_.Resident; Private = $_.Private }
    })
    $rows[1].Resident += 52
    $rows += [LarpPressureSampler+Row]@{ Id = 11; Name = 'new,app'; Resident = 350; Private = 421 }
    $sampler.Save(1, 900MB, $t.AddSeconds(5), $rows)
    $all = @(Import-Csv -LiteralPath $file)
    $last = @($all | Where-Object referencia_utc)
    if ($all.Count -ne 16 -or $last.Count -ne 9) { throw 'Wrong union of top residents, new users and game' }
    if ($last.pid -notcontains '1' -or $last.pid -notcontains '10') { throw 'Lost the game or the largest process' }
    if (($last | Where-Object pid -eq 2).delta_residente_bytes -ne '52') { throw 'Lost growth outside resident top six' }
    $new = $last | Where-Object nombre -eq 'new,app'
    if ($new.delta_residente_bytes -ne '350' -or $new.privada_bytes -ne '421') { throw 'Missing new process' }

    # Run the poll loop with a synthetic game and deterministic memory readings.
    # Replace the platform-dependent type and getter only in this test copy.
    $body = (Get-Command Wait-LarpWithRamGuard).Definition
    $body = $body.Replace('[System.Diagnostics.Process]$Game', '[pscustomobject]$Game')
    $body = $body.Replace('[LarpRamGuard]::Available()', '$Game.Readings.Dequeue()')
    $loop = [scriptblock]::Create($body)
    function New-LarpPressureSampler { throw 'Unwritable diagnostics' }
    $old = $env:LARP_CARD_TIMES
    try {
        $env:LARP_CARD_TIMES = '1'
        $game = [pscustomobject]@{
            Id = 777; StartTime = $t; HasExited = $false; WorkingSet64 = 10GB
            Readings = [Collections.Queue]::new([object[]]@(2GB, 501MB, 500MB))
        }
        $game | Add-Member ScriptMethod WaitForExit { return $this.HasExited }
        $game | Add-Member ScriptMethod Kill { $this.HasExited = $true }
        $game | Add-Member ScriptMethod Refresh {}
        $free = 0L
        $result = & $loop -Game $game -GuardLog (Join-Path $dir 'guard.log') -LastAvailable ([ref]$free)
        if (!$game.HasExited -or $free -ne 500MB -or !$result) { throw 'Guard did not stop at 500 MiB' }
        $ram = @(Import-Csv -Path (Join-Path $dir 'ram-777-*.csv'))
        if ($ram[-1].ram_disponible_bytes -ne '524288000' -or $ram[-1].residente_larp_bytes) { throw 'Invalid final sample' }
    } finally { $env:LARP_CARD_TIMES = $old }
    'RAM guard synthetic tests passed'
} finally {
    foreach ($item in [IO.Directory]::GetFiles($dir)) { [IO.File]::Delete($item) }
    [IO.Directory]::Delete($dir)
}
