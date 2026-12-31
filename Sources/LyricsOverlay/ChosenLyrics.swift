import Foundation

extension Track {
    /// Identifies the song across plays, for the lyrics picked by hand. Unlike artKey it leaves out the
    /// player's ID, which changes from play to play for streamed Music tracks.
    var songKey: String { [title, artist, album].map { $0.lowercased() }.joined(separator: "\u{1F}") }
}

/// Lyrics the user picked by hand, per song. The lyrics themselves are saved, not just their ID, so a
/// picked song shows at once, works offline, and stays the same if LRCLIB changes the entry.
@MainActor
final class ChosenLyrics {
    nonisolated static let defaultFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LyricsOverlay/ChosenLyrics.json")

    private let file: URL
    private var songs: [String: LyricsRecord] = [:]

    init(file: URL = defaultFile) {
        self.file = file
        guard let data = try? Data(contentsOf: file) else { return }
        do {
            songs = try JSONDecoder().decode([String: LyricsRecord].self, from: data)
        } catch {
            // Keep an unreadable file instead of overwriting it with the next choice.
            let aside = file.appendingPathExtension("unreadable")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
        }
    }

    subscript(track: Track) -> LyricsRecord? { songs[track.songKey] }

    /// Remembers `record` for the song, or forgets the song's choice when nil. The change holds until
    /// the app quits even when writing the file fails.
    func set(_ record: LyricsRecord?, for track: Track) throws {
        songs[track.songKey] = record
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(songs).write(to: file, options: .atomic)
    }
}
