# Harbor

Native macOS app (Swift Package, macOS 14+): notch island, Dock previews, ⌘Tab switcher, ⌥Tab launcher, clipboard history, Cleaner, Uninstall Apps, Large Files, Keep Awake, lock screen widgets, Touch Bar.

## Build and run
- `./build.sh` builds `build/Harbor.app` (development signing). `HARBOR_ADHOC=1 ./build.sh` for ad-hoc.
- Relaunch: `pkill -x Harbor; open build/Harbor.app`.
- Test helpers: `scripts/dev/README.md` (send commands to the app, capture windows and the Touch Bar).

## Rules
- Every feature has an on/off switch in Settings → General and disappears everywhere when off.
- Public releases: `./scripts/release.sh <version> "<notes>"` (clean tree required); always ad-hoc signed, no team ID.
- Commits use the GitHub noreply address already set in git config. Never put personal emails, chats or private screenshots in the repo or releases.
- Lock screen windows need the SkyLight space at level 400 (`Notch/LockScreen.swift`).
- Touch Bar uses private DFRFoundation calls; the Harbor icon only stays in the Control Strip while Harbor's bar is minimized.
