<#
  MovieMode.ps1 - only the chosen monitor stays on; the other local screens and an optional remote screen go fully off.
  Usage:  MovieMode.ps1 -Action On | Off | Toggle | Status
  - Remote screen (optional): the Moonlight stream is quit (Apollo then removes its virtual display) and the panel is powered off.
    The virtual display is never detached by hand: that breaks Apollo.
  - Other local screens: removed with SetDisplayConfig WITHOUT saving to the Windows display database,
    so a reboot always comes back with the normal layout.
  - Any failure rolls back to the saved layout. Independent of Game Mode.
#>
param([ValidateSet('On', 'Off', 'Toggle', 'Status')][string]$Action = 'Toggle')

$ErrorActionPreference = 'Continue'
$AppRoot = Split-Path -Parent $PSScriptRoot
$DataDir = Join-Path $env:LOCALAPPDATA 'GameMode'
$StateFile = Join-Path $DataDir 'movie-state.json'
$LogFile = Join-Path $DataDir 'moviemode.log'
New-Item -ItemType Directory -Force -Path $DataDir | Out-Null

$Config = Get-Content (Join-Path $AppRoot 'config.json') -Raw | ConvertFrom-Json
$Movie = $Config.movieMode
$Keep = '#' + $Movie.keepMonitor
$Virtual = if ($Movie.virtualMonitor) { '#' + $Movie.virtualMonitor } else { '#no-virtual-monitor-configured' }
$Mutter = 'org.gnome.Mutter.DisplayConfig /org/gnome/Mutter/DisplayConfig org.gnome.Mutter.DisplayConfig PowerSaveMode'

function Log([string]$m) { Add-Content -Path $LogFile -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $m) -Encoding UTF8 }

Add-Type -ErrorAction SilentlyContinue -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class MmDisplay {
  const int PathSize = 72, ModeSize = 64;
  const uint ActiveOnly = 2, Apply_ = 0x80, Supplied = 0x20, AllowChanges = 0x400, TopologyExtend = 4, Invalid = 0xFFFFFFFF;
  [DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint f, out uint p, out uint m);
  [DllImport("user32.dll")] static extern int QueryDisplayConfig(uint f, ref uint np, [Out] byte[] p, ref uint nm, [Out] byte[] m, IntPtr t);
  [DllImport("user32.dll")] static extern int SetDisplayConfig(uint np, byte[] p, uint nm, byte[] m, uint f);
  [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo([In, Out] byte[] packet);
  public sealed class Snap { public byte[] Paths; public byte[] Modes; }

  public static Snap Query() {
    for (int tries = 0; tries < 5; tries++) {
      uint np, nm;
      int rc = GetDisplayConfigBufferSizes(ActiveOnly, out np, out nm);
      if (rc != 0) throw new InvalidOperationException("GetDisplayConfigBufferSizes " + rc);
      var p = new byte[np * PathSize]; var m = new byte[nm * ModeSize];
      rc = QueryDisplayConfig(ActiveOnly, ref np, p, ref nm, m, IntPtr.Zero);
      if (rc == 122) continue;   // layout changed between the two calls
      if (rc != 0) throw new InvalidOperationException("QueryDisplayConfig " + rc);
      Array.Resize(ref p, (int)np * PathSize); Array.Resize(ref m, (int)nm * ModeSize);
      return new Snap { Paths = p, Modes = m };
    }
    throw new InvalidOperationException("display layout kept changing");
  }

  public static Snap Make(string paths, string modes) { return new Snap { Paths = Convert.FromBase64String(paths), Modes = Convert.FromBase64String(modes) }; }

  static string TargetPath(byte[] paths, int i) {
    var pkt = new byte[420];
    BitConverter.GetBytes(2).CopyTo(pkt, 0);       // DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME
    BitConverter.GetBytes(420).CopyTo(pkt, 4);
    Buffer.BlockCopy(paths, i * PathSize + 20, pkt, 8, 8);   // target adapter LUID
    Buffer.BlockCopy(paths, i * PathSize + 28, pkt, 16, 4);  // target id
    if (DisplayConfigGetDeviceInfo(pkt) != 0) return null;
    string s = Encoding.Unicode.GetString(pkt, 164, 256);
    int z = s.IndexOf('\0');
    return z >= 0 ? s.Substring(0, z) : s;
  }

  public static string[] Active() {
    var s = Query(); var r = new List<string>();
    for (int i = 0; i < s.Paths.Length / PathSize; i++) { var d = TargetPath(s.Paths, i); if (d != null) r.Add(d); }
    return r.ToArray();
  }

  static bool Has(string d, string needle) { return d.IndexOf(needle, StringComparison.OrdinalIgnoreCase) >= 0; }

  static void Remap(byte[] path, int offset, byte[] modes, List<byte[]> outModes, Dictionary<uint, uint> map) {
    uint idx = BitConverter.ToUInt32(path, offset);
    if (idx == Invalid) return;
    uint n;
    if (!map.TryGetValue(idx, out n)) {
      var e = new byte[ModeSize]; Buffer.BlockCopy(modes, (int)idx * ModeSize, e, 0, ModeSize);
      n = (uint)outModes.Count; outModes.Add(e); map[idx] = n;
    }
    BitConverter.GetBytes(n).CopyTo(path, offset);
  }

  // applies the part of a snapshot whose monitor matches include (empty = all) and not exclude; never saved to the database
  public static int Apply(Snap s, string[] include, string exclude) {
    var ps = new List<byte[]>(); var ms = new List<byte[]>(); var map = new Dictionary<uint, uint>();
    for (int i = 0; i < s.Paths.Length / PathSize; i++) {
      string d = TargetPath(s.Paths, i);
      if (d == null) return -1;
      if (include != null && include.Length > 0) { bool hit = false; foreach (var x in include) if (Has(d, x)) hit = true; if (!hit) continue; }
      if (!string.IsNullOrEmpty(exclude) && Has(d, exclude)) continue;
      var p = new byte[PathSize]; Buffer.BlockCopy(s.Paths, i * PathSize, p, 0, PathSize);
      Remap(p, 12, s.Modes, ms, map); Remap(p, 32, s.Modes, ms, map);
      ps.Add(p);
    }
    if (ps.Count == 0) return -2;
    if (ps.Count == 1) foreach (var e in ms) if (BitConverter.ToInt32(e, 0) == 1) { Array.Clear(e, 28, 8); }   // single screen = primary at 0,0
    var pb = new byte[ps.Count * PathSize]; for (int i = 0; i < ps.Count; i++) ps[i].CopyTo(pb, i * PathSize);
    var mb = new byte[ms.Count * ModeSize]; for (int i = 0; i < ms.Count; i++) ms[i].CopyTo(mb, i * ModeSize);
    return SetDisplayConfig((uint)ps.Count, pb, (uint)ms.Count, mb, Apply_ | Supplied | AllowChanges);
  }

  public static int Extend() { return SetDisplayConfig(0, null, 0, null, Apply_ | TopologyExtend); }
}
'@

function Test-Monitor([string]$tag) { [bool](@([MmDisplay]::Active()) | Where-Object { $_.IndexOf($tag, [StringComparison]::OrdinalIgnoreCase) -ge 0 }) }
function Wait-For([scriptblock]$test, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    do { if (& $test) { return $true }; Start-Sleep -Milliseconds 500 } while ((Get-Date) -lt $deadline)
    [bool](& $test)
}
function Get-BootId { (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('s') }

# ---------- Remote over SSH ----------
function Get-RemoteIp {
    $f = $Movie.remoteScreen
    $n = Get-NetNeighbor -LinkLayerAddress $f.mac -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.State -ne 'Unreachable' } | Select-Object -First 1
    if ($n) { $n.IPAddress } else { $f.host }
}
function Invoke-Remote([string]$script) {
    $f = $Movie.remoteScreen
    $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($script -replace "`r`n", "`n")))
    $key = [Environment]::ExpandEnvironmentVariables($f.key)
    $out = & ssh.exe -i $key -o BatchMode=yes -o ConnectTimeout=5 "$($f.user)@$(Get-RemoteIp)" "echo $b64 | base64 -d | bash" 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }
    (@($out) -join ' ').Trim()
}
function Stop-RemoteScreen {
    if (-not $Movie.remoteScreen -or -not $Movie.remoteScreen.host) { return 'stream=0 screen=0' }   # no remote screen configured
    $h = $Movie.remoteScreen.streamHost
    Invoke-Remote @"
s=0
if pgrep -x moonlight >/dev/null; then
  s=1
  systemd-run --user --wait --collect --quiet timeout 20 flatpak run com.moonlight_stream.Moonlight quit $h >/dev/null 2>&1
  for i in `$(seq 1 6); do pgrep -x moonlight >/dev/null || break; sleep 1; done
  # the launcher reconnects unless Apollo reports no running app, so stop it too (its trap closes Moonlight)
  pkill -TERM -f '[w]indows-monitor.sh'
  for i in `$(seq 1 10); do pgrep -f '[w]indows-monitor.sh' >/dev/null || pgrep -x moonlight >/dev/null || break; sleep 1; done
fi
pgrep -x moonlight >/dev/null && flatpak kill com.moonlight_stream.Moonlight 2>/dev/null
busctl --user set-property $Mutter i 3
echo "stream=`$s screen=`$?"
"@
}
function Start-RemoteScreen([bool]$stream) {
    if (-not $Movie.remoteScreen -or -not $Movie.remoteScreen.host) { return 'screen=0' }
    $start = if ($stream) { 'systemd-run --user --collect --quiet "$HOME/.local/bin/windows-monitor.sh"' } else { 'true' }
    Invoke-Remote @"
busctl --user set-property $Mutter i 0
r=`$?
$start
echo "screen=`$r"
"@
}

# ---------- restore ----------
function Restore-Layout($state) {
    $rc = -1
    if ($state.boot -eq (Get-BootId)) {
        try { $rc = [MmDisplay]::Apply([MmDisplay]::Make($state.paths, $state.modes), [string[]]@(), $Virtual) } catch { Log "restore failed: $($_.Exception.Message)" }
    }
    if ($rc -ne 0) { Log "saved layout not usable (rc=$rc), using extend"; $rc = [MmDisplay]::Extend() }
    $rc
}

# ---------- main ----------
$mutex = New-Object System.Threading.Mutex($false, 'Local\GameModeMovie')
if (-not $mutex.WaitOne(0)) { '{"ok":false,"state":"busy","message":"Movie Mode is already switching"}'; exit 2 }

try {
    $isOn = Test-Path $StateFile
    if ($Action -eq 'Toggle') { $Action = if ($isOn) { 'Off' } else { 'On' } }
    $res = [ordered]@{ ok = $true; action = $Action; state = $null; message = ''; notes = @() }

    if ($Action -eq 'Status') {
        $res.state = if ($isOn) { 'on' } else { 'off' }
        $res.notes = @([MmDisplay]::Active())
    } elseif ($Action -eq 'On') {
        $prior = if ($isOn) { Get-Content $StateFile -Raw | ConvertFrom-Json } else { $null }
        if ($prior -and $prior.boot -eq (Get-BootId)) {
            $res.state = 'on'; $res.message = 'already on'
        } else {
            if (-not (Test-Monitor $Keep)) { throw "$($Movie.keepMonitor) monitor is not active, nothing was changed" }
            Log '--- ON'
            $snap = [MmDisplay]::Query()
            $state = [ordered]@{ since = (Get-Date).ToString('s'); boot = (Get-BootId); paths = [Convert]::ToBase64String($snap.Paths); modes = [Convert]::ToBase64String($snap.Modes); stream = $false; remoteOff = $false }
            $state | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8

            $f = Stop-RemoteScreen
            Log "remote off: $f"
            if ($f -match 'stream=1') { $state.stream = $true }
            if ($f -match 'screen=0') { $state.remoteOff = $true } else { $res.notes += 'Remote screen not switched off' }
            $state | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8

            $goneOk = Wait-For { -not (Test-Monitor $Virtual) } 15
            $include = if ($goneOk) { [string[]]@($Keep) } else { $res.notes += 'Remote virtual display still active'; [string[]]@($Keep, $Virtual) }
            $rc = [MmDisplay]::Apply([MmDisplay]::Query(), $include, '')
            $alone = ($rc -eq 0) -and (Wait-For { @([MmDisplay]::Active()).Count -eq $include.Count -and (Test-Monitor $Keep) } 5)
            if (-not $alone) {
                Log "apply failed rc=$rc, rolling back"
                [void](Restore-Layout ([pscustomobject]$state))
                if ($state.remoteOff -or $state.stream) { [void](Start-RemoteScreen ([bool]$state.stream)) }
                Remove-Item $StateFile -Force
                throw "could not switch the monitors (rc=$rc), layout restored"
            }
            $res.state = 'on'
            if (-not $goneOk -or -not $state.remoteOff) { $res.ok = $false }
            Log ('active: ' + (@([MmDisplay]::Active()) -join ', '))
        }
    } else {
        if (-not $isOn) {
            $res.state = 'off'; $res.message = 'already off'
        } else {
            Log '--- OFF'
            $state = Get-Content $StateFile -Raw | ConvertFrom-Json
            $rc = Restore-Layout $state
            if ($rc -ne 0) { $res.ok = $false; $res.notes += "layout restore rc=$rc" }
            $wantStream = [bool]$state.stream
            if ($wantStream -and (Get-Service ApolloService -ErrorAction SilentlyContinue).Status -ne 'Running') {
                $wantStream = $false; $res.ok = $false; $res.notes += 'Apollo is stopped, Remote stream not restarted'
            }
            $f = Start-RemoteScreen $wantStream
            Log "remote on: $f"
            if ($f -notmatch 'screen=0') { $res.ok = $false; $res.notes += 'Remote screen not switched on' }
            if ($wantStream -and -not (Wait-For { Test-Monitor $Virtual } 35)) { $res.ok = $false; $res.notes += 'Remote stream did not come back yet' }
            Remove-Item $StateFile -Force
            $res.state = 'off'
            Log ('active: ' + (@([MmDisplay]::Active()) -join ', '))
        }
    }
    if ($res.notes.Count) { Log ('notes: ' + ($res.notes -join ' | ')) }
    $res | ConvertTo-Json -Depth 4 -Compress
} catch {
    Log "error: $($_.Exception.Message)"
    (@{ ok = $false; state = 'error'; message = $_.Exception.Message } | ConvertTo-Json -Compress)
} finally {
    $mutex.ReleaseMutex(); $mutex.Dispose()
}
