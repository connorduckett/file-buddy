# File Buddy

A little desktop widget for macOS that converts files by drag and drop.

Drag a file onto the widget and it opens into a ring of formats that fit that kind of file. Keep dragging onto the format you want and let go. The converted file is saved next to the original, and the original is never changed.

| Drop a… | Convert to |
|---|---|
| **Photo** (JPEG, PNG, HEIC, TIFF, GIF, BMP, WebP, RAW…) | PNG · JPEG · HEIC · TIFF · GIF · BMP · PDF |
| **PDF** | PNG · JPEG · TIFF · HEIC (one image per page) · TXT |
| **Audio** (WAV, AIFF, MP3, M4A, FLAC, OGG…) | MP3 · WAV · AIFF · M4A (AAC) · FLAC · ALAC · OGG (Opus) |
| **Video** (MP4, MOV, MKV, WebM, AVI, MPG…) | MP4 · MOV · MKV · WebM · M4V · GIF · MP3/WAV (audio only) |

## Using it

- **Drag a file onto the icon.** The ring opens. Drag onto a format and drop.
- **Drop on the middle** to keep the ring open, then click a format. Click the middle icon to cancel.
- **Click the icon** to pick files with an Open dialog.
- **Drag the icon** to move the widget. It remembers where you put it.
- **Drop several files** of the same kind to convert them all. Several photos converted to PDF become one PDF with one page each.
- When it finishes, the icon turns green. Click it to show the file in Finder.
- **Right-click the icon** for: Choose Files, Cancel Conversion, window position (Always on Top / Normal / On Desktop), Open at Login, Quit.

### Conversion details

- **Video:** when the streams already suit the new container (for example H.264/AAC MP4 → MOV or MKV), File Buddy copies them without re-encoding, which is fast and keeps full quality. Otherwise it re-encodes to H.264 (CRF 18) + AAC 192k, or VP9 + Opus for WebM.
- **Audio:** WAV and AIFF keep 24-bit when the source is 24-bit or float, otherwise 16-bit. MP3 is 320 kbps, M4A is AAC 256 kbps, and OGG is Opus 192 kbps.
- **PDF:** pages are rendered at 200 dpi. A PDF with several pages becomes a folder of numbered images.

## Requirements

- macOS 14 or later
- [ffmpeg](https://ffmpeg.org) for audio and video (`brew install ffmpeg`). Photos and PDFs don't need it.
- Swift (Xcode or the Command Line Tools) to build

## Build & install

```bash
./scripts/build-app.sh            # builds build/File Buddy.app
./scripts/build-app.sh --install  # also copies it to /Applications and opens it
```

File Buddy has no Dock icon or menu bar item. You quit it from the right-click menu.

## Command line

The same converter works from the terminal:

```bash
.build/release/FileBuddy --formats
.build/release/FileBuddy --convert audio.mp3 song.wav
.build/release/FileBuddy --convert image.pdf scan1.jpg scan2.jpg
```

## Project layout

```
Sources/FileBuddy/
  main.swift          app entry + CLI
  Formats.swift       file categories and target formats
  Converter.swift     ImageIO / PDFKit / ffmpeg conversion
  WidgetModel.swift   widget state, drag/drop logic
  WidgetWindow.swift  borderless window + drop target
  WidgetView.swift    SwiftUI widget and format ring
scripts/
  build-app.sh        builds the .app bundle
  make-icon.swift     draws the app icon
```
