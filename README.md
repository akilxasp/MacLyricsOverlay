# Lyrics Overlay

Floating, always-on-top synced lyrics for the track playing in Apple Music (Spotify as fallback) on macOS 13+.

## Build and install
Needs Xcode or Command Line Tools (`xcode-select --install`).

```bash
./build.sh                  # build/Lyrics Overlay.app (universal: Apple silicon + Intel)
./build.sh --install        # also quit the running copy, copy to /Applications and open it
./build.sh --dmg            # also make build/LyricsOverlay-<version>.dmg and .zip
```

- Signing: uses a "Developer ID Application" certificate from your keychain if there is one (hardened runtime + timestamp), otherwise signs ad-hoc. An ad-hoc build runs on this Mac; on another Mac, right-click > Open the first time.
- First run: macOS asks to let Lyrics Overlay control "Music". Click OK.
  (If denied: System Settings > Privacy & Security > Automation.)
- Launch at Login works from /Applications.
- App icon: `Resources/AppIcon.icns`, drawn by `swift scripts/make_icon.swift` (only needed to change it).
- Version: `CFBundleShortVersionString` in `Resources/Info.plist`.

## Use
- **Settings window**: opens on first launch, from the menu bar (Settings…, ⌘,) or by opening the app again.
- **Menu bar** (music note): show/hide, draggable or click-through, only show while playing, display, position presets, opacity, scale, launch at login, reload lyrics & colors, quit.
- **Position**: 3×3 presets plus horizontal and vertical sliders, on any display. Or drag the lyrics (Draggable mode).
- **Size and look**: scale with a "scale from" anchor, lyrics width, font size, left/center/right alignment, 1, 3 or 5 visible lines that scroll (or fade) between lines, blur for the other lines, text shadow, background and overall opacity.
- **Fonts**: any installed font, or import .ttf/.otf/.ttc files (used by this app only); weight of the current line.
- **Halo**: an animated, blurred glow behind the lyrics in colors from the album art, a preset or your own colors, with brightness, contrast, size, blur and speed.
- **Behavior**: hide after music stops (with a delay), launch at login, lyrics timing offset.

## How it works
- `NowPlaying.swift`: AppleScript polls Music/Spotify once a second (only if already running). Position is interpolated every 0.1 s.
- `Artwork.swift`: album colors (from the artwork Music/Spotify give, or the iTunes Search API for streamed tracks) and the Core Animation halo.
- `Fonts.swift`: imported fonts, in ~/Library/Application Support/LyricsOverlay/Fonts.
- `Lyrics.swift`: synced lyrics from LRCLIB (free, no key) plus an LRC parser.
- `Settings.swift`: all settings, stored in UserDefaults; launch at login via SMAppService.
- `Overlay.swift`: borderless NSPanel on all Spaces and over full-screen apps; placement, fade in/out.
- `SettingsWindow.swift`: the app window. `AppDelegate.swift`: menu bar.
