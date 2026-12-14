<p align="center">
  <img src="assets/Graphics-Driver-Checker.png" alt="Graphics Driver Checker icon" width="128">
</p>

# Graphics Driver Checker

Tells you when a newer driver is out for your Nvidia or Intel graphics.

![Version](https://img.shields.io/badge/version-v1.00-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Graphics-Driver-Checker)

## ✨ Features

Graphics Driver Checker is a PowerShell/WPF tool that tells you when a newer driver is out for the graphics cards in your PC.

- **Finds your graphics cards** and the driver each one has (remote-desktop and basic display adapters are left out).
- **Nvidia: checks for you.** It asks Nvidia's own free driver list (the one the Nvidia app uses) for the newest driver for your exact card and version of Windows, and says whether it's newer. No account or key.
- **Nvidia's own version numbers**: Windows shows a long number such as 32.0.15.9147; the app shows Nvidia's 591.47 beside it, so you can compare with Nvidia's website.
- **Download it, What's new**: open the newer driver or Nvidia's page about it in your browser. Nothing is downloaded or installed by the app itself.
- **Don't remind me about a version** you don't want, until an even newer one comes out.
- **Intel and AMD**: they don't let apps look up their drivers, so the app shows the version you have and opens the right driver page (Intel Arc, Intel 11th-14th Gen graphics, or Intel's and AMD's own driver finders).
- **Check when Windows starts**: checks quietly and only opens when there's a newer driver.
- **Light or dark**: Light, Dark or the same as Windows.

## 🖼️ Screenshots

![Graphics Driver Checker, light look](docs/screenshots/main-window.png)

![Graphics Driver Checker, dark look](docs/screenshots/dark.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- An internet connection to check Nvidia drivers.

## 📦 Installation

1. Download `Graphics-Driver-Checker-v1.00.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Graphics Driver Checker.cmd** in the unzipped folder. It makes a **Graphics Driver Checker** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Graphics Driver Checker.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry (if the version lives in a file of its own, add `"VersionFile": "src\\<file>.ps1"` to `build.json`; that file can call it `$script:<Name>Version`), runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Graphics Driver Checker v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Graphics Driver Checker.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start Graphics Driver Checker (the shortcut, the Start menu, or **Graphics Driver Checker.cmd**). It checks straight away.
2. A card with an amber bar has a newer driver: press **Download it** to get it in your browser, or **What's new** to read about it. Green means up to date.
3. For Intel and AMD cards, press the button to open the maker's driver page and compare its version with yours.
4. **Check now** (or **F5**) checks again; **F1** opens Help.

## ⚙️ Configuration

At the bottom of the window: **Check when Windows starts** (a shortcut in your Startup folder that checks quietly and only opens the window when there's a newer driver you haven't skipped; untick it to take it away, no admin needed) and **Look**.

**Where settings live:** `%APPDATA%\Graphics Driver Checker\` holds `settings.json` (the look, when it last checked and the versions you said not to be reminded about) and a log. It stays on your PC and is never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it.

**What's sent where:** only your Nvidia card's ID and your Windows version, to Nvidia, to look up its driver. Nothing is sent for Intel or AMD cards.

This app isn't made by or linked with Nvidia, Intel or AMD.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).
