# Dev helpers

Build them once:

    swiftc -o /tmp/harbor-post scripts/dev/post.swift
    swiftc -o /tmp/harbor-wid scripts/dev/window-id.swift

- `harbor-post <command>` sends a command to the running app (see the `local.harbor.command` handler in `App/HarborApp.swift`): `launcher`, `clipboard`, `keep-awake`, `notch:<tab>`, `settings:<pane>`, `lock-preview`, `timer:<minutes>` (starts the timer; `timer:0` stops it), `touchbar`, `touchbar-close`, `touchbar-dismiss`, `menu-panel` (opens the menu bar panel), `snapshot-panel:<tab>:<path>`, `snapshot-notch:<tab|pages|edit>:<path>` (the open notch, drawn offscreen), `dump-toggles` (~/Library/Logs/Harbor-toggles.txt), `toggle-mic`, `toggle-nightshift`, `snapshot-toggles:<path>`, `dump-ports` (~/Library/Logs/Harbor-ports.txt), `kill-port-pid:<pid>` (the Stop button), `fake-screenshot:<path>` (acts as if that file was just captured), `demo-title:<text>` (shows a sample title for 15 s, to check scrolling), `dump-media` (browser tabs, permissions; ~/Library/Logs/Harbor-media.txt), `dump-calendar` (access and accounts; ~/Library/Logs/Harbor-calendar.txt), `snapshot-calendar:<path.png>` (draws the notch Calendar tab offscreen; a path ending in `-demo.png` uses sample events), `dump-leftovers:<bundle id>`.
- `harbor-wid` prints the main window's id, for `screencapture -x -o -l <id> out.png`.
- `screencapture -b -x out.png` captures the Touch Bar.
