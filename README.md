# File Buddy

A little desktop widget for macOS that converts files by drag and drop.

Drag a file onto the widget and it opens into a ring of formats that fit that kind of file. Keep dragging onto the format you want and let go. The converted file is saved next to the original, and the original is never changed.

| Drop a… | Convert to |
|---|---|
| **Photo** (JPEG, PNG, HEIC, TIFF, GIF, BMP, WebP, RAW…) | PNG · JPEG · HEIC · TIFF · GIF · BMP · PDF |
| **PDF** | PNG · JPEG · TIFF · HEIC (one image per page) · TXT |
| **Audio** (WAV, AIFF, MP3, M4A, FLAC, OGG…) | MP3 · WAV · AIFF · M4A (AAC) · FLAC · ALAC · OGG (Opus) |
| **Video** (MP4, MOV, MKV, WebM, AVI, MPG…) | MP4 · MOV · MKV · WebM · M4V · GIF · MP3/WAV (audio only) |
| **YouTube link** | MP4 (whole video) · MP3 · WAV · M4A (audio only) |

## Using it

- **Drag a file onto the icon.** The ring opens. Drag onto a format and drop.
- **Drop on the middle** to keep the ring open, then click a format. Click the middle icon to cancel.
- **Click the icon** to pick files with an Open dialog.
- **Drag the icon** to move the widget. It remembers where you put it.
- **Drop several files** of the same kind to convert them all. Several photos converted to PDF become one PDF with one page each.
- When it finishes, the icon turns green. Click it to show the file in Finder.
- **Download from YouTube.** Drag a video link onto the widget, or copy one and choose **Paste YouTube Link** from the right-click menu. You can also press the summon shortcut and then **⌘V**. Pick MP4 for the whole video, or MP3, WAV or M4A for just the audio. Downloads are saved to your Downloads folder.
- **Summon it with a shortcut.** Press **⌃⌥F** (Control-Option-F) while holding a file. File Buddy pops up right under your cursor, ready for the drop. When the conversion finishes, it goes back to its spot. If you don't drop anything, press the shortcut again or wait 8 seconds and it goes back by itself. You can switch to ⌃⌥Space or ⌃⌥D, or turn the shortcut off, from the right-click menu.
- **Only Show When Summoned** (right-click menu) keeps the widget hidden until you press the shortcut. Opening File Buddy from Finder or Spotlight also brings it back.
- **Right-click the icon** for: Choose Files, Paste YouTube Link, Cancel Conversion, window position (Always on Top / Normal / On Desktop), Shortcut to Summon, Only Show When Summoned, Open at Login, Check for Updates, Quit.

### Conversion details

- **Video:** when the streams already suit the new container (for example H.264/AAC MP4 → MOV or MKV), File Buddy copies them without re-encoding, which is fast and keeps full quality. Otherwise it re-encodes to H.264 (CRF 18) + AAC 192k, or VP9 + Opus for WebM.
- **Audio:** WAV and AIFF keep 24-bit when the source is 24-bit or float, otherwise 16-bit. MP3 is 320 kbps, M4A is AAC 256 kbps, and OGG is Opus 192 kbps.
- **YouTube:** MP4 downloads prefer H.264, which YouTube offers up to 1080p, because it plays nearly everywhere. Only single videos are downloaded, never whole playlists. Download only what you have the rights or permission to use.
- **PDF:** pages are rendered at 200 dpi. A PDF with several pages becomes a folder of numbered images.

## Requirements

- macOS 14 or later
- [ffmpeg](https://ffmpeg.org) for audio and video (`brew install ffmpeg`). Photos and PDFs don't need it.
- [yt-dlp](https://github.com/yt-dlp/yt-dlp) for YouTube links (`brew install yt-dlp deno`). If downloads stop working, run `brew upgrade yt-dlp`.
- Swift (Xcode or the Command Line Tools) to build

## Build & install

```bash
./scripts/build-app.sh            # builds build/File Buddy.app
./scripts/build-app.sh --install  # also copies it to /Applications and opens it
```

File Buddy has no Dock icon or menu bar item. You quit it from the right-click menu.

## Updates

Right-click the widget and choose **Check for Updates…**. File Buddy also checks by itself at launch and once a day. When a newer version is out, a red download badge appears on the icon. Click **Update Now** and File Buddy downloads the new version, replaces itself and reopens.

Updates come from this repo's [GitHub Releases](https://github.com/connorduckett/file-buddy/releases). To publish one:

```bash
./scripts/release.sh 1.2.0                       # notes generated from commits
./scripts/release.sh 1.2.0 "Added WebP support"  # or write your own notes
```

This sets the version, builds the app, tags `v1.2.0`, pushes, and creates a release with `File-Buddy.zip` attached. Commit your changes before running it.

**While the repo is private,** a Mac can only see updates if it's signed in to GitHub with access to the repo (`gh auth login`), or if `GITHUB_TOKEN` is set. To let anyone update, make the repo public, or move the releases to a separate public repo and change `Updater.repo`.

After an update, macOS may ask again for access to folders like Desktop or Downloads. If you use **Open at Login**, turn it off and on again. This happens because the app isn't signed with an Apple Developer ID.

## Command line

The same converter works from the terminal:

```bash
.build/release/FileBuddy --formats
.build/release/FileBuddy --check-updates
"/Applications/File Buddy.app/Contents/MacOS/FileBuddy" --update   # update from Terminal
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
  Updater.swift       GitHub Releases update check + install
  LinkDownloader.swift  YouTube links + yt-dlp
  HotKey.swift        global summon shortcut
scripts/
  build-app.sh        builds the .app bundle
  make-icon.swift     draws the app icon
  release.sh          publishes a new version to GitHub Releases
VERSION               current version number
```
