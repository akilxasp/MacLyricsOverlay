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

    private let settings: AppSettings
    private let reader = NowPlayingReader()
    private let service = LyricsService()
    private var pollTimer: Timer?
    private var tickTimer: Timer?
    private var loadTask: Task<Void, Never>?
    private var artTask: Task<Void, Never>?
    /// Palettes from real artwork only, keyed by Track.artKey. Misses are never cached, so a track
    /// whose art failed once gets another chance the next time it plays.
    private var paletteCache: [String: [Color]] = [:]
    /// The track the running artwork search is for.
    private var artKey: String?

    // Last known position, used to interpolate between polls.
    private var basePosition: Double = 0
    private var baseDate = Date()

    init(settings: AppSettings) {
        self.settings = settings
    }

    func start() {
        poll()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        tickTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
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

    private func poll() {
        guard let state = reader.read() else {
            if track != nil { track = nil; lines = []; currentIndex = nil }
            status = reader.lastError.map { "Can't read player: \($0)" } ?? "Nothing playing"
            if isPlaying { isPlaying = false }
            return
        }
        basePosition = state.position
        baseDate = Date()
        let resumed = state.isPlaying && !isPlaying
        if isPlaying != state.isPlaying { isPlaying = state.isPlaying }
        if state.track != track {
            track = state.track
            load(state.track)
        }
        // Only a different track restarts the search (not, say, a streamed track's duration filling in).
        if state.track.artKey != artKey || (resumed && artTask == nil && paletteCache[state.track.artKey] == nil) {
            loadArtwork(state.track)
        }
    }

    private func load(_ t: Track) {
        loadTask?.cancel()
        lines = []
        currentIndex = nil
        status = "Finding lyrics…"
        loadTask = Task {
            let result = await service.lyrics(for: t)
            guard !Task.isCancelled, t == self.track else { return }
            switch result {
            case .synced(let l): lines = l; status = ""
            case .plain: status = "Only unsynced lyrics found"
            case .instrumental: status = "♪ Instrumental ♪"
            case .notFound: status = "No lyrics found"
            }
            tick()
        }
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

    private func tick() {
        guard !lines.isEmpty else { return }
        let now = basePosition + (isPlaying ? Date().timeIntervalSince(baseDate) : 0) + settings.lyricsOffset
        let idx = lines.lastIndex { $0.time <= now }
        if idx != currentIndex { currentIndex = idx }
    }
}
