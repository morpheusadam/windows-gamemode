<#
  GameMode.Elevated.ps1 - the admin half of Game Mode.
  Runs ONLY from the scheduled tasks \GameMode\Elevated-On / \GameMode\Elevated-Off
  (registered by Install.ps1, RunLevel Highest). Install.ps1 copies this file to
  C:\ProgramData\GameMode\ and locks it so a normal (non-admin) process cannot edit it.
  It reads no settings from user-writable files on purpose.
#>
param([Parameter(Mandatory)][ValidateSet('On', 'Off')][string]$Action)

$ErrorActionPreference = 'Continue'
$Root = 'C:\ProgramData\GameMode'
$StateFile = Join-Path $Root 'elevated-state.json'
$ResultFile = Join-Path $Root 'elevated-result.json'
$LogFile = Join-Path $Root 'elevated.log'

# Services stopped while gaming (only the ones that were running get started again).
$Services = @('WSearch', 'SysMain', 'DiagTrack', 'DoSvc', 'UsoSvc', 'wuauserv', 'Spooler', 'MapsBroker', 'PcaSvc', 'WerSvc', 'ApolloService')
$UpdateServices = @('wuauserv', 'UsoSvc', 'DoSvc')
$BestPerformance = [Guid]'ded574b5-45a0-4f42-8737-46345c09c238'
$LenovoPerformance = 3
# Lenovo Vantage "gaming" switches applied directly through its WMI interface (what Vantage itself calls)
$LenovoPanelOverdrive = $true      # faster pixel response on the laptop screen
$LenovoDisableWinKey = $true       # no accidental Start menu in games (restored at Off)
# MMCSS "Games" task profile: higher CPU/GPU scheduling priority for games
$MmcssKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games'
$MmcssValues = [ordered]@{ 'GPU Priority' = @(8, 'DWord'); 'Priority' = @(6, 'DWord'); 'Scheduling Category' = @('High', 'String'); 'SFIO Priority' = @('High', 'String') }

function Log([string]$m) { Add-Content -Path $LogFile -Value ('{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}' -f (Get-Date), $Action, $m) -Encoding UTF8 }

Add-Type -ErrorAction SilentlyContinue -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class GmNative {
  [DllImport("powrprof.dll")] public static extern uint PowerGetEffectiveOverlayScheme(out Guid g);
  [DllImport("powrprof.dll")] public static extern uint PowerSetActiveOverlayScheme(Guid g);
  [StructLayout(LayoutKind.Sequential, Pack = 1)] struct TP { public int Count; public long Luid; public int Attr; }
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr h, int a, out IntPtr t);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool LookupPrivilegeValue(string s, string n, out long l);
  [DllImport("advapi32.dll", SetLastError = true)] static extern bool AdjustTokenPrivileges(IntPtr t, bool d, ref TP n, int l, IntPtr p, IntPtr r);
  [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  [DllImport("ntdll.dll")] static extern uint NtSetSystemInformation(int c, ref int i, int l);
  public static uint PurgeStandbyList() {
    IntPtr t; if (!OpenProcessToken(GetCurrentProcess(), 0x28, out t)) return 0xFFFFFFFF;
    TP tp = new TP { Count = 1, Attr = 2 };
    LookupPrivilegeValue(null, "SeProfileSingleProcessPrivilege", out tp.Luid);
    AdjustTokenPrivileges(t, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero); CloseHandle(t);
    int cmd = 4; return NtSetSystemInformation(80, ref cmd, 4);
  }
}
'@

function Get-Overlay { $g = [Guid]::Empty; [void][GmNative]::PowerGetEffectiveOverlayScheme([ref]$g); $g }
function Get-GameZone { try { Get-CimInstance -Namespace root\WMI -ClassName LENOVO_GAMEZONE_DATA -ErrorAction Stop | Select-Object -First 1 } catch { $null } }
function Get-FanMode($gz) { try { [int](Invoke-CimMethod -InputObject $gz -MethodName GetSmartFanMode -ErrorAction Stop).Data } catch { $null } }
function Invoke-Gz($gz, [string]$method, $data) {
    try {
        if ($null -eq $data) { $r = Invoke-CimMethod -InputObject $gz -MethodName $method -ErrorAction Stop }
        else { $r = Invoke-CimMethod -InputObject $gz -MethodName $method -Arguments @{ Data = [uint32]$data } -ErrorAction Stop }
        if ($null -ne $r.Data) { [int]$r.Data } else { 0 }
    } catch { Log "$method failed: $($_.Exception.Message)"; $null }
}
function Set-FanMode($gz, [int]$v) { try { [void](Invoke-CimMethod -InputObject $gz -MethodName SetSmartFanMode -Arguments @{ Data = [uint32]$v } -ErrorAction Stop); $true } catch { Log "fan mode $v failed: $($_.Exception.Message)"; $false } }

$result = [ordered]@{ action = $Action; ok = $true; time = (Get-Date).ToString('s'); notes = @() }

try {
    if ($Action -eq 'On') {
        if (Test-Path $StateFile) {
            $result.notes += 'already on (kept the first saved state)'
        } else {
            $state = [ordered]@{ overlay = (Get-Overlay).ToString(); fanMode = $null; services = @() }

            # 0. Seelen UI: its elevated service relaunches the dock within seconds, so stop the service too
            # Disabled: Seelen UI stays open in Game Mode
            $state.seelen = $false

            # 1. Windows power mode -> Best performance (plan stays Balanced)
            [void][GmNative]::PowerSetActiveOverlayScheme($BestPerformance)
            $result.notes += "power mode: best performance (was $($state.overlay))"

            # 2. Lenovo Legion mode -> Performance (fan + CPU/GPU power limits)
            $gz = Get-GameZone
            if ($gz) {
                $state.fanMode = Get-FanMode $gz
                if (Set-FanMode $gz $LenovoPerformance) { $result.notes += "lenovo mode: performance (was $($state.fanMode))" }
                if ($LenovoPanelOverdrive -and (Invoke-Gz $gz 'IsSupportOD' $null) -eq 1) {
                    $state.overdrive = Invoke-Gz $gz 'GetODStatus' $null
                    if ($null -ne $state.overdrive -and $state.overdrive -ne 1) { [void](Invoke-Gz $gz 'SetODStatus' 1) }
                    $result.notes += "panel overdrive on (was $($state.overdrive))"
                }
                if ($LenovoDisableWinKey -and (Invoke-Gz $gz 'IsSupportDisableWinKey' $null) -eq 1) {
                    $state.winKey = Invoke-Gz $gz 'GetWinKeyStatus' $null
                    # the value meaning differs between BIOS versions, so flip from the current state and restore it exactly
                    if ($null -ne $state.winKey) { [void](Invoke-Gz $gz 'SetWinKeyStatus' ([int](-not [bool]$state.winKey))); $result.notes += "windows key locked (was $($state.winKey))" }
                }
            } else { $result.notes += 'lenovo WMI not available' }

            # MMCSS games profile
            if (-not (Test-Path $MmcssKey)) { New-Item -Path $MmcssKey -Force | Out-Null }
            $state.mmcss = @()
            foreach ($k in $MmcssValues.Keys) {
                $cur = (Get-ItemProperty -Path $MmcssKey -Name $k -ErrorAction SilentlyContinue).$k
                $state.mmcss += [pscustomobject]@{ Name = $k; Existed = ($null -ne $cur); Value = $cur; Type = $MmcssValues[$k][1] }
                New-ItemProperty -Path $MmcssKey -Name $k -Value $MmcssValues[$k][0] -PropertyType $MmcssValues[$k][1] -Force | Out-Null
            }
            $result.notes += 'game scheduling priority: high'

            # 3. Background services (skip Windows Update if it is installing right now)
            $installing = [bool](Get-Process TiWorker, TrustedInstaller -ErrorAction SilentlyContinue | Where-Object { $_.CPU -gt 0 })
            foreach ($name in $Services) {
                $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
                if (-not $svc -or $svc.Status -ne 'Running') { continue }
                if ($installing -and $UpdateServices -contains $name) { $result.notes += "kept $name (update installing)"; continue }
                try { Stop-Service -Name $name -Force -ErrorAction Stop; $state.services += $name } catch { Log "stop $name failed: $($_.Exception.Message)" }
            }
            $result.notes += "stopped services: $($state.services -join ', ')"

            # 3b. Defender real-time scan paused while gaming; restored at Off
            try {
                $state.defenderRT = -not (Get-MpPreference -ErrorAction Stop).DisableRealtimeMonitoring
                if ($state.defenderRT) { Set-MpPreference -DisableRealtimeMonitoring $true -ErrorAction Stop; $result.notes += 'defender real-time paused' }
            } catch { $state.defenderRT = $false; Log "defender pause failed: $($_.Exception.Message)" }

            # 4. Notifications off now (the user half set ToastEnabled=0)
            Get-Service -Name 'WpnUserService*' -ErrorAction SilentlyContinue | Restart-Service -Force -ErrorAction SilentlyContinue

            $state | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8
        }

        # 5. Free cached RAM (after the apps were closed by the user half)
        $rc = [GmNative]::PurgeStandbyList()
        $result.notes += ('standby purge: ' + $(if ($rc -eq 0) { 'ok' } else { '0x{0:X}' -f $rc }))
    } else {
        if (-not (Test-Path $StateFile)) {
            $result.notes += 'nothing to restore'
        } else {
            $state = Get-Content $StateFile -Raw | ConvertFrom-Json
            [void][GmNative]::PowerSetActiveOverlayScheme([Guid]$state.overlay)
            $result.notes += "power mode restored ($($state.overlay))"
            $gz = Get-GameZone
            if ($gz) {
                # never leave the laptop in Performance after OFF: a saved 3 (or unknown) goes back to Balanced (2)
                $offFan = if ($null -eq $state.fanMode -or [int]$state.fanMode -eq $LenovoPerformance) { 2 } else { [int]$state.fanMode }
                if (Set-FanMode $gz $offFan) { $result.notes += "lenovo mode restored ($offFan, saved $($state.fanMode))" }
                if ($null -ne $state.overdrive) { [void](Invoke-Gz $gz 'SetODStatus' ([int]$state.overdrive)) }
                if ($null -ne $state.winKey) { [void](Invoke-Gz $gz 'SetWinKeyStatus' ([int]$state.winKey)); $result.notes += 'windows key restored' }
            }
            foreach ($m in @($state.mmcss)) {
                if (-not $m) { continue }
                if ($m.Existed) { New-ItemProperty -Path $MmcssKey -Name $m.Name -Value $m.Value -PropertyType $m.Type -Force | Out-Null }
                else { Remove-ItemProperty -Path $MmcssKey -Name $m.Name -ErrorAction SilentlyContinue }
            }
            foreach ($name in @($state.services)) {
                try { Start-Service -Name $name -ErrorAction Stop } catch { Log "start $name failed: $($_.Exception.Message)" }
            }
            $result.notes += "started services: $(@($state.services) -join ', ')"
            if ($state.defenderRT) {
                try { Set-MpPreference -DisableRealtimeMonitoring $false -ErrorAction Stop; $result.notes += 'defender real-time restored' } catch { Log "defender restore failed: $($_.Exception.Message)" }
            }
            if ($state.seelen -and -not (Get-Process -Name 'slu-service' -ErrorAction SilentlyContinue)) {
                Start-ScheduledTask -TaskPath '\Seelen\' -TaskName 'Seelen UI Service' -ErrorAction SilentlyContinue
                $result.notes += 'seelen started'
            }
            Get-Service -Name 'WpnUserService*' -ErrorAction SilentlyContinue | Restart-Service -Force -ErrorAction SilentlyContinue
            Remove-Item $StateFile -Force
        }
    }
} catch {
    $result.ok = $false; $result.notes += "error: $($_.Exception.Message)"; Log "error: $($_.Exception.Message)"
}

Log ($result.notes -join ' | ')
$result | ConvertTo-Json | Set-Content -Path $ResultFile -Encoding UTF8
