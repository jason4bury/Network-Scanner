<p align="center">
  <img src="assets/Network-Scanner.png" alt="Network Scanner icon" width="128">
</p>

# Network Scanner

Every device on your home network, with its name, IP address and hardware address.

![Version](https://img.shields.io/badge/version-v1.07-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Network-Scanner)


## ✨ Features

Network Scanner is a PowerShell/WPF tool that lists every device on your home network (phones, PCs, TVs, the router, smart plugs) with its name, IP address and hardware (MAC) address. It only looks; it never changes anything on a device.

- **Quick scan**: a ping to every address on your network at once, then each device's network name, in a few seconds. Devices that don't answer pings but have been heard from (in Windows' own neighbour table) are listed too, as Quiet.
- **Your names**: give any device a name you'll recognise (Name... or double-click). Names are kept by hardware address, so they stay with the device when its IP address changes. Phones and tablets that use a private Wi-Fi address are pointed out.
- **New devices are marked**, so you can spot something that shouldn't be on your network.
- **Your network at a glance**: this PC's address, the router, and your Wi-Fi name, signal and band.
- Open in browser (routers, NAS boxes, printers), Copy IP, Forget, search (with a Clear button), light and dark looks, Help and an About box.

## 🖼️ Screenshots

![Network Scanner main window](docs/screenshots/main-window.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.

## 📦 Installation

1. Download `Network-Scanner-v1.07.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Network Scanner.cmd** in the unzipped folder. It makes a **Network Scanner** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Network Scanner.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry (if the version lives in a file of its own, add `"VersionFile": "src\\<file>.ps1"` to `build.json`; that file can call it `$script:<Name>Version`), runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Network Scanner v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Network Scanner.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start Network Scanner (the shortcut, the Start menu, or **Network Scanner.cmd**). It scans as it opens; **Scan** looks again.
2. Select a device and press **Name...** (or double-click it) to give it a name you'll recognise.
3. From the second scan on, devices the app hasn't seen before are marked **New**.

## ⚙️ Configuration

**Where settings live:** `%APPDATA%\Network Scanner`, never inside the repo or a release folder.

- `settings.json`: the look and the devices it knows (hardware address, your name for it, when it was first and last seen).
- `Network Scanner.log`: scans and anything that went wrong.

It scans the network this PC is on (the adapter with a router). On a network bigger than 1,024 addresses it scans this PC's own block of 254, so a scan stays quick.

**Demo mode:** start the script with `-Demo` (or set `NETWORK_SCANNER_DEMO=1`) to see a made-up network (192.168.50.x addresses, documentation hardware addresses). It sends nothing at all on the network and doesn't save the made-up devices. The README picture was taken this way. `tools\Test-Demo.ps1` checks it.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).
