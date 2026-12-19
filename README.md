# LakeTools

A toolbox for the MacBook notch, as a [DynamicLake Pro](https://dynamiclake.com) plugin: microphone control, quit-all, quick notes, Thai/English translation and CleanShot X captures in one big lake with five icon tabs.

## Features

| Tab | What it does |
|---|---|
| Microphone | Click the big icon to mute or unmute (all apps), drag to set input volume, pick the input device. While muted, a red mic icon stays in the notch; hover it to unmute. |
| Close All | Quit every app after a confirmation. Apps with unsaved work ask to save first. Lock apps you never want closed, or close them one at a time. Finder and DynamicLake are never closed. |
| Quick Notes | New note or add from clipboard. Right-click to copy, edit, pin or delete. Drag a note into another app. |
| Translate | Detects the language: Thai to English, anything else to Thai. Translate the clipboard or typed text. Copies the result automatically. Keeps the last 20 translations. |
| Screenshot | Drives CleanShot X: area, full screen, window, previous area, OCR, scrolling capture, recording. Also a **QR scanner**: drag over a QR code to copy its content. |

LakeTools also adds buttons to **DynaGlance** (`square.grid.2x2`): mic toggle, capture/QR/OCR shortcuts, new note and translate.

## Requirements

- macOS 14 or later, Apple Silicon or Intel
- DynamicLake Pro
- CleanShot X for the Screenshot tab: Settings > Advanced > API > *Allow applications to control CleanShot*

## Permissions

Permissions are granted to DynamicLake, not to the plugin.

| Permission | Used for |
|---|---|
| Accessibility | Quitting apps |
| Screen Recording | QR scanning |

## Privacy

- Notes, translations and logs stay on your Mac in `~/Library/Application Support/LakeTools/`.
- **Translate sends the text you translate to Google Translate** (`translate.googleapis.com`), up to 1,800 characters per request. No other feature uses the network.
- The QR scanner copies the result. The open button only opens `http` and `https` links.

## Limitations

- The lake has no text field, so notes and translation use a macOS input dialog (the lake closes first) or the clipboard.
- Some microphones have no system mute. LakeTools then sets input volume to 0 and restores it when you unmute.

## Install

Download `LakeTools-<version>.zip` from [Releases](../../releases), unzip it, then in DynamicLake Pro go to Settings > Plugins > **Install Local** and pick `LakeTools.dynamiclakeplugin`.

## Build from source

Requires the Xcode Command Line Tools (`xcode-select --install`).

```sh
./build.sh
```

This compiles a universal binary (arm64 + x86_64) into `LakeTools.dynamiclakeplugin/`, ad-hoc signs it and writes `build/LakeTools-<version>.zip`. After changing the code, bump `version` in `plugin.json` and install again.

## Files

| File | Purpose |
|---|---|
| `Sources/main.swift` | All plugin code (Swift, no DynamicLakeKit needed) |
| `build.sh` | Builds the universal binary and the zip |
| `LakeTools.dynamiclakeplugin/plugin.json` | Plugin manifest |
| `LakeTools.dynamiclakeplugin/icon.png` | Plugin icon |

Log: `~/Library/Application Support/LakeTools/laketools.log`

## License

[MIT](LICENSE)
