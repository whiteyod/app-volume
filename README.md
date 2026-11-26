<p align="center">
  <img src="docs/icon.png" width="128" alt="App Volume icon">
</p>

<h1 align="center">App Volume</h1>

<p align="center">
  Per-app volume control for macOS, right in your menu bar.<br>
  Turn down Chrome, mute Slack, keep Spotify loud — no drivers, no setup.
</p>

<p align="center">
  <a href="../../releases/latest"><b>⬇︎ Download the latest DMG</b></a>
</p>

<p align="center">
  <img src="docs/screenshot.png" width="370" alt="App Volume menu bar panel with per-app sliders for Firefox and Spotify">
</p>

---

## Features

- 🎚 **A volume slider for every app that's playing audio**, plus your main output volume
- 🔇 **One-click mute** per app
- 🧠 **Remembers your levels** and re-applies them the next time an app plays sound
- 🌐 **Browser-aware** — audio from Chrome/Safari/Electron helper processes is grouped under the app you know
- 🎧 **Follows your output device** — switch to headphones or AirPods and your levels come with you
- 🪶 **Tiny and native** — ~2 MB, SwiftUI, no kernel extensions or audio drivers to install
- 🔒 **Private** — audio is processed locally and never leaves your Mac

## Install

1. Download **`app-volume-x.y.z.dmg`** from [Releases](../../releases/latest).
2. Open it and drag **App Volume** into **Applications**.
3. Launch App Volume — a slider icon appears in the menu bar.

### First launch: "App Volume can't be opened"

App Volume is free and isn't signed with a paid Apple Developer certificate, so macOS asks you to confirm once:

1. Try to open App Volume, then click **Done** on the warning.
2. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to App Volume.
3. Confirm with your password or Touch ID.

<details>
<summary>Terminal alternative</summary>

```bash
xattr -dr com.apple.quarantine "/Applications/App Volume.app"
```
</details>

### Audio permission

The first time you turn an app's volume below 100%, macOS asks to let App Volume record system audio. Click **Allow**.
This is how per-app volume works on macOS (see below). If you clicked Don't Allow, enable App Volume in
**System Settings → Privacy & Security → Screen & System Audio Recording**.

**Start at login:** System Settings → General → Login Items → add App Volume.

## Requirements

- macOS 14.4 Sonoma or later (developed and tested on macOS 26)
- Apple Silicon or Intel

## How it works

macOS has no built-in per-app volume. App Volume uses Core Audio **process taps** (added in macOS 14.2):

1. When you lower an app below 100%, App Volume creates a tap on that app's audio processes. The tap silences the app's original output.
2. The tapped audio is mixed into a private aggregate device, scaled by your volume, and played on your current output device.
3. At 100%, the tap is removed and the app plays completely untouched.

### Why is there a purple dot in my menu bar?

That's macOS's privacy indicator for system audio capture. It shows whenever an app captures audio, and apps can't hide it, which is good.
App Volume keeps it to a minimum: a tap only runs **while an app you've turned down is actually playing**, and is released after about 8 seconds of silence.
Apps at 100% are never captured.

## Build from source

Requires Xcode (or the Command Line Tools) with Swift 5.9+.

```bash
git clone https://github.com/whiteyod/app-volume.git
cd app-volume
./build.sh --install        # universal build → /Applications, then launch
./scripts/make-dmg.sh       # → build/app-volume-<version>.dmg
```

| File | What it does |
| --- | --- |
| `Sources/AppTap.swift` | Process tap + aggregate device + real-time gain |
| `Sources/VolumeModel.swift` | Finds apps playing audio, manages taps, saves settings |
| `Sources/CoreAudioUtils.swift` | Core Audio helpers, maps helper processes to their app |
| `Sources/AppVolumeApp.swift` | Menu bar UI |
| `scripts/make-icon.swift` | Renders the app icon |

### Releasing

Push a tag and GitHub Actions builds the DMG and publishes a release:

```bash
git tag v1.0.0 && git push origin v1.0.0
```

To ship a **signed and notarized** build without the "can't be opened" warning, you need an Apple Developer account ($99/year). Then add these repository secrets:
`DEVELOPER_ID_P12` (base64 .p12), `DEVELOPER_ID_P12_PASSWORD`, `SIGN_IDENTITY`, `APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_PASSWORD`.
Without them, the workflow publishes an ad-hoc signed DMG.

## Known limitations

- When a turned-down app starts playing, the first fraction of a second can play at full volume while the tap starts.
- Volume range is 0–100% (no boost yet).
- Some apps keep an audio stream open while silent. The purple indicator then stays on until that stream closes.

## License

[MIT](LICENSE)
