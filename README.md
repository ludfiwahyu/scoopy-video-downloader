<h1 align="center">Scoopy Video</h1>

<p align="center">
  An open-source download manager for macOS.<br>
  Paste a link, pick a quality, and get a ready-to-play file with its thumbnail. Free, native, no account.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Swift-6-f05138" alt="Swift 6">
  <img src="https://img.shields.io/badge/SwiftUI-Liquid%20Glass-0a84ff" alt="SwiftUI">
  <img src="https://img.shields.io/badge/platform-macOS%2026%2B-555" alt="macOS 26+">
  <img src="https://img.shields.io/badge/open%20source-yes-brightgreen" alt="Open source">
  <img src="https://img.shields.io/badge/status-in%20development-orange" alt="Status: in development">
  <img src="https://img.shields.io/badge/license-MIT-blue" alt="License: MIT">
</p>

<p align="center">
  <a href="#features">Features</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#get-started">Get started</a> ·
  <a href="#browser-extensions">Extensions</a> ·
  <a href="#project-layout">Layout</a> ·
  <a href="#status">Status</a>
</p>

<br>

<table>
<tr>
<td width="25%" valign="top">
<h3>Paste or drop</h3>
A link from the clipboard, a drop on the window, the <code>scoopy://</code> scheme or Safari. Scoopy finds the media on the page.
</td>
<td width="25%" valign="top">
<h3>Fast and resumable</h3>
Parallel chunked downloads with HTTP Range, HLS (AES-128) and DASH segments. Pause, resume and retry.
</td>
<td width="25%" valign="top">
<h3>1,800+ sites</h3>
yt-dlp handles YouTube, Vimeo, X, Instagram, TikTok and more. Scoopy's own extractors cover the rest.
</td>
<td width="25%" valign="top">
<h3>Native on macOS</h3>
SwiftUI with Liquid Glass, SwiftData history, notifications and Safari and Chrome extensions.
</td>
</tr>
</table>

> [!NOTE]
> **Still in development.** Features, settings and the stored history can change between versions without notice. Scoopy Video is open source: you are free to clone, fork, change and share it.

---

## Features

**Downloading**
- **Links from anywhere:** paste, drop, copy (clipboard detection), `scoopy://` URL scheme, Safari and Chrome extensions.
- **Quality picker:** every format the site offers, with a resolution limit, an MP4 preference and an audio language preference. Skip the picker and let Scoopy choose.
- **Resumable and parallel:** chunked HTTP Range requests, HLS with AES-128, DASH segments, pause and resume.
- **Post-processing:** merge separate video and audio, convert TS to MP4, extract MP3 (FFmpeg), or stay on AVFoundation for MP4-family streams.
- **Subtitles:** download the site's subtitles with the video (optional).

**Downloads list**
- **Thumbnails:** a finished video shows a frame from the file itself, so it works offline and for sites with no preview image. While a download runs, the page's preview image is used.
- **History:** kept with SwiftData; finished items keep their original page link, and a video you already downloaded is detected even when it arrives through a different link.
- Open, reveal in Finder, retry and remove from a row or its context menu.

**Browser and system**
- **Chrome extension** (Chrome, Arc, Edge, Brave): lists the videos a tab actually plays, including pages behind a sign-in.
- **Safari Web Extension:** hands links to the app.
- **Clipboard detection:** copy a link anywhere; a banner or notification offers the qualities.
- Localized in English and Indonesian.

---

## How it works

```
Link (paste / drop / scoopy:// / Safari)
  → yt-dlp first for sites it specialises in (YouTube, Vimeo, …)
  → LinkIntake → ExtractorRegistry (JW Player, Wikimedia, HLS, DASH, direct files)
  → page scan (<video>/<source>, Open Graph, JSON-LD, inline URLs, iframes)
  → yt-dlp as a fallback, then the Guided Browser (captures media requests while you browse)
  → QualitySelector (resolution limit → MP4 tie-break → audio language)
  → DownloadQueue (chunked HTTP Range / HLS + AES-128 / DASH segments, resume)
  → PostProcessor (FFmpeg or AVFoundation) → file in your Downloads folder
```

The core logic lives in a local Swift package, `Packages/ScoopyCore`, with no UI dependencies. The app target only draws and wires it up.

---

## Get started

**Requirements**

| Tool | Version | Why |
|---|---|---|
| macOS | 26 or newer | SwiftUI Liquid Glass |
| Xcode | with Swift 6 | builds the app |
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) and deno | latest | engine for YouTube, Vimeo, X, Instagram, TikTok and 1,800+ other sites |
| [FFmpeg](https://ffmpeg.org) | optional, recommended | joins WebM audio and video, converts TS to MP4, extracts MP3 |

```sh
brew install yt-dlp deno ffmpeg
git clone <repository-url> scoopy-video
cd scoopy-video
open ScoopyVideo.xcodeproj    # select the ScoopyVideo scheme, press ⌘R
```

Signing uses "Sign to Run Locally". Set your team under Signing & Capabilities to distribute.

From the command line:

```sh
xcodebuild -project ScoopyVideo.xcodeproj -scheme ScoopyVideo -destination 'platform=macOS' build
(cd Packages/ScoopyCore && swift test)
```

> [!NOTE]
> yt-dlp can be turned off in Settings → Extensions. Sites without a dedicated engine use Scoopy's own extractors first, with yt-dlp as the fallback. Without FFmpeg, MP4-family streams still work through AVFoundation.

---

## Browser extensions

Pages behind a sign-in (course platforms, members areas) only reveal their video inside your browser session. The Chrome extension watches what a tab actually plays (embedded players such as YouTube, Vimeo, Bunny and Wistia, HLS/DASH manifests, media files) and its toolbar popup lists them. Download sends the chosen one, with the page as referer and that domain's cookies, to Scoopy, which looks up the original video and downloads it. Nothing is bypassed: it only sees what you can already play.

**Install:** Scoopy Settings → Extensions → Install Extension…, then in the browser enable Developer mode, click Load unpacked and pick the "Scoopy Chrome Extension" folder.

Test the detection logic with `node --test ChromeExtension/tests`.

### Clipboard detection

Copy a link anywhere and Scoopy checks it in the background. If the page has media, a banner (or a notification when Scoopy is in the background) lists the available qualities and offers to download. The clipboard is only read when the system's data detectors say it holds a web URL; items from password managers are skipped. Toggle it in Settings → General.

### URL scheme

```
scoopy://add?url=<link>&referer=<page>&cookies=<cookie header>&postprocessing=mp4|audio
```

---

## Project layout

```
ScoopyVideo/               App target
  App/                     Entry point, settings keys, services, notifications
  Features/                Downloads, AddLink, QualityPicker, GuidedBrowser, Settings
  DesignSystem/            Spacing/motion tokens, shared components
  Resources/               Assets, Localizable.xcstrings (en, id)
  Preview Content/         Sample data and a debug snapshot renderer
Packages/ScoopyCore/       Extraction, HLS/DASH parsing, quality selection, download engine
ScoopySafariExtension/     Safari Web Extension (MV3) + native handler
ChromeExtension/           Chrome/Arc/Edge/Brave extension (MV3): detects videos a tab plays
ScoopyVideoUITests/        XCUIAutomation tests
Config/                    Info.plists and entitlements
```

**Debug snapshots:** a Debug build launched with `-render-snapshots <folder>` renders the main screens in light and dark mode to PNG files and quits. Useful for reviewing the UI without screen-recording access.

---

## Status

Scoopy Video is **still in development**. It is not a finished product.

- **Expect changes:** features, settings and the history store can change in any version. There is no release schedule and no promise of backward compatibility.
- **Platform:** macOS only. No Windows, Linux or iOS build.
- **Out of scope:** DRM-protected media (FairPlay, Widevine, PlayReady), live streams, and site-specific anti-bot signatures are deliberately not supported.

> [!IMPORTANT]
> **Download only what you have the right to save.** Scoopy does not bypass DRM or sign-in walls; it sees only what you can already play. You are responsible for following the terms of each site and the copyright law where you live.

---

## License and credits

Released under the MIT License (see `LICENSE`). You are free to clone, run, change and share it; keep the copyright notice and the license text in every copy.

The software comes "as is", without warranty and without support.

Built on open source:

| Part | Used for |
|---|---|
| [yt-dlp](https://github.com/yt-dlp/yt-dlp) | Extraction and download for 1,800+ sites |
| [FFmpeg](https://ffmpeg.org) | Merging, converting and audio extraction |
| SwiftUI, SwiftData, AVFoundation, QuickLook Thumbnailing | Interface, history, playback formats, thumbnails |

---

<p align="center"><sub>Scoopy Video · open-source download manager for macOS · in development</sub></p>
