# Builds ..\GameMode.exe from GameModeLauncher.cs with the C# compiler that ships with Windows (.NET Framework 4.x).
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { throw "csc.exe not found: $csc" }
$out = Join-Path $root 'GameMode.exe'
& $csc /nologo /codepage:65001 /target:winexe /optimize+ /platform:anycpu "/out:$out" "/win32icon:$(Join-Path $root 'assets\gamemode.ico')" `
    /r:System.Windows.Forms.dll /r:System.Drawing.dll (Join-Path $PSScriptRoot 'GameModeLauncher.cs')
if ($LASTEXITCODE -ne 0) { throw "build failed ($LASTEXITCODE)" }
Write-Output "built $out"
