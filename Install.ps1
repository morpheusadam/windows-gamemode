<#
  Install.ps1 - sets Game Mode up (asks for admin once).
  - copies the admin script to C:\ProgramData\GameMode (locked: only admins can change it)
  - registers scheduled tasks: \GameMode\Elevated-On, \GameMode\Elevated-Off (admin, start on demand)
    and \GameMode\LiveWallpaper-Rotate (normal user: starts Lively at logon, new wallpapers every hour)
  - builds GameMode.exe if missing, creates Start menu + Desktop shortcuts
#>
param([string]$ForUser)

$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-ForUser', "`"$me`""
    exit
}
if (-not $ForUser) { $ForUser = [Security.Principal.WindowsIdentity]::GetCurrent().Name }
$log = Join-Path $Root 'install.log'
Start-Transcript -Path $log -Force | Out-Null

try {
    # 0. personal settings: start from the example the first time
    if (-not (Test-Path (Join-Path $Root 'config.json'))) { Copy-Item (Join-Path $Root 'config.example.json') (Join-Path $Root 'config.json'); Write-Output 'config.json created from config.example.json' }

    # 1. locked copy of the admin script
    $pd = 'C:\ProgramData\GameMode'
    New-Item -ItemType Directory -Force -Path $pd | Out-Null
    Copy-Item (Join-Path $Root 'src\GameMode.Elevated.ps1') $pd -Force
    $acl = New-Object System.Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $inh = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
    $none = [System.Security.AccessControl.PropagationFlags]::None
    foreach ($id in 'BUILTIN\Administrators', 'NT AUTHORITY\SYSTEM') {
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($id, 'FullControl', $inh, $none, 'Allow')))
    }
    $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule('BUILTIN\Users', 'ReadAndExecute', $inh, $none, 'Allow')))
    Set-Acl -Path $pd -AclObject $acl
    Get-ChildItem $pd -File | ForEach-Object { $a = Get-Acl $_.FullName; $a.SetAccessRuleProtection($false, $false); Set-Acl $_.FullName $a }
    Write-Output "admin script -> $pd (locked)"

    # 2. scheduled tasks
    $folder = '\GameMode\'
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
        -ExecutionTimeLimit (New-TimeSpan -Minutes 3) -MultipleInstances IgnoreNew
    $admin = New-ScheduledTaskPrincipal -UserId $ForUser -LogonType Interactive -RunLevel Highest
    foreach ($act in 'On', 'Off') {
        $a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$pd\GameMode.Elevated.ps1`" -Action $act"
        Register-ScheduledTask -TaskPath $folder -TaskName "Elevated-$act" -Action $a -Principal $admin -Settings $settings `
            -Description "Game Mode admin part ($act). Started on demand by GameMode.exe." -Force | Out-Null
    }
    # live wallpapers (Lively): start at logon and pick new ones every hour, as the normal user
    $user = New-ScheduledTaskPrincipal -UserId $ForUser -LogonType Interactive -RunLevel Limited
    $t1 = New-ScheduledTaskTrigger -AtLogOn -User $ForUser; $t1.Delay = 'PT30S'
    $t2 = New-ScheduledTaskTrigger -Once -At ((Get-Date).Date.AddHours((Get-Date).Hour + 1)) -RepetitionInterval (New-TimeSpan -Minutes 60)
    $ra = New-ScheduledTaskAction -Execute (Join-Path $Root 'GameMode.exe') -Argument 'rotate' -WorkingDirectory $Root
    $rs = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
        -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -MultipleInstances IgnoreNew -Priority 7
    Register-ScheduledTask -TaskPath $folder -TaskName 'LiveWallpaper-Rotate' -Action $ra -Trigger $t1, $t2 -Principal $user -Settings $rs `
        -Description 'Starts Lively at logon and puts a new random live wallpaper on the configured screens every hour (skipped in Game Mode).' -Force | Out-Null
    Write-Output 'scheduled tasks registered'

    # 3. launcher + shortcuts
    if (-not (Test-Path (Join-Path $Root 'GameMode.exe'))) { & (Join-Path $Root 'launcher\build.ps1') }
    $ws = New-Object -ComObject WScript.Shell
    $profileDir = (Get-CimInstance Win32_UserProfile | Where-Object { $_.SID -eq (New-Object Security.Principal.NTAccount($ForUser)).Translate([Security.Principal.SecurityIdentifier]).Value }).LocalPath
    $targets = @(
        (Join-Path $profileDir 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Game Mode.lnk'),
        (Join-Path $profileDir 'Desktop\Game Mode.lnk')
    )
    foreach ($lnkPath in $targets) {
        $lnk = $ws.CreateShortcut($lnkPath)
        $lnk.TargetPath = Join-Path $Root 'GameMode.exe'
        $lnk.WorkingDirectory = $Root
        $lnk.IconLocation = (Join-Path $Root 'assets\gamemode.ico') + ',0'
        $lnk.Description = 'Game Mode: click to switch, right-click for ON / OFF'
        $lnk.Save()
    }
    Write-Output 'shortcuts created'
    Write-Output 'DONE'
} catch {
    Write-Output "INSTALL FAILED: $($_.Exception.Message)"
} finally {
    Stop-Transcript | Out-Null
}
