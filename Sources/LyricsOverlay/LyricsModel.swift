import Foundation
import Combine
import SwiftUI

@MainActor
final class LyricsModel: ObservableObject {
    @Published private(set) var track: Track?
    @Published private(set) var lines: [LyricLine] = []
    @Published private(set) var currentIndex: Int?
    @Published private(set) var status: String = "Waiting for Music…"

    @Published private(set) var isPlaying = false
    /// Colors from the current track's artwork, for the halo.
    /// nil when the track has no artwork; the halo then uses the selected preset.
    @Published private(set) var palette: [Color]?

    /// The LRCLIB entry the current lyrics came from, picked or automatic.
    @Published private(set) var recordID: Int?

    private let settings: AppSettings
    private let chosen: ChosenLyrics
    private let reader = NowPlayingReader()
    let service = LyricsService()
    private var pollTimer: Timer?
    private var tickTimer: Timer?
    private var loadTask: Task<Void, Never>?
    private var artTask: Task<Void, Never>?
    /// Palettes from real artwork only, keyed by Track.artKey. Misses are never cached, so a track
    /// whose art failed once gets another chance the next time it plays.
    private var paletteCache: [String: [Color]] = [:]
    /// The track the running artwork search is for.
    private var artKey: String?
    /// The track the current lyrics (or lyrics search) are for. nil means "look them up".
    private var lyricsKey: String?
    /// When the current track first showed up, to stop waiting for a duration that never comes (radio).
    private var trackSeen = Date()

    // Last known position, used to interpolate between polls.
    private var basePosition: Double = 0
    private var baseDate = Date()

    init(settings: AppSettings, chosen: ChosenLyrics? = nil) {
        self.settings = settings
        self.chosen = chosen ?? ChosenLyrics()
    }

    func start() {
        poll()
        pollTimer = Self.commonTimer(1.0) { [weak self] in self?.poll() }
        tickTimer = Self.commonTimer(0.1) { [weak self] in self?.tick() }
    }

    /// A main run loop timer that also fires while a slider is dragged or a menu is open.
    static func commonTimer(_ interval: TimeInterval, _ fire: @escaping @MainActor () -> Void) -> Timer {
        let t = Timer(timeInterval: interval, repeats: true) { _ in MainActor.assumeIsolated { fire() } }
        RunLoop.main.add(t, forMode: .common)
        return t
    }

    /// Reloads the lyrics and the album colors of the current track.
    func reloadLyrics() {
        guard let track else { return }
        ArtLog.write("reload requested for \(track.artKey)")
        paletteCache[track.artKey] = nil
        loadArtwork(track)
        Task {
            await service.clearCache(for: track)
            load(track)
        }
    }

    // MARK: Lyrics picked by hand

    func chosenRecord(for t: Track) -> LyricsRecord? { chosen[t] }

    /// Uses `record` for the song from now on, or goes back to the automatic match when nil.
    /// Shown right away if the song is playing. Throws if the choice couldn't be saved to disk.
    func choose(_ record: LyricsRecord?, for t: Track) throws {
        defer { if let track, track.songKey == t.songKey { load(track) } }
        objectWillChange.send()
        try chosen.set(record, for: t)
    }

    private func poll() {
        update(reader.read())
    }

    /// Takes in what the player reports. Separate from poll() so tests can play a song without a player
    /// (`artwork: false` keeps them from asking one for album art).
    func update(_ state: PlaybackState?, artwork: Bool = true) {
        guard let state else {
            if track != nil { track = nil; lines = []; currentIndex = nil; recordID = nil; lyricsKey = nil; loadTask?.cancel() }
            status = reader.lastError.map { "Can't read player: \($0)" } ?? "Nothing playing"
            if isPlaying { isPlaying = false }
            return
        }
        basePosition = state.position
        baseDate = Date()
        let resumed = state.isPlaying && !isPlaying
        if isPlaying != state.isPlaying { isPlaying = state.isPlaying }
        if state.track.artKey != track?.artKey {
            trackSeen = Date()
            loadTask?.cancel()
            lyricsKey = nil
            lines = []
            currentIndex = nil
            recordID = nil
            status = "Finding lyrics…"
        }
        if state.track != track { track = state.track }
        // A streamed track's duration starts at 0 and fills in a moment later. Searching with 0 picks
        // the shortest version's lyrics, so wait for it (but not forever: radio never gets one).
        // Lyrics picked by hand need no search.
        if state.track.artKey != lyricsKey, state.track.duration > 0 || chosen[state.track] != nil || Date().timeIntervalSince(trackSeen) > 3 {
            load(state.track)
        }
        // Only a different track restarts the search (not, say, a streamed track's duration filling in).
        if artwork, state.track.artKey != artKey || (resumed && artTask == nil && paletteCache[state.track.artKey] == nil) {
            loadArtwork(state.track)
        }
    }

    private func load(_ t: Track) {
        loadTask?.cancel()
        let key = t.artKey
        lyricsKey = key
        if let pick = chosen[t] {
            show(pick.result, from: pick.id)
            return
        }
        lines = []
        currentIndex = nil
        recordID = nil
        status = "Finding lyrics…"
        loadTask = Task {
            let match = await service.lyrics(for: t)
            guard !Task.isCancelled, key == self.track?.artKey else { return }
            show(match.result, from: match.recordID)
            if case .failed = match.result {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                // The next poll looks the lyrics up again.
                if !Task.isCancelled, lyricsKey == key { lyricsKey = nil }
            }
        }
    }

    private func show(_ result: LyricsResult, from id: Int?) {
        lines = []
        currentIndex = nil
        recordID = id
        switch result {
        case .synced(let l): lines = l; status = ""
        case .plain: status = "Only unsynced lyrics found"
        case .instrumental: status = "♪ Instrumental ♪"
        case .notFound: status = "No lyrics found"
        case .failed: status = "Can't reach LRCLIB, retrying…"
        }
        tick()
    }

    /// Music's artwork first, retried with backoff while the track plays (library tracks can take a moment;
    /// streamed ones never have any), then the iTunes Search API. Network errors are retried too.
    /// The palette only changes once real colors are found (no flash of the default colors), and the
    /// default palette is used only when nothing turns up. Each search is tied to its track: a slow one
    /// for a skipped track is cancelled and can never overwrite the new track's colors.
    private func loadArtwork(_ t: Track) {
        artTask?.cancel()
        artTask = nil
        let key = t.artKey
        artKey = key
        if let hit = paletteCache[key] {
            ArtLog.write("track \(key) | \(t.album) | \(t.source): cache hit")
            palette = hit
            return
        }
        ArtLog.write("track \(key) | \(t.album) | \(t.source)")
        artTask = Task { [weak self] in
            let start = Date()
            var itunesDone = false
            for (i, delay) in [0, 0.5, 1, 2, 4, 8].enumerated() {
                if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1e9)) }
                guard let self, !Task.isCancelled, self.artKey == key else { return }
                let t0 = Date()
                let (art, note) = self.reader.artwork(source: t.source)
                var data: Data?, from = t.source
                switch art {
                case .data(let d): data = d
                case .url(let u): data = try? await URLSession.shared.data(from: u).0
                case nil: break
                }
                ArtLog.write("  try \(i + 1) player: \(data.map { "\($0.count) bytes" } ?? note) (\(Self.ms(t0)))")
                // Streamed Music tracks never have artwork, so go to iTunes at once; otherwise give
                // the player a second or so first.
                if data == nil, !itunesDone, note == "no artwork" || i >= 2 {
                    let t1 = Date()
                    switch await ArtworkSearch.find(artist: t.artist, album: t.album, title: t.title) {
                    case .found(let d, let why): data = d; from = "iTunes"; itunesDone = true
                        ArtLog.write("  itunes match: \(why) (\(Self.ms(t1)))")
                    case .notFound: itunesDone = true; ArtLog.write("  itunes: no match (\(Self.ms(t1)))")
                    case .failed(let e): ArtLog.write("  itunes failed, will retry: \(e)")
                    }
                }
                guard !Task.isCancelled, self.artKey == key else {
                    ArtLog.write("  dropped stale result for \(key)")
                    return
                }
                if let p = data.flatMap(NSImage.init(data:)).flatMap({ Palette.extract(from: $0) }) {
                    ArtLog.write("  palette from \(from) after \(Self.ms(start))")
                    self.paletteCache[key] = p
                    self.palette = p
                    self.artTask = nil
                    return
                }
                if data != nil { ArtLog.write("  image unreadable") }
            }
            guard let self, !Task.isCancelled, self.artKey == key else { return }
            ArtLog.write("  palette fallback (no artwork found, not cached) after \(Self.ms(start))")
            self.palette = nil
            self.artTask = nil
        }
    }

    private static func ms(_ d: Date) -> String { "\(Int(Date().timeIntervalSince(d) * 1000)) ms" }

    /// Where the song is now for picking a line: the player's position plus the user's timing offset.
    var lyricsTime: Double {
        basePosition + (isPlaying ? Date().timeIntervalSince(baseDate) : 0) + settings.lyricsOffset
    }

    private func tick() {
        guard !lines.isEmpty else { return }
        let now = lyricsTime
        let idx = lines.lastIndex { $0.time <= now }
        if idx != currentIndex { currentIndex = idx }
    }
}
