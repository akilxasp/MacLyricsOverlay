<div align="center">

<img src="docs/icon.png" width="128" height="128" alt="Lyrics Overlay icon">

# Lyrics Overlay

**Synced lyrics for whatever you're playing, floating right on your Mac's screen.**

[![Latest release](https://img.shields.io/github/v/release/akilxasp/MacLyricsOverlay?label=release&color=8a2be2)](https://github.com/akilxasp/MacLyricsOverlay/releases/latest)
[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black?logo=apple)](#requirements)
[![Apple Silicon & Intel](https://img.shields.io/badge/Apple%20Silicon%20%26%20Intel-universal-555)](#requirements)
[![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-F05138?logo=swift&logoColor=white)](#)

### [⬇︎ Download for macOS](https://github.com/akilxasp/MacLyricsOverlay/releases/latest)

<img src="docs/hero.gif" width="720" alt="Lyrics Overlay on the desktop, scrolling demo lyrics over a blue Halo glow taken from the album art of The Louvre by Lorde">
<br><sub>Halo colors from <i>The Louvre</i> — Lorde. Lyric text is placeholder.</sub>

</div>

---

Lyrics Overlay is a lightweight menu bar app that shows **time-synced lyrics** for the song playing in **Apple Music** (or Spotify) as a beautiful floating overlay. It stays on top of your windows, follows you across Spaces and full-screen apps, and can be styled to look exactly the way you want.

<table>
<tr>
<td width="50%" valign="top">

### 🎤 Live, synced lyrics
Detects the current song automatically and highlights each line as it's sung. Lyrics come from [LRCLIB](https://lrclib.net), with no account or API key needed.

</td>
<td width="50%" valign="top">

### 🌊 Apple Music–style scrolling
Lines glide up smoothly, with the current line growing into focus while the others shrink, dim and (optionally) blur.

</td>
</tr>
<tr>
<td valign="top">

### ✨ Halo
An animated, softly blurred glow behind the lyrics in colors sampled from the album art. It stays vivid on dark covers and readable under white text.

</td>
<td valign="top">

### 🔤 Your fonts, your style
Use any installed font or import your own. Set alignment, weight, size and a Figma-style text shadow.

</td>
</tr>
<tr>
<td valign="top">

### 📐 Put it anywhere
9 position presets, fine-grained sliders, drag-to-move, any display, and scaling from 50% to 200%.

</td>
<td valign="top">

### 🎛 Stays out of your way
Click-through mode, hide when idle, launch at login, and very low CPU use.

</td>
</tr>
</table>

---

## Screenshots

<p align="center">
  <img src="docs/halo-presets.png" alt="Six Halo looks, each colored by a real album cover: Who Dat Boy by Tyler, The Creator; The Louvre by Lorde; Borderline by Tame Impala; Time to Pretend by MGMT; Innerbloom by RÜFÜS DU SOL; Kill Bill by SZA">
  <br><sub>Halo colors pulled from each song's album art (or pick a built-in preset). Lyric text is placeholder.</sub>
</p>

<table>
<tr>
<td width="50%" align="center" valign="top">
<img src="docs/solid.png" alt="Lyrics on the Solid rounded background while So I by Charli xcx plays"><br>
<sub>Solid style, for a minimal look (<i>So I</i> — Charli xcx)</sub>
</td>
<td width="50%" align="center" valign="top">
<img src="docs/settings.png" alt="The Settings window on the Background pane, showing the four album colors taken from The Louvre by Lorde"><br>
<sub>Settings, with a sidebar and Reset to Defaults on every pane</sub>
</td>
</tr>
</table>

---

## Features

### Lyrics
- Picks up the current song from **Apple Music** automatically, with **Spotify** as a fallback
- Time-synced lyrics from **LRCLIB**, with the current line highlighted as the song plays
- **Search Lyrics:** wrong or missing lyrics? Search LRCLIB yourself, compare the results against the playing song and pick one. It's remembered for that song
- **Lyrics timing** control to nudge the sync earlier or later
- **Reload Lyrics & Colors** (⌘R) to refresh the current song in one click

### Scrolling
- Smooth, spring-animated **Apple Music–style** line transitions
- Show **1, 3 or 5 lines** at a time, or use a simple cross-fade
- **Blur the previous and next lines** to keep the focus on the current one
- Respects macOS **Reduce Motion**

### Halo
- Animated glow with an **organic, slowly shifting shape**
- Colors **sampled from the album art**, including streamed Apple Music tracks
- **8 presets:** Cotton Candy · Aurora Borealis · Ocean · Sunset · Ember · Lavender Haze · Forest · Neon
- Or choose **your own four colors**
- **ASCII style:** the same glow drawn as a grid of small glowing glyphs (squares, plus signs, bars and dots), with its own glyph size control
- **Brightness, contrast, size, blur and speed** controls
- Prefer something minimal? Switch to a **solid** rounded background

### Typography
- **Any installed font**, with a searchable font list
- **Import fonts** (.ttf, .otf, .ttc) for the app without installing them system-wide
- Current-line **weight**, **font size** and **lyrics width**
- **Left, center or right** alignment
- **Text shadow** with X/Y offset, blur, color and opacity

### Placement
- **9 position presets** plus **horizontal and vertical** sliders
- **Draggable** or **click-through** mode
- Choose **which display** to show on
- **Scale** from 50% to 200% with a **"scale from" anchor**
- Overall **opacity** control

### Everyday use
- **Hide when idle:** fades out when music stops, after a delay you choose
- **Launch at login**
- Native **Settings window** with a System Settings–style sidebar and **Reset to Defaults** on every pane
- Compact **menu bar menu** for quick changes

---

## Install

1. **[Download the latest `.dmg`](https://github.com/akilxasp/MacLyricsOverlay/releases/latest)**
2. Open it and drag **Lyrics Overlay** into **Applications**
3. Launch it. Look for the **🎵 music note** in your menu bar

### Requirements
- macOS 13 Ventura or later
- Apple Silicon or Intel (universal app)
- Apple Music or Spotify for macOS

---

## FAQ

<details>
<summary><b>macOS says the app "can't be opened" or is from an unidentified developer</b></summary>

Lyrics Overlay isn't notarized yet. The first time, **right-click the app → Open**, then confirm. After that it opens normally.
</details>

<details>
<summary><b>No lyrics appear</b></summary>

Lyrics Overlay needs permission to read what Music is playing. If you declined the prompt, enable it in **System Settings → Privacy & Security → Automation → Lyrics Overlay → Music**. Some songs simply don't have synced lyrics on LRCLIB yet; the overlay will say so.
</details>

<details>
<summary><b>The lyrics are wrong or out of sync</b></summary>

Choose **Search Lyrics…** (⌘F) from the menu bar, pick a better result and press **Use These Lyrics**. Results marked **Same length** usually fit best. **Use Automatic Match** undoes your pick.
</details>

<details>
<summary><b>How do I open Settings?</b></summary>

Click the 🎵 menu bar icon → **Settings…** (⌘,), or just open the app again from Applications or Spotlight.
</details>

<details>
<summary><b>The Halo colors look wrong for a song</b></summary>

Press **Reload Lyrics & Colors** (⌘R) from the menu bar to fetch the artwork again. You can also pick a preset or your own colors in **Settings → Background**.
</details>

<details>
<summary><b>I can't click things behind the lyrics</b></summary>

Switch to **Click-through** in the menu bar. Clicks then pass straight to the apps underneath. Switch back to **Draggable** when you want to move the lyrics.
</details>

---

## Privacy

No accounts, analytics or tracking. To work, Lyrics Overlay sends only the current song's **title, artist, album and length** to **LRCLIB** (for lyrics) and **Apple's iTunes Search API** (for album artwork when Music doesn't provide it). When you use Search Lyrics, the text you type goes to LRCLIB too. Your settings, picked lyrics and imported fonts stay on your Mac.

---

<div align="center">

Lyrics by [LRCLIB](https://lrclib.net) · Made with Swift, SwiftUI and AppKit

</div>
