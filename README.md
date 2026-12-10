# Lyrics Overlay (prototype)

Floating, always-on-top lyrics for the track playing in Apple Music (Spotify as fallback) on macOS 13+.

## Build and run
1. Needs Xcode or Command Line Tools (`xcode-select --install`).
2. `./build.sh`
3. `open build/LyricsOverlay.app`
4. First run: macOS asks to let Lyrics Overlay control "Music". Click OK.
   (If denied: System Settings > Privacy & Security > Automation.)

## Use
- Menu bar icon (music note): show/hide, click-through lock, reload lyrics, quit.
- Drag the overlay to move it. Position is remembered.

## How it works
- `NowPlaying.swift`: AppleScript polls Music/Spotify once a second (only if already running). Position is interpolated every 0.1 s between polls.
- `Lyrics.swift`: synced lyrics from LRCLIB (free, no key). Exact match by title/artist/album/duration, then a looser search. LRC parser.
- `LyricsModel.swift`: state + current line. `offset` (0.3 s) nudges timing.
- `Overlay.swift`: borderless NSPanel on all Spaces and over full-screen apps; previous, current (highlighted) and next line.
