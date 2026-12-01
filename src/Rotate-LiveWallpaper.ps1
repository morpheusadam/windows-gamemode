<#
  Rotate-LiveWallpaper.ps1 - puts a different random live wallpaper on each configured screen
  through Lively Wallpaper's command line. Runs hourly (task \GameMode\LiveWallpaper-Rotate) and from
  the Next / Previous wallpaper menu items. Does nothing while Game Mode is on.
    -Previous      go back to the wallpapers shown before the last change
    -DelaySeconds  wait first (used right after Game Mode turns off, while Lively starts)
#>
param([switch]$Previous, [int]$DelaySeconds = 0)

$AppRoot = Split-Path -Parent $PSScriptRoot
$DataDir = Join-Path $env:LOCALAPPDATA 'GameMode'
$LogFile = Join-Path $DataDir 'wallpaper.log'
$HistFile = Join-Path $DataDir 'wallpaper-history.json'
New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
function Log([string]$m) { Add-Content -Path $LogFile -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $m) -Encoding UTF8 }

if ($DelaySeconds -gt 0) { Start-Sleep -Seconds $DelaySeconds }
if (Test-Path (Join-Path $DataDir 'state.json')) { exit 0 }   # Game Mode is on
if (Test-Path (Join-Path $DataDir 'movie-state.json')) { exit 0 }   # Movie Mode is on: screens are detached

$Config = Get-Content (Join-Path $AppRoot 'config.json') -Raw | ConvertFrom-Json
$Lively = [Environment]::ExpandEnvironmentVariables($Config.livelyExe)
if (-not (Test-Path $Lively)) { Log 'Lively not installed'; exit 1 }
$Lib = Join-Path $env:LOCALAPPDATA 'Lively Wallpaper\Library\wallpapers'
$pool = @(Get-ChildItem $Lib -Directory -Filter 'gm-*' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)
if ($pool.Count -eq 0) { Log 'no wallpapers in the Lively library - run Sync-LivelyWallpapers.ps1'; exit 1 }

if (-not (Get-Process -Name 'Lively' -ErrorAction SilentlyContinue)) {
    Remove-Item Env:ELECTRON_RUN_AS_NODE -ErrorAction SilentlyContinue
    Start-Process -FilePath $Lively
    Start-Sleep -Seconds 8
    & $Lively app --showApp=false | Out-Null    # Lively always opens its window on start; close it (tray only)
}

# Lively numbers screens 1..n in the order Windows lists them
Add-Type -AssemblyName System.Windows.Forms
$screens = @([System.Windows.Forms.Screen]::AllScreens | ForEach-Object { $_.DeviceName })
$targets = @($Config.liveWallpaper.monitors)

$hist = @()
# PowerShell 5.1 returns a JSON array as one object; the ForEach unrolls it into items
if (Test-Path $HistFile) { try { $hist = @((Get-Content $HistFile -Raw | ConvertFrom-Json) | ForEach-Object { $_ }) } catch { $hist = @() } }
$current = if ($hist.Count) { $hist[-1] } else { $null }

$picked = [ordered]@{}
if ($Previous) {
    if ($hist.Count -lt 2) { Log 'no previous wallpapers'; exit 0 }
    $prev = $hist[-2]; $prev.PSObject.Properties | ForEach-Object { $picked[$_.Name] = $_.Value }
    $hist = @($hist[0..($hist.Count - 2)])
} else {
    $used = @()
    foreach ($dev in $screens) {
        if ($targets -notcontains $dev) { continue }
        $last = if ($current) { $current.$dev } else { $null }
        $choices = @($pool | Where-Object { $_ -ne $last -and $used -notcontains $_ })
        if ($choices.Count -eq 0) { $choices = $pool }
        $pick = $choices | Get-Random
        $used += $pick; $picked[$dev] = $pick
    }
    $hist = @($hist) + @([pscustomobject]$picked)
    if ($hist.Count -gt 20) { $hist = @($hist[-20..-1]) }
}

for ($i = 0; $i -lt $screens.Count; $i++) {
    $dev = $screens[$i]; $idx = $i + 1
    if ($targets -notcontains $dev) {
        & $Lively closewp --monitor $idx | Out-Null    # e.g. a remote virtual screen keeps its picture wallpaper
        continue
    }
    $wp = $picked[$dev]
    if (-not $wp -or -not (Test-Path $wp)) { continue }
    # Lively keeps per-screen settings in SaveData\wpdata\<wallpaper>\<screen>; seed it with our speed/mute
    $saved = Join-Path $env:LOCALAPPDATA ("Lively Wallpaper\Library\SaveData\wpdata\{0}\{1}" -f (Split-Path $wp -Leaf), $idx)
    New-Item -ItemType Directory -Force -Path $saved | Out-Null
    Copy-Item (Join-Path $wp 'LivelyProperties.json') (Join-Path $saved 'LivelyProperties.json') -Force
    & $Lively setwp --file "$wp" --monitor $idx | Out-Null
    Log ("{0} (#{1}) -> {2}" -f $dev, $idx, (Split-Path $wp -Leaf))
}
ConvertTo-Json -InputObject @($hist) -Depth 4 | Set-Content -Path $HistFile -Encoding UTF8
