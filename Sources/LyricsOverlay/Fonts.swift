import AppKit
import CoreText

/// Fonts the user imported. They live in ~/Library/Application Support/LyricsOverlay/Fonts
/// and are registered for this app only (not installed system-wide).
enum FontLibrary {
    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LyricsOverlay/Fonts", isDirectory: true)
    static let fileTypes = ["ttf", "otf", "ttc"]

    static func files() -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return all.filter { fileTypes.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Called at launch.
    static func registerAll() {
        for f in files() { CTFontManagerRegisterFontsForURL(f as CFURL, .process, nil) }
    }

    /// Family names inside a font file (a .ttc can hold several).
    static func families(in url: URL) -> [String] {
        let descs = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] ?? []
        var seen: [String] = []
        for d in descs {
            if let f = CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute) as? String, !seen.contains(f) { seen.append(f) }
        }
        return seen
    }

    /// Copies a font file into the library and registers it. Returns its first family name.
    @discardableResult
    static func importFont(_ src: URL) throws -> String? {
        let fams = families(in: src)
        guard !fams.isEmpty else {
            throw NSError(domain: "LyricsOverlay", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "\(src.lastPathComponent) isn't a font file this Mac can read."])
        }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent(src.lastPathComponent)
        if fm.fileExists(atPath: dest.path) {          // same file name: replace it
            CTFontManagerUnregisterFontsForURL(dest as CFURL, .process, nil)
            try fm.removeItem(at: dest)
        }
        try fm.copyItem(at: src, to: dest)
        var err: Unmanaged<CFError>?
        if !CTFontManagerRegisterFontsForURL(dest as CFURL, .process, &err) {
            try? fm.removeItem(at: dest)
            throw err?.takeRetainedValue() as Error? ?? NSError(domain: "LyricsOverlay", code: 2)
        }
        return fams.first
    }

    /// Unregisters the font and moves its file to the Trash.
    static func remove(_ url: URL) throws {
        CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil)
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
}
