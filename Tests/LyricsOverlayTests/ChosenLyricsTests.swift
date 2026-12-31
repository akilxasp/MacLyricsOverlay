import XCTest
@testable import LyricsOverlay

/// Lyrics picked by hand: which song a pick belongs to, and that it's remembered.
@MainActor
final class ChosenLyricsTests: XCTestCase {
    private var file: URL!

    override func setUp() async throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/ChosenLyrics.json")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    private func track(_ title: String, id: String = "1") -> Track {
        Track(id: id, title: title, artist: "Artist", album: "Album", duration: 100, source: "Music")
    }

    private func record(_ id: Int, synced: String? = "[00:00.00]One\n[00:50.00]Two", instrumental: Bool = false) -> LyricsRecord {
        LyricsRecord(id: id, trackName: "T\(id)", artistName: "Artist", albumName: nil, duration: 100,
                     instrumental: instrumental, plainLyrics: "One", syncedLyrics: synced)
    }

    private func play(_ t: Track, at position: Double = 60, on model: LyricsModel) {
        model.update(PlaybackState(track: t, position: position, isPlaying: false), artwork: false)
    }

    private func model() -> LyricsModel { LyricsModel(settings: AppSettings(), chosen: ChosenLyrics(file: file)) }

    func testPickSurvivesRelaunchAndANewPlayerID() throws {
        try ChosenLyrics(file: file).set(record(7), for: track("Song", id: "first play"))
        let m = model()
        play(track("Song", id: "second play"), on: m)
        XCTAssertEqual(m.recordID, 7)
        XCTAssertEqual(m.lines.map(\.text), ["One", "Two"])
        XCTAssertEqual(m.currentIndex, 1)
    }

    func testPickShowsAtOnceAndIsForgottenOnRequest() throws {
        let m = model(), song = track("Song")
        play(song, on: m)
        try m.choose(record(7), for: song)
        XCTAssertEqual(m.recordID, 7)
        XCTAssertFalse(m.lines.isEmpty)
        try m.choose(nil, for: song)
        XCTAssertNil(m.chosenRecord(for: song))
        XCTAssertNil(ChosenLyrics(file: file)[song])
    }

    func testUnreadableFileIsKeptAside() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("nope".utf8).write(to: file)
        try ChosenLyrics(file: file).set(record(1), for: track("Song"))
        XCTAssertEqual(try String(contentsOf: file.appendingPathExtension("unreadable"), encoding: .utf8), "nope")
        XCTAssertEqual(ChosenLyrics(file: file)[track("Song")]?.id, 1)
    }

    func testPickGoesToTheSongTheWindowWasOpenedFor() async throws {
        let m = model(), a = track("A"), b = track("B")
        try m.choose(record(1), for: b)
        play(a, on: m)
        let s = LyricsSearch(model: m) { _ in [self.record(2, synced: nil), self.record(3)] }
        s.aimAtPlayer()
        try await wait(for: s)
        XCTAssertEqual(s.results.map(\.id), [3, 2], "entries the overlay can't show go last")
        play(b, on: m)
        XCTAssertTrue(s.playerMovedOn)
        s.use(s.results[1])
        XCTAssertNil(m.chosenRecord(for: a), "unsynced entries can't be picked")
        s.use(s.results[0])
        XCTAssertEqual(m.chosenRecord(for: a)?.id, 3)
        XCTAssertEqual(m.chosenRecord(for: b)?.id, 1)
        XCTAssertEqual(m.recordID, 1, "the playing song keeps its lyrics")
    }

    func testOnlyTheLatestSearchCounts() async throws {
        let m = model()
        let s = LyricsSearch(model: m) { text in
            if text == "slow" { try? await Task.sleep(nanoseconds: 300_000_000); return [self.record(1)] }
            return text == "down" ? nil : [self.record(2)]
        }
        s.query = "slow"; s.searchNow()
        try await Task.sleep(nanoseconds: 50_000_000)
        s.query = "fast"; s.searchNow()
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(s.results.map(\.id), [2])
        s.query = "down"; s.searchNow()
        try await wait(for: s)
        XCTAssertEqual(s.phase, .failed)
        s.query = ""
        XCTAssertEqual(s.phase, .idle)
        XCTAssertTrue(s.results.isEmpty)
    }

    private func wait(for s: LyricsSearch) async throws {
        for _ in 0..<100 where s.phase == .searching { try await Task.sleep(nanoseconds: 10_000_000) }
    }
}
