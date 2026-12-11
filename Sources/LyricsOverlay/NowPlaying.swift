import AppKit

struct Track: Equatable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let duration: Double   // seconds
    let source: String     // "Music" or "Spotify"

    /// Identifies the track for its artwork. Persistent IDs of streamed tracks are generated per play
    /// queue, so title and artist are part of it too, in case an ID is ever reused.
    var artKey: String { "\(source):\(id):\(title):\(artist)" }
}

struct PlaybackState {
    let track: Track
    let position: Double   // seconds
    let isPlaying: Bool
}

/// Reads now-playing info via AppleScript. Only talks to players that are already
/// running, so it never launches Music or Spotify by itself.
@MainActor
final class NowPlayingReader {
    private static let musicBundle = "com.apple.Music"
    private static let spotifyBundle = "com.spotify.client"

    private lazy var musicScript = NSAppleScript(source: """
        with timeout of 2 seconds
        tell application "Music"
            set ps to player state as string
            if ps is not "playing" and ps is not "paused" then return {"stopped"}
            set t to current track
            return {ps, name of t, artist of t, album of t, duration of t, player position, persistent ID of t}
        end tell
        end timeout
        """)

    private lazy var spotifyScript = NSAppleScript(source: """
        with timeout of 2 seconds
        tell application "Spotify"
            set ps to player state as string
            if ps is not "playing" and ps is not "paused" then return {"stopped"}
            set t to current track
            return {ps, name of t, artist of t, album of t, (duration of t) / 1000, player position, id of t}
        end tell
        end timeout
        """)

    private lazy var musicArtScript = Self.script("tell application \"Music\" to get data of artwork 1 of current track")
    private lazy var spotifyArtScript = Self.script("tell application \"Spotify\" to get artwork url of current track")

    private(set) var lastError: String?

    enum Artwork { case data(Data), url(URL) }

    private lazy var musicArtCountScript = Self.script("tell application \"Music\" to get count of artworks of current track")

    /// These scripts run on the main thread. AppleScript waits up to 2 minutes for an app that doesn't
    /// answer, which would freeze the whole app, so each one gives up after 2 seconds.
    private static func script(_ line: String) -> NSAppleScript? {
        NSAppleScript(source: "with timeout of 2 seconds\n\(line)\nend timeout")
    }

    /// Artwork of the current track: image data from Music, an image URL from Spotify. Without one,
    /// a note on why: "no artwork" means the track has none at all (streamed Music tracks, radio).
    func artwork(source: String) -> (Artwork?, String) {
        var err: NSDictionary?
        if source == "Music" {
            let n = musicArtCountScript?.executeAndReturnError(&err).int32Value ?? 0
            if err != nil { return (nil, "error: \(Self.message(err))") }
            if n == 0 { return (nil, "no artwork") }
            guard let d = musicArtScript?.executeAndReturnError(&err), err == nil else { return (nil, "error: \(Self.message(err))") }
            guard d.descriptorType != typeNull, !d.data.isEmpty else { return (nil, "empty data") }
            return (.data(d.data), "")
        }
        let s = spotifyArtScript?.executeAndReturnError(&err).stringValue
        if err != nil { return (nil, "error: \(Self.message(err))") }
        guard let s, let url = URL(string: s), url.scheme == "https" else { return (nil, "no artwork") }
        return (.url(url), "")
    }

    private static func message(_ err: NSDictionary?) -> String {
        (err?[NSAppleScript.errorMessage] as? String) ?? "AppleScript error"
    }

    func read() -> PlaybackState? {
        lastError = nil     // an error from any player this round is kept, even if another one answers
        var states: [PlaybackState] = []
        if isRunning(Self.musicBundle), let s = run(musicScript, source: "Music") { states.append(s) }
        if isRunning(Self.spotifyBundle), let s = run(spotifyScript, source: "Spotify") { states.append(s) }
        // Prefer whatever is actually playing; Apple Music wins ties.
        return states.first(where: { $0.isPlaying }) ?? states.first
    }

    private func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private func run(_ script: NSAppleScript?, source: String) -> PlaybackState? {
        guard let script else { return nil }
        var err: NSDictionary?
        let result = script.executeAndReturnError(&err)
        if let err {
            lastError = (err[NSAppleScript.errorMessage] as? String) ?? "AppleScript error"
            return nil
        }
        guard result.numberOfItems >= 7,
              let state = result.atIndex(1)?.stringValue,
              let title = result.atIndex(2)?.stringValue else { return nil }
        let track = Track(
            id: result.atIndex(7)?.stringValue ?? "\(source):\(title)",
            title: title,
            artist: result.atIndex(3)?.stringValue ?? "",
            album: result.atIndex(4)?.stringValue ?? "",
            duration: result.atIndex(5)?.doubleValue ?? 0,
            source: source
        )
        return PlaybackState(track: track,
                             position: result.atIndex(6)?.doubleValue ?? 0,
                             isPlaying: state == "playing")
    }
}
