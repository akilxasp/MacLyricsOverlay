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
    private var paletteCache: [String: [Color]?] = [:]
    /// Artwork tries for the current track; 0 when it's settled.
    private var artAttempts = 0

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

    func reloadLyrics() {
        guard let track else { return }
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
        if isPlaying != state.isPlaying { isPlaying = state.isPlaying }
        if state.track != track {
            track = state.track
            load(state.track)
            artAttempts = 0
            loadArtwork(state.track)
        } else if artAttempts > 0, artTask == nil {
            loadArtwork(state.track)    // still looking for this track's artwork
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

    /// Streamed tracks often have no artwork for the first second or two, so this retries on the next
    /// polls, then asks the iTunes Search API, and only then falls back to the default palette.
    /// The palette only changes once real colors are found (no flash of the default colors).
    private func loadArtwork(_ t: Track) {
        artTask?.cancel()
        if let hit = paletteCache[t.id] { palette = hit; artAttempts = 0; artTask = nil; return }   // hit may be nil = no art
        artAttempts += 1
        let attempt = artAttempts
        let art = reader.artwork(source: t.source)
        artTask = Task {
            var data: Data?
            switch art {
            case .data(let d): data = d
            case .url(let u): data = try? await URLSession.shared.data(from: u).0
            case nil: break
            }
            let lastTry = attempt >= 4
            if data == nil, lastTry { data = await ArtworkSearch.find(artist: t.artist, album: t.album, title: t.title) }
            guard !Task.isCancelled, t == self.track else { return }
            artTask = nil
            if let p = data.flatMap(NSImage.init(data:)).flatMap({ Palette.extract(from: $0) }) {
                paletteCache[t.id] = p
                palette = p
                artAttempts = 0
            } else if lastTry {
                paletteCache[t.id] = .some(nil)
                palette = nil
                artAttempts = 0
            }
        }
    }

    private func tick() {
        guard !lines.isEmpty else { return }
        let now = basePosition + (isPlaying ? Date().timeIntervalSince(baseDate) : 0) + settings.lyricsOffset
        let idx = lines.lastIndex { $0.time <= now }
        if idx != currentIndex { currentIndex = idx }
    }
}
