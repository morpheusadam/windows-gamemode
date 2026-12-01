<#
  GameMode.ps1 - one-click Game Mode for Windows 11 (user half).
  Usage:  GameMode.ps1 -Action On | Off | Toggle | Status
  Normally started by GameMode.exe (taskbar / dock / jump list), never needs a UAC prompt:
  the admin work is done by the scheduled tasks \GameMode\Elevated-On|Off (see Install.ps1).
#>
param([ValidateSet('On', 'Off', 'Toggle', 'Status', 'DryRun')][string]$Action = 'Toggle')

$ErrorActionPreference = 'Continue'
$AppRoot = Split-Path -Parent $PSScriptRoot
$DataDir = Join-Path $env:LOCALAPPDATA 'GameMode'
$StateFile = Join-Path $DataDir 'state.json'
$ResultFile = Join-Path $DataDir 'last-result.json'
$LogFile = Join-Path $DataDir 'gamemode.log'
$ElevatedResult = 'C:\ProgramData\GameMode\elevated-result.json'
New-Item -ItemType Directory -Force -Path $DataDir | Out-Null

$Config = Get-Content (Join-Path $AppRoot 'config.json') -Raw | ConvertFrom-Json
$KeepNames = @($Config.keepProcesses | ForEach-Object { $_.ToLowerInvariant() })
$CloseNames = @($Config.alsoCloseWindowsApps | ForEach-Object { $_.ToLowerInvariant() })
$RootNames = @($Config.protectedRoots | ForEach-Object { $_.ToLowerInvariant() })
$RestoreNames = @($Config.restoreAfterGame | ForEach-Object { $_.ToLowerInvariant() })

function Log([string]$m) { Add-Content -Path $LogFile -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $m) -Encoding UTF8 }
function BaseName([string]$n) { ($n -replace '\.exe$', '').ToLowerInvariant() }
function Get-UsedMB { $os = Get-CimInstance Win32_OperatingSystem; [int](($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / 1KB) }

Add-Type -ErrorAction SilentlyContinue -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class GmWin {
  [DllImport("user32.dll")] public static extern IntPtr FindWindow(string c, string w);
  [DllImport("user32.dll")] public static extern IntPtr FindWindowEx(IntPtr p, IntPtr a, string c, string w);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
  [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint a, uint b, int[] c, uint f);
  [StructLayout(LayoutKind.Sequential)] public struct STICKYKEYS { public uint cbSize; public uint dwFlags; }
  [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint a, uint b, ref STICKYKEYS c, uint f);
  // mouse acceleration ("Enhance pointer precision"): {threshold1, threshold2, speed}
  public static int[] GetMouse() { var m = new int[3]; SystemParametersInfo(0x0003, 0, m, 0); return m; }
  public static void SetMouse(int[] m) { SystemParametersInfo(0x0004, 0, m, 0x01 | 0x02); }
  public static uint GetSticky() { var s = new STICKYKEYS(); s.cbSize = 8; SystemParametersInfo(0x003A, 8, ref s, 0); return s.dwFlags; }
  public static void SetSticky(uint f) { var s = new STICKYKEYS(); s.cbSize = 8; s.dwFlags = f; SystemParametersInfo(0x003B, 8, ref s, 0x01 | 0x02); }
  public static void ShowTaskbars() {
    IntPtr h = FindWindow("Shell_TrayWnd", null); if (h != IntPtr.Zero) ShowWindow(h, 5);
    IntPtr s = IntPtr.Zero;
    while ((s = FindWindowEx(IntPtr.Zero, s, "Shell_SecondaryTrayWnd", null)) != IntPtr.Zero) ShowWindow(s, 5);
  }
}
'@

# ---------- registry tweaks (HKCU, saved and restored exactly) ----------
$RegTweaks = @(
    @{ Path = 'HKCU:\Software\Microsoft\GameBar'; Name = 'AutoGameModeEnabled'; Value = 1 },
    @{ Path = 'HKCU:\Software\Microsoft\GameBar'; Name = 'AllowAutoGameMode'; Value = 1 },
    @{ Path = 'HKCU:\System\GameConfigStore'; Name = 'GameDVR_Enabled'; Value = 0 },
    @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'; Name = 'AppCaptureEnabled'; Value = 0 },
    @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'; Name = 'HistoricalCaptureEnabled'; Value = 0 },
    @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\PushNotifications'; Name = 'ToastEnabled'; Value = 0 }
)
function Set-RegTweaks {
    $saved = @()
    foreach ($t in $RegTweaks) {
        $cur = (Get-ItemProperty -Path $t.Path -Name $t.Name -ErrorAction SilentlyContinue).($t.Name)
        $saved += [pscustomobject]@{ Path = $t.Path; Name = $t.Name; Existed = ($null -ne $cur); Value = $cur }
        if (-not (Test-Path $t.Path)) { New-Item -Path $t.Path -Force | Out-Null }
        New-ItemProperty -Path $t.Path -Name $t.Name -Value $t.Value -PropertyType DWord -Force | Out-Null
    }
    $saved
}
function Restore-RegTweaks($saved) {
    foreach ($s in @($saved)) {
        if ($s.Existed) { New-ItemProperty -Path $s.Path -Name $s.Name -Value ([int]$s.Value) -PropertyType DWord -Force | Out-Null }
        else { Remove-ItemProperty -Path $s.Path -Name $s.Name -ErrorAction SilentlyContinue }
    }
}

# ---------- Windows input / graphics settings for games (saved and restored) ----------
$DxKey = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
function Set-GameInput {
    $saved = [ordered]@{ mouse = @([GmWin]::GetMouse()); sticky = [GmWin]::GetSticky(); dx = (Get-ItemProperty $DxKey -Name DirectXUserGlobalSettings -ErrorAction SilentlyContinue).DirectXUserGlobalSettings }
    [GmWin]::SetMouse(@(0, 0, 0))                                    # raw 1:1 mouse aim, no acceleration
    [GmWin]::SetSticky($saved.sticky -band (-bnot [uint32]0x0C))     # no Sticky Keys popup on 5x Shift
    if (-not (Test-Path $DxKey)) { New-Item -Path $DxKey -Force | Out-Null }
    # flip-model swap chain for windowed/borderless games (lower latency) + variable refresh rate
    Set-ItemProperty -Path $DxKey -Name DirectXUserGlobalSettings -Value 'SwapEffectUpgradeEnable=1;VRROptimizeEnable=1;'
    # every game in C:\Games runs on the RTX GPU (kept after Off; it is the right setting for games anyway)
    $n = 0
    foreach ($exe in Get-ChildItem 'C:\Games' -Recurse -Filter *.exe -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch '(?i)crash|crs-|report|unins|setup|redist|vc_|dxsetup|helper|updater' }) {
        $cur = (Get-ItemProperty $DxKey -Name $exe.FullName -ErrorAction SilentlyContinue).($exe.FullName)
        if ($cur -notmatch 'GpuPreference=2') { Set-ItemProperty -Path $DxKey -Name $exe.FullName -Value 'GpuPreference=2;'; $n++ }
    }
    $saved.gpuPrefsAdded = $n
    $saved
}
function Restore-GameInput($saved) {
    if (-not $saved) { return }
    if ($saved.mouse) { [GmWin]::SetMouse([int[]]@($saved.mouse)) }
    if ($null -ne $saved.sticky) { [GmWin]::SetSticky([uint32]$saved.sticky) }
    if ($saved.dx) { Set-ItemProperty -Path $DxKey -Name DirectXUserGlobalSettings -Value $saved.dx }
    else { Remove-ItemProperty -Path $DxKey -Name DirectXUserGlobalSettings -ErrorAction SilentlyContinue }
}

# ---------- admin half through the scheduled task ----------
function Invoke-Elevated([string]$act) {
    $before = if (Test-Path $ElevatedResult) { (Get-Item $ElevatedResult).LastWriteTimeUtc } else { [datetime]::MinValue }
    $out = & schtasks.exe /Run /TN "\GameMode\Elevated-$act" 2>&1
    if ($LASTEXITCODE -ne 0) { Log "elevated task failed to start: $out"; return @{ ok = $false; notes = @('admin task missing - run Install.ps1') } }
    $deadline = (Get-Date).AddSeconds(90)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 400
        if ((Test-Path $ElevatedResult) -and (Get-Item $ElevatedResult).LastWriteTimeUtc -gt $before) {
            Start-Sleep -Milliseconds 200
            try { return (Get-Content $ElevatedResult -Raw | ConvertFrom-Json) } catch { }
        }
    }
    @{ ok = $false; notes = @('admin task timed out') }
}

# ---------- process handling ----------
function Stop-Tree([int]$procId) { & taskkill.exe /F /T /PID $procId 2>&1 | Out-Null }

function Stop-Shell-Extras {
    # Lively (live wallpapers) and Seelen UI (dock, top bar) are closed first and always come back at Off.
    # The admin half also stops the Seelen service, which would otherwise reopen it within seconds.
    $closed = @()
    Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path -like '*\Lively Wallpaper\*' } | ForEach-Object { Stop-Tree $_.Id; $closed += 'Lively' }
    # Seelen UI stays open in Game Mode
    Start-Sleep -Milliseconds 800
    [GmWin]::ShowTaskbars()
    $closed | Select-Object -Unique
}

function Get-CloseCandidates {
    $all = @(Get-CimInstance Win32_Process)
    $byId = @{}; foreach ($p in $all) { $byId[[int]$p.ProcessId] = $p }
    $kids = @{}; foreach ($p in $all) { $pp = [int]$p.ParentProcessId; if (-not $kids.ContainsKey($pp)) { $kids[$pp] = New-Object System.Collections.ArrayList }; [void]$kids[$pp].Add([int]$p.ProcessId) }
    $mySession = (Get-Process -Id $PID).SessionId
    $protected = New-Object 'System.Collections.Generic.HashSet[int]'

    # this script and everything above it (launcher, task host)
    $cur = [int]$PID; $guard = 0
    $ancestors = New-Object 'System.Collections.Generic.HashSet[int]'
    while ($cur -and $byId.ContainsKey($cur) -and $guard++ -lt 64) { [void]$protected.Add($cur); [void]$ancestors.Add($cur); $cur = [int]$byId[$cur].ParentProcessId }

    # protected roots (VS Code, v2rayN) and protected command lines (Claude Code stack) with all descendants
    $stack = New-Object System.Collections.Stack
    foreach ($p in $all) {
        $n = BaseName $p.Name
        if ($RootNames -contains $n -or ($Config.protectedCommandLinePattern -and $p.CommandLine -and $p.CommandLine -match $Config.protectedCommandLinePattern)) { $stack.Push([int]$p.ProcessId) }
    }
    while ($stack.Count) {
        $id = $stack.Pop()
        if ($protected.Add($id) -and $kids.ContainsKey($id)) { foreach ($k in $kids[$id]) { $stack.Push($k) } }
    }

    $cands = foreach ($p in $all) {
        $id = [int]$p.ProcessId; $n = BaseName $p.Name
        # forceCloseCommandLinePattern beats protection/keep lists (claude-mem worker, chroma, MCP filesystem...), never the script's own ancestors
        $force = [bool]($Config.forceCloseCommandLinePattern -and $p.CommandLine -and $p.CommandLine -match $Config.forceCloseCommandLinePattern)
        if ($p.SessionId -ne $mySession -or $ancestors.Contains($id)) { continue }
        if ($force) { $p; continue }
        if ($protected.Contains($id)) { continue }
        if ($KeepNames -contains $n) { continue }
        if ($Config.keepNamePattern -and $n -match $Config.keepNamePattern) { continue }   # never kill installers
        $path = $p.ExecutablePath
        $close = $CloseNames -contains $n
        if (-not $close) {
            if (-not $path) { continue }
            $kept = $false
            foreach ($pre in $Config.keepPathPrefixes) { if ($path.StartsWith($pre, [StringComparison]::OrdinalIgnoreCase)) { $kept = $true; break } }
            if ($kept) { continue }
        }
        $p
    }
    $cands = @($cands)
    $candIds = New-Object 'System.Collections.Generic.HashSet[int]'; foreach ($c in $cands) { [void]$candIds.Add([int]$c.ProcessId) }
    foreach ($c in $cands) { $c | Add-Member -NotePropertyName IsTop -NotePropertyValue (-not $candIds.Contains([int]$c.ParentProcessId)) -Force }
    $cands
}

function Close-BackgroundApps {
    $cands = @(Get-CloseCandidates)
    $tops = @($cands | Where-Object IsTop)
    $restore = @(); $names = @()
    foreach ($t in $tops) {
        $n = BaseName $t.Name; $names += $n
        if ($RestoreNames -contains $n -and $t.ExecutablePath -and -not ($restore | Where-Object { $_.Name -eq $n })) {
            $args = ''
            if ($t.CommandLine) { $args = ($t.CommandLine -replace '^\s*("[^"]*"|\S+)\s*', '') }
            if ($n -eq 'onedrive') { $args = '/background' }
            $restore += [pscustomobject]@{ Name = $n; Path = $t.ExecutablePath; Args = $args }
        }
    }
    # OneDrive: proper shutdown so it never stops mid-sync
    $od = $tops | Where-Object { (BaseName $_.Name) -eq 'onedrive' } | Select-Object -First 1
    if ($od -and $od.ExecutablePath) { Start-Process -FilePath $od.ExecutablePath -ArgumentList '/shutdown' -WindowStyle Hidden -ErrorAction SilentlyContinue }

    # 1) polite close (lets browsers save their session), 2) force the rest
    foreach ($t in $tops) {
        try { $gp = Get-Process -Id $t.ProcessId -ErrorAction Stop; if ($gp.MainWindowHandle -ne 0) { [void]$gp.CloseMainWindow() } } catch { }
    }
    $deadline = (Get-Date).AddSeconds([double]$Config.gracefulCloseSeconds)
    while ((Get-Date) -lt $deadline) {
        if (-not ($tops | Where-Object { Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue })) { break }
        Start-Sleep -Milliseconds 300
    }
    foreach ($t in $tops) { if (Get-Process -Id $t.ProcessId -ErrorAction SilentlyContinue) { Stop-Tree $t.ProcessId } }
    foreach ($c in $cands) { if (Get-Process -Id $c.ProcessId -ErrorAction SilentlyContinue) { Stop-Process -Id $c.ProcessId -Force -ErrorAction SilentlyContinue } }
    [pscustomobject]@{ Names = @($names | Select-Object -Unique); Restore = $restore }
}

function Start-Restore($state) {
    # the admin half restarts the Seelen service, which opens the dock; fall back to starting it directly
    for ($i = 0; $i -lt 20 -and -not (Get-Process -Name 'seelen-ui' -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 500 }
    if (-not (Get-Process -Name 'seelen-ui' -ErrorAction SilentlyContinue)) {
        Start-Process explorer.exe -ArgumentList "shell:AppsFolder\$($Config.seelenAppId)"
    }
    # Electron apps (Ferdium, Discord...) quit at once if this variable leaks in from VS Code
    Remove-Item Env:ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue
    # Lively restores the last live wallpapers on its own when it starts; its window is closed right after
    $lively = [Environment]::ExpandEnvironmentVariables($Config.livelyExe)
    if ((Test-Path $lively) -and -not (Get-Process -Name 'Lively' -ErrorAction SilentlyContinue)) {
        Start-Process -FilePath $lively -ErrorAction SilentlyContinue
        Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile', '-Command', "Start-Sleep 8; if ((Get-Process Lively -ErrorAction SilentlyContinue) -and -not (Test-Path '$StateFile')) { & '$lively' app --showApp=false }"
    }
    foreach ($r in @($state.restore)) {
        if (Get-Process -Name $r.Name -ErrorAction SilentlyContinue) { continue }
        if (-not (Test-Path $r.Path)) { continue }
        try {
            if ($r.Args) { Start-Process -FilePath $r.Path -ArgumentList $r.Args -WorkingDirectory (Split-Path $r.Path) -WindowStyle Minimized }
            else { Start-Process -FilePath $r.Path -WorkingDirectory (Split-Path $r.Path) -WindowStyle Minimized }
        } catch { Log "restore $($r.Name) failed: $($_.Exception.Message)" }
    }
}

# ---------- main ----------
$mutex = New-Object System.Threading.Mutex($false, 'Local\GameModeToggle')
if (-not $mutex.WaitOne(0)) { '{"ok":false,"state":"busy","message":"Game Mode is already switching"}'; exit 2 }

try {
    $isOn = Test-Path $StateFile
    if ($Action -eq 'Toggle') { $Action = if ($isOn) { 'Off' } else { 'On' } }
    $res = [ordered]@{ ok = $true; action = $Action; state = $null; message = ''; ramBeforeMB = (Get-UsedMB); ramAfterMB = 0; closed = @(); notes = @() }

    if ($Action -eq 'Status') {
        $res.state = if ($isOn) { 'on' } else { 'off' }
    } elseif ($Action -eq 'DryRun') {
        # list what ON would close, change nothing
        $res.state = if ($isOn) { 'on' } else { 'off' }
        $c = @(Get-CloseCandidates)
        $res.closed = @($c | Where-Object IsTop | ForEach-Object { BaseName $_.Name } | Select-Object -Unique)
        $res.notes = @($c | Group-Object { BaseName $_.Name } | ForEach-Object { '{0} x{1} {2}MB' -f $_.Name, $_.Count, [int](($_.Group | Measure-Object WorkingSetSize -Sum).Sum / 1MB) })
    } elseif ($Action -eq 'On') {
        if ($isOn) {
            # a reboot ends the session (apps, services, Seelen are back) but leaves state.json: restore it, then do a real ON
            $prev = Get-Content $StateFile -Raw | ConvertFrom-Json
            if ([datetime]$prev.since -lt (Get-CimInstance Win32_OperatingSystem).LastBootUpTime) {
                Log '--- stale state from before the last reboot: restoring it before ON'
                [void](Invoke-Elevated 'Off')
                Restore-RegTweaks $prev.registry
                Restore-GameInput $prev.input
                Remove-Item $StateFile -Force
                $isOn = $false
            }
        }
        if ($isOn) {
            $res.state = 'on'; $res.message = 'already on'
        } else {
            Log '--- ON'
            $reg = Set-RegTweaks
            $gameInput = Set-GameInput
            $extras = Stop-Shell-Extras
            $apps = Close-BackgroundApps
            $state = [ordered]@{ since = (Get-Date).ToString('s'); registry = $reg; input = $gameInput; shell = @($extras); restore = $apps.Restore; closed = $apps.Names }
            $state | ConvertTo-Json -Depth 5 | Set-Content -Path $StateFile -Encoding UTF8
            $el = Invoke-Elevated 'On'
            Start-Sleep -Seconds 1
            [GmWin]::ShowTaskbars()
            $res.state = 'on'; $res.closed = @($extras) + @($apps.Names); $res.notes = @($el.notes)
            if (-not $el.ok) { $res.ok = $false }
            Log ("closed: " + ($res.closed -join ', ')); Log ("admin: " + ($res.notes -join ' | '))
        }
    } else {
        if (-not $isOn) {
            $res.state = 'off'; $res.message = 'already off'
        } else {
            Log '--- OFF'
            $state = Get-Content $StateFile -Raw | ConvertFrom-Json
            $el = Invoke-Elevated 'Off'
            Restore-RegTweaks $state.registry
            Restore-GameInput $state.input
            Start-Restore $state
            Remove-Item $StateFile -Force
            $res.state = 'off'; $res.notes = @($el.notes)
            if (-not $el.ok) { $res.ok = $false }
            Log ("admin: " + ($res.notes -join ' | '))
        }
    }
    $res.ramAfterMB = Get-UsedMB
    $json = $res | ConvertTo-Json -Depth 4 -Compress
    Set-Content -Path $ResultFile -Value $json -Encoding UTF8
    $json
} catch {
    Log "error: $($_.Exception.Message)"
    (@{ ok = $false; state = 'error'; message = $_.Exception.Message } | ConvertTo-Json -Compress)
} finally {
    $mutex.ReleaseMutex(); $mutex.Dispose()
}
