# Windows Game Mode: one-click gaming toggle for Windows 11

A small Windows game mode script and launcher. One click closes background apps, switches the power mode, stops a few services and pauses Defender real-time scanning. A second click puts everything back. It also ships an optional "Movie Mode" (only one monitor stays on) and hourly live wallpaper rotation with Lively Wallpaper.

![License: MIT](https://img.shields.io/badge/license-MIT-green)
![Platform: Windows 11](https://img.shields.io/badge/platform-Windows%2011-blue)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE)
![C#](https://img.shields.io/badge/launcher-C%23-purple)

![icon](assets/gamemode-256.png)

## Features

- **Game Mode ON / OFF** from a small menu, a taskbar jump list or the desktop right-click menu.
- Closes background apps in your session, except an allow-list (core Windows processes, drivers, launchers, browsers, VS Code and its children). Apps listed in `restoreAfterGame` are started again at OFF.
- Closes optional Windows extras: Widgets, Phone Link, Cross-Device, Copilot, Teams, Settings.
- Sets the Windows power mode to Best performance and restores the exact previous mode.
- Optional Lenovo Legion support: switches the Lenovo mode to Performance through the `LENOVO_GAMEZONE_DATA` WMI class and restores it at OFF. Skipped on other hardware.
- Stops background services (Windows Search, SysMain, telemetry, Delivery Optimization, Update Orchestrator, Spooler and others) and starts only those that were running.
- Pauses Defender real-time protection while gaming and restores it at OFF.
- Turns Windows Game Mode on, Game Bar background recording off, notifications off; restores every value exactly.
- Purges the standby memory list.
- **No UAC prompt per click**: the admin half runs from scheduled tasks created once by the installer.
- **Movie Mode** (optional): only one chosen monitor stays on. Can also power off a remote Linux screen over SSH (Moonlight/Apollo setup).
- **Live wallpapers** (optional): picks a random video per screen every hour through [Lively Wallpaper](https://github.com/rocksdanister/lively); Next / Previous actions included.

## Requirements

- Windows 11 (Windows 10 may work, not tested), Windows PowerShell 5.1
- Administrator rights once, for the installer
- .NET Framework 4.x C# compiler (ships with Windows) to build `GameMode.exe`
- Optional: Lively Wallpaper, Seelen UI, a Lenovo Legion laptop

## Installation

```powershell
git clone https://github.com/morpheusadam/windows-gamemode.git
cd windows-gamemode
powershell -ExecutionPolicy Bypass -File .\Install.ps1     # one UAC prompt
```

The installer:

1. Creates `config.json` from `config.example.json` if it does not exist.
2. Copies the admin script to `C:\ProgramData\GameMode` (only admins can change it).
3. Registers the scheduled tasks `\GameMode\Elevated-On`, `\GameMode\Elevated-Off` and `\GameMode\LiveWallpaper-Rotate`.
4. Builds `GameMode.exe` from `launcher\GameModeLauncher.cs` and creates Start menu and Desktop shortcuts.

After you change `src\GameMode.Elevated.ps1`, run the installer again so the locked copy is updated. To add the desktop right-click menu run `powershell -File src\Install-ContextMenu.ps1` (`-ClassicMenu` for the old full menu, `-Remove` to undo). To uninstall run `Uninstall.ps1`.

## Usage

- Click the Game Mode icon: a menu with the current state, Turn ON, Turn OFF, Movie Mode, Next and Previous wallpaper.
- Command line: `GameMode.exe [menu|on|off|toggle|status|next|prev|movie|movie-on|movie-off|rotate]`
- Dry run, closes nothing: `powershell -File src\GameMode.ps1 -Action DryRun`
- A small card in the bottom-right corner shows the result, for example "Freed 4.1 GB RAM, closed 17 apps".

Running ON twice keeps the first saved state, so OFF always returns to the real starting point.

## Configuration

Edit `config.json` (made from `config.example.json`). Process names have no `.exe` and are case-insensitive.

| Key | Meaning |
|---|---|
| `keepProcesses`, `keepPathPrefixes`, `keepNamePattern` | Never closed |
| `protectedRoots`, `protectedCommandLinePattern` | These processes and all their children are never closed |
| `forceCloseCommandLinePattern` | Closed even if protected (empty = off) |
| `alsoCloseWindowsApps` | Extra Windows apps to close |
| `restoreAfterGame` | Apps started again at OFF |
| `movieMode` | `keepMonitor` (3-letter EDID maker code), optional `virtualMonitor` and `remoteScreen` (SSH host, user, key, Moonlight stream host) |
| `liveWallpaper` | Video folder, playback speed, screens (`\\.\DISPLAY1`) |

Logs and state live in `%LOCALAPPDATA%\GameMode\` (user half) and `C:\ProgramData\GameMode\` (admin half).

## How it works

`GameMode.exe` is a small WinForms launcher. It runs `src\GameMode.ps1` (apps, Lively, registry values) as you, and starts the admin half `src\GameMode.Elevated.ps1` (power mode, services, Defender, Lenovo WMI) through a scheduled task that runs with highest privileges. Each half saves what it changed, so OFF can undo it. Movie Mode uses `SetDisplayConfig` without saving to the Windows display database, so a reboot returns the normal layout.

## FAQ / Troubleshooting

**The menu says "admin task missing".** Run `Install.ps1` again; it registers the scheduled tasks.

**An app I need was closed.** Add its process name to `keepProcesses` in `config.json`, or run the dry run first to see the list.

**Movie Mode does nothing or reports an error.** Set `movieMode.keepMonitor` to the 3-letter code of your monitor. Leave `remoteScreen.host` empty if you have no remote screen.

**Is it safe to pause Defender?** It is paused only while Game Mode is on and restored at OFF. If you do not want that, remove the Defender block from `src\GameMode.Elevated.ps1`.

## Contributing

Issues and pull requests are welcome. Please test with the dry run first and keep personal paths and machine names out of the code.

## License

MIT, see [LICENSE](LICENSE).

## Credits

Live wallpapers use [Lively Wallpaper](https://github.com/rocksdanister/lively). Optional dock support for [Seelen UI](https://github.com/eythaann/Seelen-UI).
