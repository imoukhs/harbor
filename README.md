<p align="center">
  <img src="docs/icon.png" width="128" alt="Harbor icon">
</p>

<h1 align="center">Harbor</h1>

<p align="center">
  <b>One home for the Mac upgrades you actually use.</b><br>
  A notch island with your calendar, Dock window previews, a ⌘Tab window switcher, a Launchpad-style launcher, a Mac cleaner and a Touch Bar, all in one small native app.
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
| **Calendars** (optional) | Your events and Join buttons in the notch |

---

## What's inside

### 🏝 Notch island
<img src="docs/screenshots/notch.png" width="600" alt="Notch island">

- Hover the notch for now playing, the calendar, battery, a file shelf, clipboard history, a timer, **quick controls**, your **local dev servers** and **live CPU, memory and network** with the busiest apps.
- The **grid button** shows every page as a tile. Tap **Edit** to choose which pages sit in the tab row and drag them into your order.

<img src="docs/screenshots/notch-pages.png" width="640" alt="All notch pages as tiles">

- **Controls:** Dark Mode, Night Shift, mic mute, connect AirPods, hide desktop icons, show hidden files, lock and screen off. Right-click any of them to **pin it to Home**, next to the battery.

<img src="docs/screenshots/notch-controls.png" width="640" alt="Controls page">

- **Ports:** every local server you started (Next.js, Vite, Expo, Django, Postgres…), with its project folder. Click a port to open it in the browser, or stop the server.
- **Screenshots go to the shelf:** take one and the notch opens with it, ready to drag into a chat or email.
- Shows whatever is actually playing: if a YouTube video and a Spotify song are both open, the one making sound wins.
- Music and video from **Spotify, Apple Music, YouTube, Netflix, Crunchyroll, Twitch, SoundCloud** and more. Browser tabs in **Arc, Dia, Chrome, Safari, Brave and Edge** are detected, with the platform shown as a badge and artwork when available.
- **Synced lyrics** for Spotify and Apple Music, in their own tab or as a single line under the closed notch.
- Hides itself when you watch something in full screen.
- **Lock screen widgets** under the clock: now playing with play, pause and skip, weather, battery, and AirPods or Bluetooth battery.
- A cup button for **Keep Awake** (right-click it to choose how long).

### 📅 Calendar
<img src="docs/screenshots/calendar.png" width="640" alt="Calendar tab in the notch">

- A **Calendar tab** in the notch: the next 7 days, each day's events, and how long until each one starts.
- A green **Join** button for **Google Meet, Zoom, Teams, Webex and FaceTime** links.
- The notch **opens a minute before a call** with a Join link, and the closed notch counts down to it.
- Works with every calendar in the Calendar app: iCloud, **Google**, Outlook and Exchange. Add Google from Harbor's Settings → Notch → Calendar (it opens Internet Accounts for you).

### ☕️ Keep Awake
<img src="docs/screenshots/keep-awake.png" width="640" alt="Keep Awake">

- Stops your Mac from sleeping (like `caffeinate`) for 15 minutes up to 5 hours, or until you turn it off.
- A ring shows the time left; add 30 minutes with one click. Stops by itself when the battery gets low.
- In Settings → General, the menu bar icon, the notch and the Touch Bar.

### 🎛 Touch Bar
<img src="docs/screenshots/touchbar.png" width="560" alt="Harbor on the Touch Bar">

For MacBook Pros with a Touch Bar (2016–2022). Tap the Harbor icon in the Control Strip to open Harbor's bar over any app:
- the song or video that's playing, tinted with its artwork, with back, play/pause and next
- Keep Awake with 1h, 2h and ∞
- live CPU and memory rings
- clipboard, launcher and notch shortcuts
- a **Join** button when a meeting is starting
- long song and video titles scroll so you can read them

Tap × to go back to your usual Touch Bar. Each part can be switched off in Settings.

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
- **Clipboard history** on **⌥⌘V**: text, links, images and files you copied. Search, pin, and paste straight back into the app you were in. Copies from password managers are never kept.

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

### 🗑 Uninstall Apps and Large Files
- **Uninstall Apps** lists your apps with their size and when you last opened them. Filter by unused, large or running, and sort by size or least used. Harbor finds the settings, caches and data each app left in your Library and moves everything to the Trash.
- **Large Files** finds files over 50 MB in your home folder and identical copies of the same file, with filters by kind and by how long since you opened them. **Delete All Duplicates** keeps the oldest copy of each file and moves the rest to the Trash in one click.

### ⚙️ Settings for everything
<img src="docs/screenshots/settings-general.png" width="820" alt="Settings: switch any feature on or off">

Every feature has an on/off switch in General, and switched-off features disappear from the sidebar, Home and menus. Everything can be tuned too: hover delays, preview sizes, switcher columns, launcher grid, glass style, excluded apps and more.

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
