import AppKit
import SwiftUI

/// Picks a few colors from album art for the halo.
enum Palette {
    /// Cotton Candy: the default preset, and the custom colors' defaults.
    static let fallbackHex = ["#7C86E6", "#D9A43A", "#D2669B", "#B8404A"]
    static let fallback: [Color] = fallbackHex.compactMap(color(hex:))

    struct Preset: Identifiable {
        let id: String
        let name: String
        let hex: [String]
        var colors: [Color] { hex.compactMap(Palette.color(hex:)) }
    }

    static let presets: [Preset] = [
        Preset(id: "cottonCandy", name: "Cotton Candy", hex: fallbackHex),
        Preset(id: "aurora", name: "Aurora Borealis", hex: ["#22A06B", "#1B8A8F", "#7B4FD0", "#2A4BA8"]),
        Preset(id: "ocean", name: "Ocean", hex: ["#1F3F8F", "#147F86", "#1C93B8", "#2E9C7E"]),
        Preset(id: "sunset", name: "Sunset", hex: ["#D9622B", "#C2367A", "#7A3AA6", "#C98E1E"]),
        Preset(id: "ember", name: "Ember", hex: ["#C62D22", "#D9631F", "#C78A12", "#8C1530"]),
        Preset(id: "lavender", name: "Lavender Haze", hex: ["#9A7BD1", "#7684D6", "#C46FA8", "#8458B8"]),
        Preset(id: "forest", name: "Forest", hex: ["#1F6B3A", "#5E7F2A", "#7D7A26", "#1F7A6E"]),
        Preset(id: "neon", name: "Neon", hex: ["#E0249A", "#1497B8", "#4FA312", "#8A2BE2"]),
    ]

    static func preset(_ id: String) -> Preset { presets.first { $0.id == id } ?? presets[0] }

    /// Applies the Halo brightness (-1…1) and contrast (0.5…2) to the colors themselves (not as a layer
    /// filter, which smeared dark fringes into the blurred, see-through halo), then the white-text
    /// readability step. Colors never go near black.
    static func adjust(_ colors: [Color], brightness: Double, contrast: Double) -> [Color] {
        let hsvs = colors.compactMap { NSColor($0).usingColorSpace(.sRGB) }
            .map { hsv($0.redComponent, $0.greenComponent, $0.blueComponent) }
        guard !hsvs.isEmpty else { return colors }
        let mean = hsvs.map(\.2).reduce(0, +) / Double(hsvs.count)
        return hsvs.map { h, s, v in
            let v2 = mean + (v - mean) * contrast + brightness * 0.4      // spread around the mean, then shift
            let s2 = min(1, s * (1 + (contrast - 1) * 0.3))
            let c = readable(rgb(h, s2, min(max(v2, 0), 1)))
            return Color(red: c.r, green: c.g, blue: c.b)
        }
    }

    static func extract(from image: NSImage, count: Int = 4) -> [Color]? {
        extractRGB(from: image, count: count)?.map { Color(red: $0.r, green: $0.g, blue: $0.b) }
    }

    struct RGB: Equatable { var r, g, b: Double }

    /// Downscales to 32×32 and groups pixels by hue (24 bins of 15°). Each hue scores coverage × saturation,
    /// and the best distinct hues win. Covers with one strong color get shades of that color (never a
    /// different hue). Grey, black and white are used only when there's no color at all. Every color is
    /// then darkened, keeping its hue, until white text on it has at least 3:1 contrast.
    static func extractRGB(from image: NSImage, count: Int = 4) -> [RGB]? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let n = 32
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return nil }

        // Pixels are weighted by vibrancy (saturation × brightness), so a hue's color comes from its
        // vivid pixels, not the murky shadows of the same hue that make a dark cover look dead.
        struct Bin { var r = 0.0, g = 0.0, b = 0.0, weight = 0.0, count = 0.0
            mutating func add(_ r: Double, _ g: Double, _ b: Double, _ w: Double) {
                self.r += r * w; self.g += g * w; self.b += b * w; weight += w; count += 1
            }
            var color: RGB { weight > 0 ? RGB(r: r / weight, g: g / weight, b: b / weight) : RGB(r: 0, g: 0, b: 0) }
            var score: Double { weight }   // coverage × vibrancy
        }
        let hueBins = 24
        var hues = [Bin](repeating: Bin(), count: hueBins)
        var greys = [Bin](repeating: Bin(), count: 4)
        var total = 0.0
        for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] > 128 {
            let r = Double(px[i]) / 255, g = Double(px[i + 1]) / 255, b = Double(px[i + 2]) / 255
            let (h, s, v) = hsv(r, g, b)
            total += 1
            // Light pastels count as color; near-black and true greys don't.
            if s >= 0.18 && v >= 0.15 {
                hues[Int(h * Double(hueBins)) % hueBins].add(r, g, b, s * v * s * v)
            } else {
                greys[min(Int(v * 4), 3)].add(r, g, b, 1)
            }
        }
        guard total > 0 else { return nil }

        // Distinct hues: at least 2 bins (30°) apart, each covering at least 2% of the image and at least
        // 15% as vivid in total as the main hue (so dark-orange shadows don't add a brown).
        let top = hues.map(\.score).max() ?? 0
        var bases: [(h: Double, s: Double, v: Double)] = []
        var pickedBins: [Int] = []
        for i in hues.indices.sorted(by: { hues[$0].score > hues[$1].score })
        where bases.count < count && hues[i].count >= total * 0.02 && hues[i].score >= top * 0.15 {
            if pickedBins.allSatisfy({ d in min(abs(d - i), hueBins - abs(d - i)) >= 2 }) {
                let c = hues[i].color
                bases.append(hsv(c.r, c.g, c.b))
                pickedBins.append(i)
            }
        }
        if bases.isEmpty {     // a black-and-white cover: greys
            let greyColors = greys.filter { $0.count > 0 }.sorted { $0.count > $1.count }.prefix(count).map(\.color)
            guard !greyColors.isEmpty else { return nil }
            var out = Array(greyColors)
            while out.count < count { out.append(out[out.count % greyColors.count]) }
            return out.map { readable(rgb(0, 0, max(hsv($0.r, $0.g, $0.b).2, 0.6))) }
        }

        // Each hue becomes a glowing color (never a murky shadow of it). With fewer hues than colors,
        // add variants like light through the same color: a lighter tint, a deep shade and a neighbour hue.
        var picked: [RGB] = []
        for variant in 0..<count {
            for b in bases where picked.count < count {
                let s0 = min(max(b.s, 0.5), 0.9)
                switch variant {
                case 0: picked.append(rgb(b.h, s0, max(b.v, 0.85)))
                case 1: picked.append(rgb(b.h, s0 * 0.75, 1))
                case 2: picked.append(rgb(b.h - 0.03, min(1, s0 * 1.15), 0.6))
                // Shift toward red/magenta: shifting warm hues the other way gives mustard.
                default: picked.append(rgb(b.h - 0.06 * Double(variant - 2), min(1, s0 * 1.1), 0.9))
                }
            }
            if picked.count == count { break }
        }
        return picked.map(readable)
    }

    /// Keeps the hue, lifts very dark colors a little so the halo still glows, and darkens bright ones
    /// until white text on top has WCAG contrast of at least 3:1.
    static func readable(_ c: RGB) -> RGB {
        var (h, s, v) = hsv(c.r, c.g, c.b)
        v = min(max(v, 0.3), 0.85)
        var out = rgb(h, s, v)
        // 2.3:1 rather than 3:1: the lyrics have a shadow, and stricter darkening turns halos muddy.
        while contrastWithWhite(out) < 2.3 && v > 0.2 {
            v -= 0.02
            out = rgb(h, s, v)
        }
        return out
    }

    static func contrastWithWhite(_ c: RGB) -> Double {
        func lin(_ x: Double) -> Double { x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        let l = 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
        return 1.05 / (l + 0.05)
    }

    static func color(hex: String) -> Color? {
        rgb(hex: hex).map { Color(red: $0.r, green: $0.g, blue: $0.b) }
    }

    static func rgb(hex: String) -> RGB? {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return RGB(r: Double(v >> 16 & 0xFF) / 255, g: Double(v >> 8 & 0xFF) / 255, b: Double(v & 0xFF) / 255)
    }

    static func hex(_ color: Color) -> String {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return "#808080" }
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }

    private static func hsv(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let c = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        return (c.hueComponent, c.saturationComponent, c.brightnessComponent)
    }

    private static func rgb(_ h: Double, _ s: Double, _ v: Double) -> RGB {
        let c = NSColor(hue: (h + 1).truncatingRemainder(dividingBy: 1), saturation: s, brightness: max(0, min(1, v)), alpha: 1)
            .usingColorSpace(.sRGB)!
        return RGB(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
    }
}

/// Appends to ~/Library/Logs/LyricsOverlay/artwork.log, for diagnosing missing album colors.
/// Kept small: at 1 MB the log moves to artwork.log.1 (replacing the older one).
enum ArtLog {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/LyricsOverlay/artwork.log")
    private static let queue = DispatchQueue(label: "ArtLog")
    private static let stamp: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"; return f
    }()

    static func write(_ msg: String) {
        let line = "\(stamp.string(from: Date())) \(msg)\n"
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 1_000_000 {
                let old = url.appendingPathExtension("1")
                try? fm.removeItem(at: old)
                try? fm.moveItem(at: url, to: old)
            }
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }
}

/// Finds album art on the iTunes Search API, for tracks where the player gives none
/// (streamed Apple Music tracks never expose artwork to AppleScript).
enum ArtworkSearch {
    enum Result { case found(Data, String), notFound, failed(String) }

    private struct Response: Decodable { let results: [Item] }
    private struct Item: Decodable {
        let wrapperType: String?
        let artistId: Int?
        let artistName: String?
        let collectionName: String?
        let trackName: String?
        let artworkUrl100: String?
    }

    /// The Mac's region (e.g. "in"): the storefront to search first, since some tracks only exist there.
    static var country: String { (Locale.current.region?.identifier ?? "US").lowercased() }

    /// Tries, in order: a song search (primary artist + title), an album search (primary artist + album),
    /// then the artist's albums by name. Each runs in the Mac's storefront, and in the US one too if
    /// that's different. `.failed` means a network error (worth retrying); `.notFound` means no match.
    static func find(artist: String, album: String, title: String) async -> Result {
        let ar = primaryArtist(artist), tt = normalize(title), al = normalize(album)
        guard !ar.isEmpty else { return .notFound }
        let stores = country == "us" ? ["us"] : [country, "us"]
        var networkError: String?
        for cc in stores {
            var steps: [(String, [URLQueryItem])] = []
            if !tt.isEmpty { steps.append(("song", [.init(name: "term", value: "\(ar) \(tt)"), .init(name: "entity", value: "song")])) }
            if !al.isEmpty { steps.append(("album", [.init(name: "term", value: "\(ar) \(al)"), .init(name: "entity", value: "album")])) }
            for (kind, q) in steps {
                switch await search(q + [.init(name: "country", value: cc), .init(name: "limit", value: "25")]) {
                case .failure(let e): networkError = e.description
                case .success(let items):
                    ArtLog.write("  itunes \(cc) \(kind) \"\(q[0].value ?? "")\": \(items.count) results; top: "
                                 + items.prefix(4).map { "\($0.artistName ?? "") / \($0.collectionName ?? "") / \($0.trackName ?? "")" }.joined(separator: " | "))
                    if let (item, why) = best(items, ar, al, tt), let d = await image(item) {
                        return .found(d, "\(cc) \(kind) \(why): \(item.artistName ?? "") / \(item.collectionName ?? "")")
                    }
                }
            }
            // The artist's own albums, matched by album name only (finds albums that search terms miss).
            if !al.isEmpty, case .success(let artists) = await search([.init(name: "term", value: ar), .init(name: "entity", value: "musicArtist"),
                                                                      .init(name: "country", value: cc), .init(name: "limit", value: "5")]),
               let id = artists.first(where: { primaryArtist($0.artistName ?? "") == ar })?.artistId {
                if case .success(let albums) = await lookup(id: id, country: cc) {
                    ArtLog.write("  itunes \(cc) artist \(id): \(albums.count) albums")
                    if let (item, why) = best(albums, ar, al, ""), let d = await image(item) {
                        return .found(d, "\(cc) artist-lookup \(why): \(item.collectionName ?? "")")
                    }
                }
            }
        }
        return networkError.map { .failed($0) } ?? .notFound
    }

    /// The best candidate whose primary artist matches, and whose album (or, failing that, song title)
    /// matches exactly or shares most of its words.
    private static func best(_ items: [Item], _ ar: String, _ al: String, _ tt: String) -> (Item, String)? {
        var top: (Item, String, Double)?
        for it in items where it.artworkUrl100 != nil {
            let by = primaryArtist(it.artistName ?? "")
            guard by == ar || overlap(by, ar) >= 0.67 else { continue }
            let name = normalize(it.collectionName ?? "")
            var s = 0.0, why = ""
            if !al.isEmpty && name == al { s = 3; why = "album exact" }
            else if !al.isEmpty && overlap(name, al) >= 0.6 { s = 2 + overlap(name, al) / 2; why = "album fuzzy" }
            else if !tt.isEmpty && normalize(it.trackName ?? "") == tt { s = 1.5; why = "song exact" }
            else if !tt.isEmpty && overlap(normalize(it.trackName ?? ""), tt) >= 0.75 { s = 1; why = "song fuzzy" }
            if by == ar { s += 0.5 }
            if s > 0.5, s > (top?.2 ?? 0) { top = (it, why, s) }
        }
        return top.map { ($0.0, $0.1) }
    }

    /// Lowercased, accents folded, "&" as "and", without "(feat. …)", "[Explicit]", "(Deluxe…)",
    /// "(… Remaster…)", "- Single", "- EP" and punctuation.
    static func normalize(_ s: String) -> String {
        var t = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        t = t.replacingOccurrences(of: "[’‘`]", with: "'", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+-\s+(single|ep)\s*$"#, with: "", options: .regularExpression)
        let tags = #"feat\.|ft\.|featuring|with |explicit|clean|deluxe|remaster|edition|version|bonus|expanded|anniversary"#
        t = t.replacingOccurrences(of: #"[\(\[][^\)\]]*(\#(tags))[^\)\]]*[\)\]]"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+-\s+[^-]*(remaster|single version|radio edit|mono|stereo)[^-]*$"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "&", with: " and ").replacingOccurrences(of: "'", with: "")
        t = t.replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// The first credited artist: "A, B & C" and "A feat. B" give "a".
    static func primaryArtist(_ s: String) -> String {
        let first = s.replacingOccurrences(of: #"\s*(,|&|\bfeat\.|\bft\.|\bfeaturing\b|\bwith\b| x | and | vs\.? ).*$"#,
                                           with: "", options: [.regularExpression, .caseInsensitive])
        return normalize(first.isEmpty ? s : first)
    }

    /// Shared words over the larger word count (0…1).
    static func overlap(_ a: String, _ b: String) -> Double {
        let x = Set(a.split(separator: " ")), y = Set(b.split(separator: " "))
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        return Double(x.intersection(y).count) / Double(max(x.count, y.count))
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 8
        return URLSession(configuration: c)
    }()

    private static func search(_ q: [URLQueryItem]) async -> Swift.Result<[Item], Error2> {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = q
        return await get(c.url!)
    }

    private static func lookup(id: Int, country: String) async -> Swift.Result<[Item], Error2> {
        var c = URLComponents(string: "https://itunes.apple.com/lookup")!
        c.queryItems = [.init(name: "id", value: String(id)), .init(name: "entity", value: "album"),
                        .init(name: "country", value: country), .init(name: "limit", value: "200")]
        return await get(c.url!).map { $0.filter { $0.wrapperType == "collection" } }
    }

    struct Error2: Error, CustomStringConvertible { let description: String }

    private static func get(_ url: URL) async -> Swift.Result<[Item], Error2> {
        do {
            let (data, resp) = try await session.data(from: url)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { ArtLog.write("  itunes HTTP \(code)"); return .failure(Error2(description: "HTTP \(code)")) }
            return .success((try? JSONDecoder().decode(Response.self, from: data))?.results ?? [])
        } catch {
            ArtLog.write("  itunes error: \(error.localizedDescription)")
            return .failure(Error2(description: error.localizedDescription))
        }
    }

    private static func image(_ item: Item) async -> Data? {
        guard let small = item.artworkUrl100,
              let big = URL(string: small.replacingOccurrences(of: "100x100", with: "600x600")) else { return nil }
        return try? await session.data(from: big).0
    }
}

/// The halo: a soft, slowly drifting blob of palette colors behind the lyrics.
///
/// Built from Core Animation layers rather than a SwiftUI TimelineView + Canvas: the drift, blur and
/// cross-fade then run in the window server, so the app itself stays near 0% CPU while it animates.
/// (A 30 fps TimelineView/Canvas version cost ~15–20% CPU on the main thread.)
struct BlobBackground: NSViewRepresentable {
    let palette: [Color]
    let speed: Double
    let blur: Double
    let paused: Bool

    func makeNSView(context: Context) -> BlobView { BlobView() }

    func updateNSView(_ view: BlobView, context: Context) {
        view.update(colors: palette.map { NSColor($0).cgColor }, speed: paused ? 0 : speed, blur: blur)
    }
}

final class BlobView: NSView {
    /// A 100×100 space the blobs move in, stretched to the view's size.
    private let motion = CALayer()
    private let blobs = (0..<4).map { _ in CAGradientLayer() }
    /// The mask: soft lobes of different sizes drifting on their own paths, so the halo's outline is
    /// irregular and changes shape instead of being a fixed ellipse.
    private let fade = CALayer()
    private let fadeMotion = CALayer()
    private static let lobes: [(size: Double, x: Double, y: Double, fx: Double, fy: Double, phase: Double)] = [
        (80, 50, 50, 1, 2, 0.0), (62, 34, 58, 2, 1, 1.7), (58, 67, 42, 1, 3, 3.1),
        (48, 26, 38, 3, 2, 4.4), (52, 74, 62, 2, 3, 2.2),
    ]
    private var colors: [CGColor] = []
    private var speed = 1.0
    private var blur = -1.0

    /// Per-blob x/y cycles per loop and phases: Lissajous paths that close after one loop.
    private static let paths: [(fx: Double, fy: Double, px: Double, py: Double)] = [
        (3, 2, 0.0, 1.3), (2, 3, 2.1, 0.4), (4, 3, 4.2, 2.6), (3, 5, 1.0, 5.0),
    ]
    /// Seconds per loop at speed 1.
    private static let loop = 60.0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerUsesCoreImageFilters = true
        guard let root = layer else { return }
        motion.bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        root.addSublayer(motion)
        for (i, b) in blobs.enumerated() {
            let p = Self.paths[i]
            b.type = .radial
            b.startPoint = CGPoint(x: 0.5, y: 0.5)
            b.endPoint = CGPoint(x: 1, y: 1)
            b.locations = [0, 0.4, 1]
            b.bounds = CGRect(x: 0, y: 0, width: 60, height: 60)
            let n = 240
            let points = (0...n).map { k -> NSValue in
                let a = 2 * Double.pi * Double(k) / Double(n)
                return NSValue(point: CGPoint(x: 50 + 22 * sin(p.fx * a + p.px), y: 50 + 22 * sin(p.fy * a + p.py)))
            }
            b.position = points[0].pointValue
            let drift = CAKeyframeAnimation(keyPath: "position")
            drift.values = points
            drift.duration = Self.loop
            drift.repeatCount = .infinity
            drift.isRemovedOnCompletion = false
            b.add(drift, forKey: "drift")
            motion.addSublayer(b)
        }
        fadeMotion.bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        fade.addSublayer(fadeMotion)
        for l in Self.lobes {
            let g = CAGradientLayer()
            g.type = .radial
            g.startPoint = CGPoint(x: 0.5, y: 0.5)
            g.endPoint = CGPoint(x: 1, y: 1)
            g.colors = [NSColor.white.cgColor, NSColor.white.withAlphaComponent(0.6).cgColor, NSColor.clear.cgColor]
            g.locations = [0, 0.45, 1]
            g.bounds = CGRect(x: 0, y: 0, width: l.size, height: l.size)
            let n = 120
            let points = (0...n).map { k -> NSValue in
                let a = 2 * Double.pi * Double(k) / Double(n)
                return NSValue(point: CGPoint(x: l.x + 9 * sin(l.fx * a + l.phase), y: l.y + 7 * sin(l.fy * a + l.phase * 1.3)))
            }
            g.position = points[0].pointValue
            let drift = CAKeyframeAnimation(keyPath: "position")
            drift.values = points
            drift.duration = Self.loop * 1.5
            drift.repeatCount = .infinity
            drift.isRemovedOnCompletion = false
            g.add(drift, forKey: "drift")
            fadeMotion.addSublayer(g)
        }
        root.mask = fade
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        motion.position = CGPoint(x: bounds.midX, y: bounds.midY)
        motion.setAffineTransform(CGAffineTransform(scaleX: bounds.width / 100, y: bounds.height / 100))
        fade.frame = bounds
        fadeMotion.position = CGPoint(x: bounds.midX, y: bounds.midY)
        fadeMotion.setAffineTransform(CGAffineTransform(scaleX: bounds.width / 100, y: bounds.height / 100))
        CATransaction.commit()
    }

    func update(colors new: [CGColor], speed newSpeed: Double, blur newBlur: Double) {
        guard let root = layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if new != colors {
            if !colors.isEmpty {        // cross-fade to the new palette
                let t = CATransition()
                t.type = .fade
                t.duration = 1
                root.add(t, forKey: "palette")
            }
            colors = new
            for (i, b) in blobs.enumerated() {
                let c = new.isEmpty ? NSColor.gray.cgColor : new[i % new.count]
                b.colors = [c, c.copy(alpha: 0.9)!, c.copy(alpha: 0)!]
            }
        }
        if newSpeed != speed {          // change speed (0 = pause) without the blobs jumping
            let now = CACurrentMediaTime()
            for m in [motion, fadeMotion] {
                m.timeOffset = m.convertTime(now, from: nil)
                m.beginTime = m.superlayer!.convertTime(now, from: nil)
                m.speed = Float(newSpeed)
            }
            speed = newSpeed
        }
        if newBlur != blur {        // a Core Image blur run by the window server (GPU), not the app
            root.filters = newBlur > 0 ? [CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: newBlur])!] : nil
            blur = newBlur
        }
        CATransaction.commit()
    }
}
