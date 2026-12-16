function New-LarpPressureSampler([string]$File) {
    # Optional and separate from the guard. No process inventory on its
    # polling thread, and no queued backlog if a sample or write is slow.
    if (-not ('LarpPressureSampler' -as [type])) {
        Add-Type -ErrorAction Stop @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;

public sealed class LarpPressureSampler {
    public sealed class Row {
        public int Id;
        public string Name;
        public long Resident, Private, Growth;
    }
    readonly string file;
    int busy;
    DateTime previous;
    Dictionary<int, Row> last = new Dictionary<int, Row>();
    public LarpPressureSampler(string path) { file = path; }

    public void Sample(int game, ulong available, DateTime utc) {
        if (Interlocked.Exchange(ref busy, 1) != 0) return;
        ThreadPool.QueueUserWorkItem(delegate {
            try {
                var rows = new List<Row>();
                foreach (Process p in Process.GetProcesses()) {
                    using (p) {
                        try {
                            rows.Add(new Row { Id = p.Id, Name = p.ProcessName,
                                Resident = p.WorkingSet64, Private = p.PrivateMemorySize64 });
                        } catch (Exception) { } // Individual processes can disappear.
                    }
                }
                Save(game, available, utc, rows.ToArray());
            } catch (Exception) { } // Diagnostics must never stop protection.
            finally { Interlocked.Exchange(ref busy, 0); }
        });
    }

    public void Save(int game, ulong available, DateTime utc, Row[] rows) {
        foreach (Row r in rows) {
            Row prev;
            r.Growth = last.TryGetValue(r.Id, out prev) && prev.Name == r.Name
                ? r.Resident - prev.Resident : (last.Count == 0 ? 0 : r.Resident);
        }
        var selected = rows.Where(r => r.Id == game)
            .Concat(rows.OrderByDescending(r => r.Resident).Take(6))
            .Concat(rows.Where(r => r.Growth > 0).OrderByDescending(r => r.Growth).Take(6)).Distinct();
        bool first = !File.Exists(file);
        using (var writer = new StreamWriter(file, true, System.Text.Encoding.UTF8)) {
            if (first) writer.WriteLine("utc,ram_disponible_bytes,pid,nombre,residente_bytes,privada_bytes,delta_residente_bytes,referencia_utc");
            foreach (Row r in selected) {
                string name = Path.GetFileName(r.Name).Replace("\"", "\"\"");
                if (name.Length > 0 && "=+-@".IndexOf(name[0]) >= 0) name = "'" + name;
                writer.WriteLine("{0:o},{1},{2},\"{3}\",{4},{5},{6},{7}", utc, available,
                    r.Id, name, r.Resident, r.Private, r.Growth, last.Count == 0 ? "" : previous.ToString("o"));
            }
        }
        last = rows.ToDictionary(r => r.Id);
        previous = utc;
    }
}
'@
    }
    return [LarpPressureSampler]::new($File)
}

function Write-LarpRamSample($File, $When, $Available, $Resident) {
    if (-not [IO.File]::Exists($File)) {
        [IO.File]::WriteAllText($File, "utc,ram_disponible_bytes,residente_larp_bytes`r`n")
    }
    [IO.File]::AppendAllText($File, ('{0:o},{1},{2}' -f $When,$Available,$Resident) + [Environment]::NewLine)
}

function Wait-LarpWithRamGuard {
    param(
        [Parameter(Mandatory)][System.Diagnostics.Process]$Game,
        [Parameter(Mandatory)][string]$GuardLog,
        [ref]$LastAvailable
    )
    if (-not ('LarpRamGuard' -as [type])) {
        Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class LarpRamGuard {
    [StructLayout(LayoutKind.Sequential)]
    struct Status {
        public uint Length, Load;
        public ulong TotalPhysical, AvailablePhysical, TotalPageFile, AvailablePageFile,
                     TotalVirtual, AvailableVirtual, AvailableExtendedVirtual;
    }
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GlobalMemoryStatusEx(ref Status status);
    public static ulong Available() {
        var status = new Status { Length = (uint)Marshal.SizeOf(typeof(Status)) };
        if (!GlobalMemoryStatusEx(ref status)) throw new System.ComponentModel.Win32Exception();
        return status.AvailablePhysical;
    }
}
'@
    }
    $sampleAt = [datetime]::MinValue
    $sampleFile = Join-Path (Split-Path -Parent $GuardLog) ("ram-{0}-{1}.csv" -f $Game.Id, $Game.StartTime.ToUniversalTime().ToString('yyyyMMdd-HHmmss'))
    $sampler = $null
    $processAt = [datetime]::MinValue
    if ($env:LARP_CARD_TIMES -eq '1') {
        try {
            $file = Join-Path (Split-Path -Parent $sampleFile) ([IO.Path]::GetFileName($sampleFile) -replace '^ram-', 'procesos-')
            $sampler = New-LarpPressureSampler $file
        } catch { Write-Verbose "Diagnostico de procesos omitido: $_" }
    }
    while (-not $Game.WaitForExit(1000)) {
        $available = [LarpRamGuard]::Available()
        if ($null -ne $LastAvailable) { $LastAvailable.Value = [long]$available }
        $now = [DateTime]::UtcNow
        if ($available -le 500MB) {
            if (-not $Game.HasExited) { $Game.Kill() }
            $Game.WaitForExit()
            # A terminated process has no reliable live working set. Keep
            # the final RAM reading without attributing a stale size to it.
            try { Write-LarpRamSample $sampleFile $now $available $null } catch { Write-Verbose "Muestra final omitida: $_" }
            $message = "$($now.ToLocalTime().ToString('o')) RAM disponible: $available bytes (umbral 500 MiB). Cerrando LARP PID $($Game.Id)."
            try { Add-Content -LiteralPath $GuardLog -Value $message -ErrorAction Stop } catch { Write-Warning $_ }
            return $message
        }
        if ($now -ge $sampleAt -or ($sampler -and $available -le 1GB)) {
            $sampleAt = $now.AddSeconds(5)
            try {
                $Game.Refresh()
                Write-LarpRamSample $sampleFile $now $available $Game.WorkingSet64
            } catch { Write-Verbose "Muestra de RAM omitida: $_" }
        }
        if ($sampler -and $now -ge $processAt -and ($processAt -eq [datetime]::MinValue -or $available -le 2560MB)) {
            $processAt = $now.AddSeconds(5)
            try { $sampler.Sample($Game.Id, $available, $now) } catch { Write-Verbose "Muestra de procesos omitida: $_" }
        }
    }
}
