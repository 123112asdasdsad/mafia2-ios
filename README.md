<div align="center">

<img src="docs/icon.png" width="128" alt="Mafia II for iPhone">

# Mafia II for iPhone

**The 2010 PC game, running natively on iOS. No emulator, no streaming.**

[Русский](README.ru.md) · English

![iOS 17+](https://img.shields.io/badge/iOS-17%2B-black?style=flat-square&logo=apple)
![Version](https://img.shields.io/badge/version-1.2.16-b3261e?style=flat-square)
![Graphics](https://img.shields.io/badge/graphics-DXVK%20%E2%86%92%20MoltenVK%20%E2%86%92%20Metal-444?style=flat-square)
![Status](https://img.shields.io/badge/status-beta-d4a017?style=flat-square)

<img src="docs/screenshots/ios-launcher.jpg" width="860" alt="The launcher">

</div>

---

## What this is

`pc/mafia2.exe` from **your own copy** of Mafia II is statically recompiled from x86 to C and built for arm64. It runs on a
native Win32 / Direct3D 9 layer: Direct3D 9 goes through DXVK, MoltenVK and Metal, and the physics are the game's own
PhysX 2.8.3 and APEX. The result is a regular iPhone app.

No game files come with the app. You copy your own game in, and the launcher even plays the game's menu
background and title theme straight from your files.

## iOS port highlights

| | |
|---|---|
| 🎬 **Launcher in the game's own style** | Ink-stroke titles, serif menus, options tables with ◄ value ►, the original menu video and theme music. Smooth motion throughout. |
| 🕹 **Touch controls that follow the game** | A floating stick, a camera trackpad, and context buttons that appear only when the game offers them (Action, Enter car, Break, Climb). Separate sets for on foot, fists, car, menus, shops and lockpicking. |
| 🗺 **Map gestures** | Drag to pan, pinch to zoom, double-tap to set a marker. |
| 🔓 **Lockpicking** | Up / down / set buttons for door and car locks. |
| 📳 **Vibration** | Gamepad-style rumble through Core Haptics: gunfire, hits, and the car's own force feedback (crashes, impacts, road, skids). |
| 🧭 **Minimap and speedometer** | Moved to the top left, out of your thumbs' way. |
| ⚡ **Performance** | Fast / Balanced / Beautiful presets, 540p–1080p, a steady 60 fps mode, thermal throttling, capped shadow cascades, and texture memory saving. |
| 🔊 **Cleaner sound** | Hermite resampling from 44.1 to 48 kHz, and a soft limiter instead of hard clipping. |
| 🛟 **Robust input** | Lost touches and stuck keys recover by themselves, and menu cursor motion never leaks into the camera. |

<div align="center">
<img src="docs/screenshots/ios-gameplay-lockpick.jpg" width="49%" alt="Lockpicking a car">
<img src="docs/screenshots/ios-map.jpg" width="49%" alt="The map">
<img src="docs/screenshots/ios-settings.jpg" width="49%" alt="Settings">
<img src="docs/screenshots/ios-news.jpg" width="49%" alt="News">
</div>

## Requirements

- An iPhone with iOS 17 or later. Developed and tested on an **iPhone 16 Pro Max**.
- [LiveContainer](https://github.com/khanhduytran0/LiveContainer), or your own signing setup.
- **Your own copy of Mafia II.** The game files (`pc/`, `edit/`, `physx/`) come from the GOG release.

## Installing

1. Build the IPA (see below). No prebuilt IPA is published: the app contains code recompiled from the game's
   executable, so you build it from your own copy.
2. Open `MafiaII.ipa` in LiveContainer and install it.
3. Start it. On the first run it asks for the game folder and copies it in from the Files app.

When updating from 1.2.8 or earlier (bundle `com.mafia2re.ios`), the game, saves and settings move to the new app
by themselves on its first start.

## Building

On a Mac with Xcode, using the toolchain described in [docs/README-android.md](docs/README-android.md#building-rough):

```bash
make -C src/native PLATFORM=ios DXVK="$HOME/mafia2-re-data/src/dxvk" -j10
```

```bash
sh apple/make-ipa.sh
```

The IPA lands in `build/MafiaII.ipa`.

## Controls at a glance

| Situation | Left thumb | Right side |
|---|---|---|
| On foot | stick (push to the rim to run) | camera, fire, aim, jump/climb, cover, reload; *Action*, *Enter*, *Break* when offered |
| Fist fight | stick | punch, strong punch, dodge, taunt |
| Car | stick or ← → buttons | gas, brake, handbrake, exit, horn, look back, radio, view |
| Map | — | drag, pinch, double-tap marker, Back |
| Lockpick | W / S | set, cancel |

Every button can be moved in the layout editor (Menu → Edit buttons).

## Changelog

The launcher's **News** page lists every update. Recent ones:

- **1.2.16**: Rags to Riches, the cut gang career: 71 jobs started from an in-game Mods menu (experimental), plus teleports, weather and a Walker Rocket.
- **1.2.15**: a separate Mods menu (Free Ride with Start over, 5 more outfits, and what else was found in the game files), sounds and vibration in the launcher.
- **1.2.14**: a Free Ride button in the launcher: straight into the cut free ride, in a profile of its own so the story save is never touched.
- **1.2.13**: no more frozen controls while driving, and gamepad-like vibration with two motors and a smooth road hum.
- **1.2.12**: in-car vibration from the game's own steering-wheel feedback, and the Cut Content mod (Free Ride, 12 outfits; off by default). See [docs/cut-content.md](docs/cut-content.md).
- **1.2.11**: vibration as a full Core Haptics rumble, with a test buzz from the switch.
- **1.2.10**: rumble on car crashes, cleaner sound, News and About as panels.
- **1.2.9**: a new icon and identifier (`com.dedsec.mafia2`), with data moved over automatically.
- **1.2.8**: the new launcher with the game's menu video and theme, settings in tabs, texture memory saving.
- **1.2.6–1.2.7**: input robustness, the speedometer next to the minimap.

## Credits

- iOS port, touch controls, launcher, haptics and iPhone work: **dedsec**.
- Built on **[mafia2-re](https://github.com/VinTeRuS/mafia2-re)**, the Mafia II Android port by **VinTeRuS**: the
  recompiler, the Win32/D3D9 host and the Android build. The original README is in
  [docs/README-android.md](docs/README-android.md).
- [DXVK](https://github.com/doitsujin/dxvk), [MoltenVK](https://github.com/KhronosGroup/MoltenVK),
  [SDL](https://libsdl.org), [FFmpeg](https://ffmpeg.org) (Bink video).

## Legal

This is a fan project, not affiliated with 2K Games, Hangar 13 or Take-Two Interactive. *Mafia* is their trademark.
The repository contains no game files and nothing derived from the game binary. You need your own legal copy of the
game.
