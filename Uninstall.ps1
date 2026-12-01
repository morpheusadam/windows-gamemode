<#
  Uninstall.ps1 - turns Game Mode off (restoring everything) and removes its tasks, shortcuts and admin copy.
  Leaves this folder, Lively Wallpaper and the videos (Pictures\Living Canvas) in place.
#>
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    # restore first, as the normal user, so apps come back non-elevated
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'src\GameMode.ps1') -Action Off | Out-Null
    Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`""
    foreach ($p in "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Game Mode.lnk", "$env:USERPROFILE\Desktop\Game Mode.lnk") { Remove-Item $p -ErrorAction SilentlyContinue }
    Write-Output 'Game Mode removed.'
    exit
}
foreach ($t in 'Elevated-On', 'Elevated-Off', 'LiveWallpaper-Rotate') { Unregister-ScheduledTask -TaskPath '\GameMode\' -TaskName $t -Confirm:$false -ErrorAction SilentlyContinue }
Remove-Item 'C:\ProgramData\GameMode' -Recurse -Force -ErrorAction SilentlyContinue
