import Foundation
import Combine

@MainActor
final class LyricsModel: ObservableObject {
    @Published private(set) var track: Track?
    @Published private(set) var lines: [LyricLine] = []
    @Published private(set) var currentIndex: Int?
    @Published private(set) var status: String = "Waiting for Music…"

    @Published private(set) var isPlaying = false

    private let settings: AppSettings
    private let reader = NowPlayingReader()
    private let service = LyricsService()
    private var pollTimer: Timer?
    private var tickTimer: Timer?
    private var loadTask: Task<Void, Never>?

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

    private func tick() {
        guard !lines.isEmpty else { return }
        let now = basePosition + (isPlaying ? Date().timeIntervalSince(baseDate) : 0) + settings.lyricsOffset
        let idx = lines.lastIndex { $0.time <= now }
        if idx != currentIndex { currentIndex = idx }
    }
}
