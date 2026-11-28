# Halo

A notch app for macOS 26+, written in SwiftUI with Liquid Glass. Hover over the notch and it opens. Move the mouse away and it closes.

## Tabs

| Tab | What it does |
| --- | --- |
| Now Playing | Music and Spotify. Seek by dragging the bar, ±15 s, shuffle, repeat, volume, favorite (Music). The background takes its colors from the cover. |
| System | CPU, GPU, memory with live graphs, battery (health, cycles, watts), network, free disk, temperature, and the heaviest apps with a quit button (⌥ to force quit). |
| Controls | Wi‑Fi, Bluetooth, Dark Mode, Keep Awake, desktop icons, hidden files, Dock, menu bar, mic mute, volume, brightness, speaker and microphone pickers, color picker, lock. |
| Capture | Screenshots (area, window, screen, timer, clipboard). Full-screen recording with countdown, mic, clicks and cursor, plus area/window recording through the system toolbar. |
| Today | Date, weather (Open-Meteo), prayer times calculated on the Mac (Egyptian method by default), and events. |
| Shelf | Drop files on the notch, drag them out anywhere, AirDrop them. Convert from the ✨ button: JPG/PNG/HEIC/WebP, 50% size, 720p or HEVC video compression, audio extraction, ZIP. |
| Clipboard | Copied text history (password-manager entries are skipped). |
| Focus | Focus timer shown on the closed notch, Do Not Disturb while focusing (via two Shortcuts), and stats for today and the week. |
| Notes | A quick scratchpad. |

The closed notch shows live activity: the playing song, the timer, charging, recording, and a volume/brightness HUD. It glows in an app's color when a new badge shows up in the Dock (needs Accessibility).

Cards that drop out of the notch on their own:
- AirPods and headphones when they connect, with battery for each earbud and the case
- A meeting 5 minutes before it starts, with a Join button for Zoom / Meet / Teams
- Prayer time
- The color picker: a magnifier showing the pixel under the cursor, its color and code, updating live

## Shortcuts

- `⌃⌥Space`: open or close the notch
- `⌃⌥R`: start or stop a screen recording
- `⌃⌥C`: live color picker (click to pick, Esc to cancel)
- `Esc`: close

## Build

```bash
./scripts/build-app.sh --run
```

This produces `build/Halo.app`, signed locally. Every new build asks for the permissions again (Bluetooth, Calendar, Automation, Screen Recording), because the signature changes.

Open a tab or a demo card from the terminal (for development):

```bash
./scripts/notch.sh system
./scripts/notch.sh demo-device   # demo-meeting, demo-prayer, demo-hud, demo-notice
```

## Focus and Do Not Disturb

macOS has no public API for Focus, so Halo runs two shortcuts you create once in the Shortcuts app:
- `Halo Focus On`: Set Focus › Do Not Disturb › On
- `Halo Focus Off`: Set Focus › Do Not Disturb › Off

## Styles

From the `…` menu: Aurora (saturated, the default), Liquid Glass, Midnight.
