<#
  Install-ContextMenu.ps1 - adds a "Game Mode" entry to the desktop right-click menu (current user, no admin).
    Desktop right-click -> Game Mode > Turn ON / Turn OFF / Next wallpaper / Previous wallpaper /
                                       Settings / Open wallpaper folder / Reload wallpapers
  The Windows 11 menu is kept; there the entry sits under "Show more options" (or Shift + right-click).
  -ClassicMenu switches Windows back to the old full menu so it shows at once. -Remove undoes everything.
#>
param([switch]$Remove, [switch]$ClassicMenu)

$Root = Split-Path -Parent $PSScriptRoot
$Exe = Join-Path $Root 'GameMode.exe'
$WallFolder = [Environment]::GetFolderPath('MyVideos')
try { $cfgFile = Join-Path $Root 'config.json'; if (Test-Path $cfgFile) { $wf = (Get-Content $cfgFile -Raw | ConvertFrom-Json).liveWallpaper.folder; if ($wf) { $WallFolder = [Environment]::ExpandEnvironmentVariables($wf) } } } catch { }
$Ico = Join-Path $Root 'assets\gamemode.ico'
$Bg = 'HKCU:\Software\Classes\DesktopBackground\Shell'
$Classic = 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}'

function Add-Verb([string]$path, [string]$label, [string]$command, [string]$icon, [switch]$SeparatorBefore) {
    New-Item -Path $path -Force | Out-Null
    Set-ItemProperty -Path $path -Name MUIVerb -Value $label
    if ($icon) { Set-ItemProperty -Path $path -Name Icon -Value $icon }
    if ($SeparatorBefore) { New-ItemProperty -Path $path -Name CommandFlags -Value 0x20 -PropertyType DWord -Force | Out-Null }
    New-Item -Path "$path\command" -Force | Out-Null
    Set-ItemProperty -Path "$path\command" -Name '(default)' -Value $command
}

foreach ($k in 'GameMode', 'GameModeNextWallpaper', 'GameModePrevWallpaper') { Remove-Item "$Bg\$k" -Recurse -Force -ErrorAction SilentlyContinue }
if ($Remove) {
    Remove-Item $Classic -Recurse -Force -ErrorAction SilentlyContinue
    Write-Output 'Game Mode menu removed (Windows 11 menu restored after Explorer restarts)'
} else {
    # cascading "Game Mode" menu
    $gm = "$Bg\GameMode"
    New-Item -Path $gm -Force | Out-Null
    Set-ItemProperty -Path $gm -Name MUIVerb -Value 'Game Mode'
    Set-ItemProperty -Path $gm -Name Icon -Value $Ico
    Set-ItemProperty -Path $gm -Name SubCommands -Value ''
    Set-ItemProperty -Path $gm -Name Position -Value 'Top'
    $ps = "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$Root\src\Sync-LivelyWallpapers.ps1`""
    Add-Verb "$gm\shell\01on" 'Turn ON' "`"$Exe`" on" $Ico
    Add-Verb "$gm\shell\02off" 'Turn OFF' "`"$Exe`" off" $null
    Add-Verb "$gm\shell\03movie" 'Movie Mode ON / OFF (one monitor only)' "`"$Exe`" movie" $null -SeparatorBefore
    Add-Verb "$gm\shell\03next" 'Next wallpaper' "`"$Exe`" next" $null -SeparatorBefore
    Add-Verb "$gm\shell\04prev" 'Previous wallpaper' "`"$Exe`" prev" $null
    Add-Verb "$gm\shell\05config" 'Settings (config.json)' "notepad.exe `"$Root\config.json`"" $null -SeparatorBefore
    Add-Verb "$gm\shell\06folder" 'Open wallpaper folder' "explorer.exe `"$WallFolder`"" $null
    Add-Verb "$gm\shell\07sync" 'Reload wallpapers (after adding videos)' $ps $null
    if ($ClassicMenu) { New-Item -Path "$Classic\InprocServer32" -Force | Out-Null; Set-ItemProperty -Path "$Classic\InprocServer32" -Name '(default)' -Value '' }
    Write-Output 'Game Mode menu added to the desktop right-click menu'
}

# Explorer reads the classic/Win11 menu switch at start
Stop-Process -Name explorer -Force
Start-Sleep -Seconds 2
if (-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
# a new Explorer means a new desktop window: Seelen must re-attach its live wallpaper (its service reopens it)
Start-Sleep -Seconds 4
if (Get-Process -Name 'seelen-ui' -ErrorAction SilentlyContinue) { Stop-Process -Name 'seelen-ui' -Force }
