import Foundation

struct LyricLine: Identifiable, Equatable {
    let id: Int
    let time: Double
    let text: String
}

enum LyricsResult {
    case synced([LyricLine])
    case plain(String)
    case instrumental
    case notFound
    /// The network or LRCLIB failed. Never cached, so the next try asks again.
    case failed
}

enum LRCParser {
    /// Parses "[mm:ss.xx] text" lines. A line may carry several timestamps.
    static func parse(_ lrc: String) -> [LyricLine] {
        var entries: [(Double, String)] = []
        let tag = try! NSRegularExpression(pattern: #"\[(\d+):(\d+(?:\.\d+)?)\]"#)
        for raw in lrc.components(separatedBy: .newlines) {
            let ns = raw as NSString
            let matches = tag.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            guard let last = matches.last else { continue }
            let text = ns.substring(from: last.range.location + last.range.length)
                .trimmingCharacters(in: .whitespaces)
            for m in matches {
                let min = Double(ns.substring(with: m.range(at: 1))) ?? 0
                let sec = Double(ns.substring(with: m.range(at: 2))) ?? 0
                entries.append((min * 60 + sec, text))
            }
        }
        return entries.sorted { $0.0 < $1.0 }
            .enumerated()
            .map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1) }
    }
}

/// Free synced lyrics from LRCLIB (https://lrclib.net). No API key needed.
actor LyricsService {
    private var cache: [String: LyricsResult] = [:]
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.httpAdditionalHeaders = ["User-Agent": "LyricsOverlay/0.1 (macOS prototype)"]
        cfg.timeoutIntervalForRequest = 10
        return URLSession(configuration: cfg)
    }()

    private struct Record: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    func clearCache(for track: Track) { cache[track.artKey] = nil }

    func lyrics(for track: Track) async -> LyricsResult {
        if let hit = cache[track.artKey] { return hit }
        var failed = false
        var record = await exactMatch(track, failed: &failed)
        if record?.syncedLyrics == nil {
            if let found = await search(track, failed: &failed), found.syncedLyrics != nil || record == nil { record = found }
        }
        let result = convert(record)
        if case .notFound = result, failed { return .failed }
        cache[track.artKey] = result
        return result
    }

    private func convert(_ r: Record?) -> LyricsResult {
        guard let r else { return .notFound }
        if let s = r.syncedLyrics, !s.isEmpty {
            let lines = LRCParser.parse(s)
            if !lines.isEmpty { return .synced(lines) }
        }
        if r.instrumental == true { return .instrumental }
        if let p = r.plainLyrics, !p.isEmpty { return .plain(p) }
        return .notFound
    }

    private func exactMatch(_ t: Track, failed: inout Bool) async -> Record? {
        var c = URLComponents(string: "https://lrclib.net/api/get")!
        c.queryItems = [
            .init(name: "track_name", value: t.title),
            .init(name: "artist_name", value: t.artist),
            .init(name: "album_name", value: t.album),
            .init(name: "duration", value: String(Int(t.duration.rounded())))
        ]
        return await fetch(c.url!, as: Record.self, failed: &failed)
    }

    /// Fallback: looser search with cleaned-up title, pick closest duration.
    private func search(_ t: Track, failed: inout Bool) async -> Record? {
        var c = URLComponents(string: "https://lrclib.net/api/search")!
        c.queryItems = [
            .init(name: "track_name", value: Self.cleanTitle(t.title)),
            .init(name: "artist_name", value: t.artist)
        ]
        guard let list = await fetch(c.url!, as: [Record].self, failed: &failed), !list.isEmpty else { return nil }
        let synced = list.filter { $0.syncedLyrics != nil }
        let pool = synced.isEmpty ? list : synced
        return pool.min { abs(($0.duration ?? 0) - t.duration) < abs(($1.duration ?? 0) - t.duration) }
    }

    /// "Song (Remastered 2011) - Live" -> "Song"
    static func cleanTitle(_ title: String) -> String {
        var s = title.replacingOccurrences(of: #"\s*[\(\[].*?[\)\]]"#, with: "", options: .regularExpression)
        if let r = s.range(of: " - ") { s = String(s[..<r.lowerBound]) }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// nil with `failed` untouched means "no match" (404); a network error or any other status sets `failed`.
    private func fetch<T: Decodable>(_ url: URL, as type: T.Type, failed: inout Bool) async -> T? {
        do {
            let (data, resp) = try await session.data(from: url)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 404 { return nil }
            guard code == 200 else { failed = true; return nil }
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            failed = true
            return nil
        }
    }
}
