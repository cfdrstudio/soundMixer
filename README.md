# SoundMixer

A macOS menu bar mixer written in Swift/SwiftUI. Requires macOS 14.4 or later. No kernel extension or
virtual audio driver: it uses Core Audio process taps.

## Download

Get the latest zip from [Releases](https://github.com/cfdrstudio/soundMixer/releases/latest) (Apple silicon),
unzip it and drag SoundMixer to Applications. The app is not notarized by Apple, so macOS blocks it the first
time: open it once, then go to System Settings › Privacy & Security and click **Open Anyway**.

## Build and run

Build, install in `/Applications` and open:

```bash
./scripts/build-app.sh --install
```

Without `--install` the app is left in `build/`.

SoundMixer lives in the menu bar (slider icon) and has no Dock icon. If the notch hides the icon, open
SoundMixer from Applications or Spotlight to get the same controls in a window.

On first launch allow **System Audio Recording** when asked (Privacy & Security › Screen & System Audio
Recording). Until then nothing is tapped and your audio is untouched. The input level meter separately
asks for **Microphone** access.

Without a certificate the build is signed ad hoc, and macOS asks again after each rebuild. To keep the
grant, put the name of a certificate from your keychain in `.signing-identity` (ignored by git):

```bash
echo "Apple Development: Your Name (TEAMID)" > .signing-identity
```

Setting `SIGN_IDENTITY` overrides the file for one build.

## Features

| Feature | Where |
|---|---|
| Per-app volume 0–400% and mute (a soft limiter prevents hard clipping) | Apps |
| Route an app to one or several output devices | Apps › output menu |
| 10-band EQ with 20 presets, per app and system-wide | Apps |
| AutoEQ headphone correction per output device, or import a `ParametricEQ.txt` | Outputs |
| Display speaker volume over DDC/CI | Outputs |
| Input gain, mute, default input, level meter | Inputs |
| Device priority, auto-switch, per-device volume restore | Outputs |
| Pinned apps, configurable before they play | Apps |
| Launch at login, automation on/off | Settings |

## Automation

Use with Raycast, Alfred, or the Shortcuts "Open URLs" action. `app` is a bundle identifier or app name;
`device` is a device name or UID. Percent-encode spaces.

| URL (prefix `soundmixer://`) | Effect |
|---|---|
| `set-volume?app=Spotify&volume=150` | 0–400 |
| `step-volume?app=Spotify&delta=-10` | |
| `mute?app=Discord`, `unmute?…`, `toggle-mute?…` | |
| `set-eq?preset=Rock&app=Spotify` | omit `app` for system-wide |
| `route?app=Spotify&device=MacBook%20Pro%20Speakers&device=External%20Headphones` | no `device` = follow default |
| `reset?app=Spotify` | |
| `set-output?device=…`, `set-input?device=…` | change the default device |
| `set-device-volume?volume=40&device=…` | 0–100, default device if omitted |
| `set-input-gain?gain=70&device=…` | 0–100 |
| `set-display-volume?volume=30` | all external displays |

```bash
open "soundmixer://toggle-mute?app=Music"
```

## How it works

An app is left completely alone until something about it differs from default (volume, mute, EQ,
routing, or correction on its output). Then SoundMixer creates a tap that mutes the app's own playback,
and replays the processed audio through a private aggregate device. The tap is released about 20 seconds
after the app goes quiet.

- `Sources/SoundMixerCore` — DSP, presets, AutoEQ parsing, settings, URL and DDC formats (unit tested)
- `Sources/SoundMixer` — Core Audio, DDC, and UI

Settings are stored in `~/Library/Application Support/SoundMixer/settings.json`. The only network
traffic is downloading public files from the [AutoEq](https://github.com/jaakkopasanen/AutoEq) project
when you use the headphone search.

## Limitations

- A configured app may play unprocessed for a fraction of a second when it starts playing.
- If the output is a Multi-Output or aggregate device from Audio MIDI Setup, tapping may fail; the app's
  row shows the error and its audio plays normally.
- Display volume needs Apple silicon and a display with DDC/CI. Some docks and HDMI ports block it.
- Relies on a few private calls (permission check, helper-to-app mapping, DDC I²C), so it is not
  suitable for the Mac App Store and a macOS update could break them.

## Tests

```bash
swift test
```

## Licence

[MIT](LICENSE). Headphone profiles downloaded in the app come from the AutoEq project and are covered by its own licence.

Made by [CFDR Studio](https://cfdr.au).
