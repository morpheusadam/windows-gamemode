<#
  Sync-LivelyWallpapers.ps1 - adds every video in the configured wallpaper folder to the Lively Wallpaper library
  (by absolute path, so nothing is copied) with the configured playback speed, then removes library
  entries whose video was deleted. Run it again after adding or removing videos.
#>
$ErrorActionPreference = 'Stop'
$AppRoot = Split-Path -Parent $PSScriptRoot
$Config = Get-Content (Join-Path $AppRoot 'config.json') -Raw | ConvertFrom-Json
$LiveDir = [Environment]::ExpandEnvironmentVariables($Config.liveWallpaper.folder)
$LivelyExe = [Environment]::ExpandEnvironmentVariables($Config.livelyExe)
$Lib = Join-Path $env:LOCALAPPDATA 'Lively Wallpaper\Library\wallpapers'
$PropsTemplate = Join-Path (Split-Path $LivelyExe) 'Assets\Plugins\Mpv\LivelyProperties.json'
$Speed = if ($Config.liveWallpaper.speed) { [double]$Config.liveWallpaper.speed } else { 1.0 }
$Utf8 = New-Object System.Text.UTF8Encoding($false)
if (-not (Test-Path $PropsTemplate)) { throw "Lively is not installed ($PropsTemplate missing)" }
$ffmpeg = Get-Command ffmpeg -ErrorAction SilentlyContinue

function Get-Slug([string]$n) { $s = ($n.ToLowerInvariant() -replace '[^a-z0-9_-]+', '-').Trim('-'); if (-not $s) { $s = 'video' }; $s }

$keep = @{}; $added = 0
foreach ($v in Get-ChildItem $LiveDir -File | Where-Object { $_.Extension -in '.mp4', '.webm', '.mkv' }) {
    $dir = Join-Path $Lib ("gm-" + (Get-Slug $v.BaseName))
    $keep[(Split-Path $dir -Leaf)] = $true
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null; $added++ }
    $thumb = Join-Path $dir 'thumbnail.jpg'
    if ($ffmpeg -and -not (Test-Path $thumb)) {
        & $ffmpeg.Source -nostdin -y -v error -ss 2 -i $v.FullName -frames:v 1 -vf scale=480:-2 -q:v 4 $thumb 2>$null
    }
    $info = [ordered]@{
        AppVersion = '2.2.1.0'; Title = (Get-Culture).TextInfo.ToTitleCase(($v.BaseName -replace '[-_]+', ' '))
        Thumbnail = $(if (Test-Path $thumb) { 'thumbnail.jpg' } else { $null }); Preview = $null
        Desc = 'Game Mode live wallpapers'; Author = $null; License = $null; Contact = ''
        Type = 7; FileName = $v.FullName; Arguments = ''; IsAbsolutePath = $true; Id = $null; Tags = @('gamemode'); Version = 0
    }
    [IO.File]::WriteAllText((Join-Path $dir 'LivelyInfo.json'), ($info | ConvertTo-Json), $Utf8)
    $props = Get-Content $PropsTemplate -Raw | ConvertFrom-Json
    $props.speed.value = $Speed
    $props.mute.value = $true
    [IO.File]::WriteAllText((Join-Path $dir 'LivelyProperties.json'), ($props | ConvertTo-Json -Depth 5), $Utf8)
}
# entries for deleted videos (only ours)
Get-ChildItem $Lib -Directory -Filter 'gm-*' | Where-Object { -not $keep.ContainsKey($_.Name) } | Remove-Item -Recurse -Force
# per-screen saved settings of our wallpapers: refresh the speed there too
$wpdata = Join-Path $env:LOCALAPPDATA 'Lively Wallpaper\Library\SaveData\wpdata'
Get-ChildItem $wpdata -Directory -Filter 'gm-*' -ErrorAction SilentlyContinue | ForEach-Object {
    Get-ChildItem $_.FullName -Recurse -Filter LivelyProperties.json | ForEach-Object {
        $p = Get-Content $_.FullName -Raw | ConvertFrom-Json; $p.speed.value = $Speed; $p.mute.value = $true
        [IO.File]::WriteAllText($_.FullName, ($p | ConvertTo-Json -Depth 5), $Utf8)
    }
}
Write-Output ("{0} videos in the Lively library ({1} new), speed {2}x" -f $keep.Count, $added, $Speed)
