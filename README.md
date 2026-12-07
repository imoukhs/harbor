<p align="center">
  <img src="docs/icon.png" width="128" alt="Harbor icon">
</p>

<h1 align="center">Harbor</h1>

<p align="center">
  <b>One home for the Mac upgrades you actually use.</b><br>
  A notch island, Dock window previews, a ⌘Tab window switcher, a Launchpad-style launcher and a Mac cleaner, all in one small native app.
</p>

<p align="center">
  <a href="https://github.com/imoukhs/harbor/releases/latest"><img src="https://img.shields.io/github/v/release/imoukhs/harbor?label=download&color=2b6de8" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-native-orange" alt="Swift">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license"></a>
</p>

<p align="center">
  <img src="docs/screenshots/home.png" width="820" alt="Harbor's home window">
</p>

---

## Install

### Download (drag to Applications)

1. Download **[Harbor.dmg](https://github.com/imoukhs/harbor/releases/latest/download/Harbor.dmg)**.
2. Open it and drag **Harbor** into **Applications**.
3. Open Harbor from Applications. A sailboat ⛵ appears in your menu bar.

<img src="docs/screenshots/install-dmg.png" width="560" alt="Drag Harbor into Applications">

> **"Apple could not verify Harbor…"**
> Harbor isn't notarized by Apple yet, so the first time you open it macOS may block it.
> Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. You only do this once.

### One-line install (Terminal)

```bash
curl -fsSL https://raw.githubusercontent.com/imoukhs/harbor/main/install.sh | bash
```

This downloads the latest release into Applications and opens it, without the Gatekeeper prompt.

### Updates

Harbor checks GitHub for new versions once a day. When one is out, a banner appears on the Home page. Click **Update Now** and Harbor downloads it, replaces itself and reopens. You can also use **Check for Updates…** in the menu bar icon, or turn automatic checks off on the About page.

### Permissions

On first launch, allow these in **System Settings → Privacy & Security**. Harbor's Permissions page has buttons that take you there.

| Permission | Used for |
| --- | --- |
| **Accessibility** | Dock previews, the window switcher, focusing and moving windows, reading browser tabs |
| **Screen Recording** | Live window thumbnails in the switcher and Dock previews |
| **Automation** (asked per app) | Reading what's playing in Spotify, Music and your browser |
| **Full Disk Access** (optional) | Measuring and emptying the Trash in the cleaner |

---

## What's inside

### 🏝 Notch island
<img src="docs/screenshots/notch.png" width="600" alt="Notch island">

- Hover the notch for now playing, the calendar, battery, a file shelf, clipboard history and a timer.
- Music and video from **Spotify, Apple Music, YouTube, Netflix, Crunchyroll, Twitch, SoundCloud** and more. Browser tabs in **Arc, Dia, Chrome, Safari, Brave and Edge** are detected, with the platform shown as a badge and artwork when available.
- **Synced lyrics** for Spotify and Apple Music, in their own tab or as a single line under the closed notch.
- Hides itself when you watch something in full screen.
- Lock screen widgets for now playing and battery.

### 🪟 Dock previews
Hover an app in the Dock to see live previews of its windows. Click one to jump to it, or close and minimize from the preview. Windows on other desktops are included.

### ⌘ Window switcher
- Replaces ⌘Tab with large live window cards, including windows on other desktops.
- Type to search, press `` ` `` to switch filters (This Desktop, Other Desktops, Minimized), and press ⌫ to close a window.
- Expand and minimize buttons on every card.

### 🚀 Launcher
<img src="docs/screenshots/launcher.png" width="820" alt="Launcher">

- A full-screen app grid on **⌥Tab**, **⌥⌘L** or a hot corner.
- Search, category filters, folders, drag to rearrange, and swipe between pages.

### ✨ Cleaner
<img src="docs/screenshots/cleaner.png" width="820" alt="Cleaner">

- Finds space you can safely reclaim:
  - app caches
  - logs
  - developer caches (npm, uv, pip, Gradle, Bun, pnpm, Yarn)
  - Xcode build data
  - old installers in Downloads
  - the Trash
- Shows exactly what it found and how big it is before anything is removed. Expand a row to see each item, or reveal it in Finder.
- Caches of apps that are open are skipped. Installers go to the Trash, so you can get them back.
- Schedule a check **daily, weekly or monthly**. Harbor sends a reminder, or cleans caches and logs automatically if you turn that on. Installers and the Trash are never touched automatically.

### ⚙️ Settings for everything
<img src="docs/screenshots/settings-notch.png" width="820" alt="Settings">

Every feature can be switched off or tuned: hover delays, preview sizes, switcher columns, launcher grid, glass style, excluded apps and more.

---

## Build from source

Requires macOS 14+ and Xcode 16+ (or the Swift 6 toolchain).

```bash
git clone https://github.com/imoukhs/harbor.git
cd harbor
./build.sh            # builds build/Harbor.app
open build/Harbor.app
```

`build.sh` signs with your Apple Development certificate if you have one (so macOS keeps your permissions between builds), and otherwise signs ad-hoc.

```bash
./scripts/make-dmg.sh   # builds build/Harbor.dmg
```

### Publishing a release (maintainers)

```bash
./scripts/release.sh 1.1.0 "What changed in this version"
```

This bumps the version, builds the app, packages `Harbor.dmg` and `Harbor.zip`, tags the release, pushes it and creates the GitHub release. Everyone's Harbor picks it up through the built-in updater.

### Project layout

```
Sources/Harbor/
  App/        main window, home, settings, updater
  Notch/      notch island, media and lyrics, lock screen
  Dock/       Dock previews, window list, ⌘Tab switcher
  Launcher/   app grid, folders, search
  Cleaner/    scanner, cleaner window, schedule
  Shared/     panels, Liquid Glass, settings, input helpers
scripts/      DMG and release tooling
```

---

## Notes

- Harbor is a single native Swift app with no third-party dependencies, no analytics and no network access except:
  - lyrics from [LRCLIB](https://lrclib.net)
  - artwork for videos playing in your browser
  - the update check against GitHub Releases
- Showing the island on the lock screen uses a private macOS window-server API. It may stop working in a future macOS release.
- Inspired by some great Mac apps and their ideas: [Atoll](https://github.com/Ebullioscopic/Atoll), [DockDoor](https://github.com/ejbills/DockDoor), LaunchOS, [Mole](https://github.com/tw93/Mole) and Vorssaint. Harbor's code is its own.

## License

[MIT](LICENSE)
