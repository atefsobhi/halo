<p align="center">
  <img src="docs/images/icon.png" width="160" alt="Halo icon">
</p>

<h1 align="center">Halo</h1>

<p align="center">
  <b>Your MacBook's notch, turned into a control center.</b><br>
  Music, system stats, quick switches, screenshots and recording, a color picker, daily prayers, a file shelf and more, all one hover away.
</p>

<p align="center">
  <a href="https://github.com/youssef-mohamed07/halo/releases/latest"><b>⬇︎ Download for Mac</b></a>
  &nbsp;·&nbsp; Free &amp; open source (MIT)
  &nbsp;·&nbsp; macOS 26 Tahoe or later · Apple Silicon
</p>

<p align="center">
  <img src="docs/images/home.png" alt="Halo open on the Now Playing tab">
</p>

---

## Why Halo

The notch is the most visible part of a MacBook's screen, and it does nothing. Meanwhile, the small things you do all day are scattered:

- Changing the song means switching to Spotify or Music.
- Seeing what's slowing the Mac down means opening Activity Monitor.
- Switching to your AirPods, turning on Dark Mode or hiding desktop icons means a trip through System Settings.
- Screenshots, recordings, a color picker, a clipboard history, a focus timer: each is usually another app, often a paid one, living in an already crowded menu bar.

Halo puts all of it in the notch. Move the mouse to the top of the screen and it opens; move away and it closes. When something happens (a song plays, AirPods connect, a meeting is about to start, a new message arrives), the notch shows it on its own.

It's native SwiftUI with Liquid Glass, it runs entirely on your Mac, and it's free.

## Features

### 🎵 Now Playing
Apple Music and Spotify, with the cover's colors painted across the notch. Drag the bar to seek (hover to preview the time), jump ±15 seconds, change speed from 0.5× to 2×, shuffle, repeat, set the volume, and switch speakers or AirPods right from the player. Set a **sleep timer** (15–90 minutes or end of the current track), copy the song info or album, favorite the song (Music), and open the full details panel for album, audio quality, lyrics and what's next. While a song plays, the closed notch shows the cover and a little equalizer.

Keyboard: `Space` play/pause, `←`/`→` seek 15s (`⇧` for 30s), `↑`/`↓` volume, `M` mute, while Now Playing is open.

### 📊 System
Live CPU, GPU and memory with graphs, battery health, cycles and watts, network speed, free disk, temperature, and the apps using the most CPU or RAM, with a quit button (hold ⌥ to force quit). Activity Monitor without opening Activity Monitor.

<img src="docs/images/system.png" alt="System tab">

### 🎛️ Controls
Wi‑Fi, Bluetooth, Dark Mode, Keep Awake, desktop icons, hidden files, auto-hide Dock, auto-hide menu bar and mic mute, all as one-click tiles. Volume and brightness sliders, **switch your speaker or microphone** in one click (AirPods, external mic…), a live **mic level meter** to check you're heard before a call, the color picker, and lock screen.

<img src="docs/images/controls.png" alt="Controls tab">

### 📸 Capture
Screenshots of an area, a window or the whole screen, with a timer, clipboard-only mode and window shadow on/off. Full-screen **recording** with a 3·2·1 countdown, microphone, visible clicks and cursor, and a timer in the notch while it records (`⌃⌥R` to start and stop). Area and window recording use the system toolbar. Your last capture waits in the notch, ready to drag into any app.

<img src="docs/images/capture.png" alt="Capture tab">

### 🎨 Live color picker
Press `⌃⌥C`. As you move over the screen, the notch shows a magnifier of the pixels under the cursor with the color and its code, updating live. Click to pick: the HEX is copied, and you can copy it again as RGB, HSL or SwiftUI. Your last colors are kept.

<img src="docs/images/color-picker.png" alt="Color picker">

### ☀️ Today, and daily prayers for your faith
The date, the weather and your next events. For daily prayers, Halo **doesn't assume anything about you**: the first time you open Today, it asks what to show, and you can change it anytime from the `…` menu.

<img src="docs/images/today-choose.png" alt="Choosing what Today shows">

- **Islam:** the five prayer times calculated on your Mac (Egyptian Authority by default, 6 methods to choose from), the Hijri date, a countdown to Ramadan and the Eids, imsak and iftar times during Ramadan, and an ayah of the day.
- **Christianity:** the hours of the Coptic **Agpeya** (Prime follows sunrise and Vespers follows sunset), the Coptic date, the current fast with its day number (Nativity Fast, Great Lent, Apostles' Fast…), the next feast with a countdown (Christmas, Easter calculated every year, Theophany…), and a verse of the day in Arabic or English.
- **None:** sunrise, sunset and a world clock.

An alert drops out of the notch at each prayer time (except midnight). You can turn alerts off.

<img src="docs/images/today-faiths.png" alt="Today with Islam, Christianity and None">

### 🗂️ Shelf
Drag any file onto the notch to keep it handy, then drag it out into any app or AirDrop it. The ✨ button converts files right there: images to JPG, PNG, HEIC or WebP, or down to 50% size; videos compressed to 720p or HEVC; audio extracted to M4A; anything zipped.

<img src="docs/images/shelf.png" alt="Shelf tab">

### ⏱️ Focus
A focus timer that shows on the closed notch, turns on Do Not Disturb while you focus (see [setup](#focus-and-do-not-disturb)), and keeps your minutes for today and the week.

<img src="docs/images/timer.png" alt="Focus tab">

### 📋 Clipboard and 📝 Notes
A history of the text you copy (password-manager entries are skipped), and a scratchpad that's always one hover away.

### 🔔 Cards that come to you
Without you opening anything, the notch drops down to tell you:
- **AirPods or headphones connected**, with the battery of each earbud and the case
- **A meeting in 5 minutes**, with a **Join** button for Zoom, Google Meet, Teams or Webex
- **Prayer time**, for the faith you chose, in English and Arabic

Click anywhere outside a card (or outside the open notch) and it closes right away.

<img src="docs/images/cards.png" alt="AirPods, meeting and prayer cards">

### ✨ The closed notch is alive too
It shows the song playing, a volume and brightness HUD, the focus timer, charging, recording, and it **glows in an app's color when that app gets a new notification** (for example, green for Messages).

<img src="docs/images/live-activities.png" alt="Live activities on the closed notch">

## Install

1. Download **Halo.zip** from the [latest release](https://github.com/youssef-mohamed07/halo/releases/latest) and unzip it.
2. Drag **Halo.app** into your **Applications** folder.
3. Open it. Because Halo is free and not notarized by Apple, macOS will block it the first time:
   - Open **System Settings › Privacy & Security**, scroll down, and click **Open Anyway** next to Halo.
   - Or, in Terminal:
     ```bash
     xattr -dr com.apple.quarantine /Applications/Halo.app
     ```
4. Hover over the notch. That's it. To start it with your Mac, turn on **Launch at Login** from the `…` menu in the notch.

No notch? Halo works on any Mac running macOS 26: it shows a virtual notch at the top center of the screen.

## Permissions

Halo asks for each permission only when you first use the feature that needs it. Everything else works without it.

| Permission | Used for |
| --- | --- |
| Automation (Music, Spotify, System Events) | Showing and controlling what's playing, Dark Mode, Dock and menu bar switches |
| Calendars | Your events and the meeting alert |
| Location | Weather, prayer times and sunrise/sunset (or type your city instead) |
| Bluetooth | The Bluetooth switch |
| Microphone | The mic level meter (only while you test) |
| Screen Recording | Recording, and the magnifier in the live color picker |
| Accessibility | The notification glow (reads the badges in the Dock) |

## Privacy

Everything runs on your Mac. No accounts, no analytics, no tracking. Halo only talks to the internet to:
- get the weather from [Open-Meteo](https://open-meteo.com) (your coordinates are rounded to about 1 km), and
- download Spotify cover art.

Prayer times, feasts, fasts and the verse of the day are all calculated or stored locally. Your clipboard, notes, shelf and stats never leave the Mac.

## Shortcuts

| Keys | Action |
| --- | --- |
| `⌃⌥Space` | Open or close the notch |
| `⌃⌥R` | Start or stop a screen recording |
| `⌃⌥C` | Live color picker (click to pick, `Esc` to cancel) |
| `Space` · `←` `→` · `↑` `↓` · `M` | In Now Playing: play/pause, seek, volume, mute |
| `Esc` or a click outside | Close the notch |

## Settings

Click `…` in the open notch:
- **Style:** Aurora (saturated, the default), Liquid Glass, or Midnight (solid black)
- Volume & brightness HUD, notification glow, meeting alerts, AirPods card
- **Faith & Prayers:** Islam, Christianity or None; alerts; for Islam the calculation method (Egyptian Authority, Muslim World League, Umm al-Qura, ISNA, Karachi, Dubai) and Hanafi Asr; for Christianity the verse language
- Launch at Login

## Focus and Do Not Disturb

macOS doesn't let apps turn on Focus directly, so Halo runs two shortcuts that you create once in the **Shortcuts** app:

1. New shortcut named **`Halo Focus On`** with the action **Set Focus › Do Not Disturb › On**.
2. New shortcut named **`Halo Focus Off`** with the action **Set Focus › Do Not Disturb › Off**.

Then turn on **Do Not Disturb while focusing** in the Focus tab.

## Build from source

Requirements: macOS 26 and Xcode 26 or later.

```bash
git clone https://github.com/youssef-mohamed07/halo.git
cd halo
./scripts/build-app.sh --run
```

This builds `build/Halo.app`, signs it locally and opens it. Rebuilding changes the local signature, so macOS asks for the permissions again.

The icon is drawn in code; to regenerate it:

```bash
swift scripts/make-icon.swift
```

For development, you can open a tab or preview a card from the terminal:

```bash
./scripts/notch.sh system        # any tab: home, system, controls, capture, calendar, shelf, clipboard, timer, notes
./scripts/notch.sh demo-device   # demo-meeting, demo-prayer, demo-prayer-christian, demo-hud, demo-notice, demo-color
./scripts/notch.sh faith-reset   # show the faith chooser again (faith-islam, faith-christian, faith-none)
```

### Project layout

```
Sources/Halo/
  NotchController.swift   window, hover, shortcuts, wiring
  NotchViewModel.swift    state: tabs, cards, HUD, settings
  Services/               music, system stats, controls, capture, audio devices, weather,
                          prayer times, color picker, converter, clipboard, shelf, focus…
  Views/                  the notch, each tab, the cards
scripts/                  build, icon, dev helpers
```

## Troubleshooting

- **macOS asks for permissions again after an update.** Expected: Halo is signed locally, not with an Apple developer certificate.
- **Bluetooth shows "Unavailable".** Allow Bluetooth for Halo in System Settings › Privacy & Security › Bluetooth.
- **Nothing shows in Now Playing.** Halo supports Apple Music and Spotify. Browsers (YouTube, etc.) aren't supported yet.
- **The color picker shows the system magnifier instead of the live one.** Allow Screen Recording for Halo, then quit and reopen it.

## Contributing

Ideas, bugs and pull requests are welcome. Open an [issue](https://github.com/youssef-mohamed07/halo/issues).

## License

[MIT](LICENSE). Free to use, change and share.
