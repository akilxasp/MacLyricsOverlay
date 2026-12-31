import AppKit
import Combine
import SwiftUI

/// The state of the Search Lyrics window: which song it picks lyrics for, the search text and its results.
@MainActor
final class LyricsSearch: ObservableObject {
    enum Phase { case idle, searching, done, failed }

    /// The song a choice is saved for. It stays put when the player moves on to the next song, so a
    /// slow decision never lands on the wrong one.
    @Published private(set) var target: Track?
    @Published var query = "" { didSet { if query != oldValue { schedule(after: 0.4) } } }
    @Published private(set) var results: [LyricsRecord] = []
    @Published var selection: Int?
    @Published private(set) var phase = Phase.idle
    @Published private(set) var saveError: String?

    let model: LyricsModel
    /// Nothing is searched while the window is closed.
    var isWindowOpen: () -> Bool = { false }
    private let fetch: (String) async -> [LyricsRecord]?
    private var task: Task<Void, Never>?
    private var trackWatch: AnyCancellable?

    /// `fetch` is replaceable for tests; normally it asks LRCLIB.
    init(model: LyricsModel, fetch: ((String) async -> [LyricsRecord]?)? = nil) {
        self.model = model
        let service = model.service
        self.fetch = fetch ?? { await service.search(text: $0) }
        // Opened with nothing playing: take the first song that comes along.
        trackWatch = model.$track.sink { [weak self] t in
            if let self, self.isWindowOpen(), self.target == nil, let t { self.aim(at: t) }
        }
    }

    var selected: LyricsRecord? { results.first { $0.id == selection } }

    /// The player is on another song than the one being picked for.
    var playerMovedOn: Bool { model.track.map { $0.songKey != target?.songKey } ?? false }

    /// The entry in use for the target song, picked or automatic.
    var recordInUse: Int? {
        guard let target else { return nil }
        return model.chosenRecord(for: target)?.id ?? (playerMovedOn ? nil : model.recordID)
    }

    var hasChoice: Bool { target.flatMap(model.chosenRecord) != nil }

    /// Points the window at the playing song. Does nothing if it already is, so results and scrolling survive.
    func aimAtPlayer() {
        if let t = model.track, t.songKey != target?.songKey { aim(at: t) }
        else if phase == .failed { searchNow() }
    }

    private func aim(at t: Track) {
        target = t
        saveError = nil
        results = []
        selection = nil
        query = "\(LyricsService.cleanTitle(t.title)) \(t.artist)".trimmingCharacters(in: .whitespaces)
        searchNow()
    }

    func searchNow() { schedule(after: 0) }

    /// Waits for a pause in typing, then searches. A newer search always replaces an older one.
    private func schedule(after delay: Double) {
        task?.cancel()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            results = []; selection = nil; phase = .idle
            return
        }
        phase = .searching
        task = Task { [weak self, fetch] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1e9)) }
            guard !Task.isCancelled else { return }
            let found = await fetch(text)
            guard let self, !Task.isCancelled else { return }
            self.results = Self.ranked(found ?? [], inUse: self.recordInUse, songLength: self.target?.duration)
            self.phase = found == nil ? .failed : .done
            let ids = self.results.map(\.id)
            if self.selection.map(ids.contains) != true {
                self.selection = self.recordInUse.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
            }
        }
    }

    /// The entry in use, then entries as long as the song, then other lengths, then those the overlay
    /// can't show. LRCLIB's order within each group.
    static func ranked(_ list: [LyricsRecord], inUse: Int?, songLength: Double?) -> [LyricsRecord] {
        func group(_ r: LyricsRecord) -> Int {
            r.id == inUse ? 0 : !r.isUsable ? 3 : r.fits(songLength) ? 1 : 2
        }
        return (0...3).flatMap { g in list.filter { group($0) == g } }
    }

    func use(_ r: LyricsRecord) {
        guard r.isUsable, r.id != model.chosenRecord(for: target)?.id else { return }
        save(r)
    }

    func useAutomatic() { save(nil) }

    private func save(_ r: LyricsRecord?) {
        guard let target else { return }
        do {
            try model.choose(r, for: target)
            saveError = nil
        } catch {
            saveError = "Couldn't save, so this lasts until you quit: \(error.localizedDescription)"
        }
        objectWillChange.send()
    }
}

private extension LyricsModel {
    func chosenRecord(for t: Track?) -> LyricsRecord? { t.flatMap { chosenRecord(for: $0) } }
}

extension LyricsRecord {
    /// The overlay can only show timed lyrics, or that a song is instrumental.
    var isUsable: Bool { syncedLyrics?.isEmpty == false || instrumental == true }

    /// Lyrics made for another length are usually out of sync.
    func fits(_ songLength: Double?) -> Bool {
        guard let duration, let songLength, songLength > 0 else { return false }
        return abs(duration - songLength) <= 2
    }
}

@MainActor
final class LyricsSearchWindowController {
    private var window: NSWindow?
    private let search: LyricsSearch

    init(model: LyricsModel) {
        search = LyricsSearch(model: model)
        search.isWindowOpen = { [weak self] in self?.window?.isVisible == true }
    }

    func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: LyricsSearchView(search: search, model: search.model)))
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.title = "Search Lyrics"
            w.isReleasedWhenClosed = false
            w.contentMinSize = NSSize(width: 640, height: 400)
            w.setContentSize(NSSize(width: 760, height: 520))
            w.setFrameAutosaveName("LyricsOverlaySearchWindow")
            if !w.setFrameUsingName("LyricsOverlaySearchWindow") { w.center() }
            window = w
        }
        search.aimAtPlayer()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct LyricsSearchView: View {
    @ObservedObject var search: LyricsSearch
    @ObservedObject var model: LyricsModel
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            field.padding(12)
            Divider()
            HStack(spacing: 0) {
                list.frame(width: 320)
                Divider()
                ZStack { preview }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            footer.padding(.horizontal, 16).padding(.vertical, 12)
        }
        .frame(minWidth: 640, minHeight: 400)
        .onAppear { fieldFocused = true }
    }

    private var field: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Song, artist or album", text: $search.query)
                .textFieldStyle(.plain)
                .focused($fieldFocused)
                .onSubmit { search.searchNow() }
            ZStack {
                if search.phase == .searching {
                    ProgressView().controlSize(.small)
                } else if !search.query.isEmpty {
                    Button { search.query = ""; fieldFocused = true } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityLabel("Clear search")
                }
            }
            .frame(width: 16, height: 16)
        }
        .font(.system(size: 14))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary))
    }

    // MARK: Results

    private var list: some View {
        List(search.results, selection: $search.selection) { r in
            ResultRow(record: r, inUse: r.id == search.recordInUse, songLength: search.target?.duration)
        }
        .listStyle(.inset)
        // Double-click or Return on a row uses it.
        .contextMenu(forSelectionType: Int.self) { _ in } primaryAction: { ids in
            if let r = search.results.first(where: { ids.contains($0.id) }) { search.use(r) }
        }
        // Old results stay in place, dimmed, until the new ones arrive.
        .opacity(search.phase == .searching ? 0.5 : 1)
        .overlay { if search.results.isEmpty { emptyNote } }
        .animation(.easeOut(duration: 0.15), value: search.phase)
    }

    @ViewBuilder private var emptyNote: some View {
        switch search.phase {
        case .idle: note("Search LRCLIB by song, artist or album")
        case .searching: note("Searching LRCLIB…")
        case .done: note("No results. Try fewer words, or only the title.")
        case .failed:
            VStack(spacing: 10) {
                note("Can't reach LRCLIB")
                Button("Try Again") { search.searchNow() }.secondaryButton()
            }
        }
    }

    private func note(_ s: String) -> some View {
        Text(s).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(24)
    }

    // MARK: Preview

    @ViewBuilder private var preview: some View {
        if let r = search.selected {
            RecordPreview(record: r, time: search.playerMovedOn || model.track == nil ? nil : { model.lyricsTime })
                .id(r.id)
        } else if !search.results.isEmpty {
            note("Select a result to read its lyrics")
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if let t = search.target {
                    Text(t.artist.isEmpty ? t.title : "\(t.title) · \(t.artist)").fontWeight(.medium).lineLimit(1)
                        .help("Lyrics are picked for this song")
                }
                Text(footnote).font(.caption)
                    .foregroundStyle(search.saveError == nil ? Color.secondary : .red)
                    .lineLimit(search.saveError == nil ? 1 : 2)
            }
            Spacer(minLength: 12)
            if search.playerMovedOn {
                Button("Switch to Playing Song") { search.aimAtPlayer() }.secondaryButton()
            }
            if search.hasChoice {
                Button("Use Automatic Match") { search.useAutomatic() }.secondaryButton()
            }
            let inUse = search.selection != nil && search.selection == search.recordInUse
            Button(inUse ? "In Use" : "Use These Lyrics") { search.selected.map(search.use) }
                .buttonStyle(.borderedProminent)
                .disabled(inUse || search.target == nil || search.selected?.isUsable != true)
        }
    }

    private var footnote: String {
        if let e = search.saveError { return e }
        if search.target == nil { return "Play a song to pick lyrics for it" }
        if let r = search.selected, !r.isUsable { return "These lyrics have no timing, so the overlay can't show them" }
        if search.playerMovedOn { return "Not playing now. Your pick shows next time." }
        return search.hasChoice ? "Showing the lyrics you picked, every time this song plays" : "Your pick is remembered for this song"
    }
}

private struct ResultRow: View {
    let record: LyricsRecord
    let inUse: Bool
    let songLength: Double?

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.trackName ?? "Untitled").lineLimit(1)
                Text([record.artistName, record.albumName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 4) {
                    if inUse {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                            .accessibilityLabel("In use")
                    }
                    if let d = record.duration { Text(clock(d)).monospacedDigit() }
                }
                .font(.callout)
                if let tag { Text(tag).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, 4)
        .opacity(record.isUsable ? 1 : 0.55)
        .help([record.trackName, record.artistName, record.albumName].compactMap { $0 }.joined(separator: "\n"))
    }

    private var tag: String? {
        if !record.isUsable { return "Not synced" }
        if record.syncedLyrics?.isEmpty != false { return "Instrumental" }
        return record.fits(songLength) ? "Same length" : nil
    }
}

/// An entry's lyrics. While its song plays, the line that would be showing now is highlighted, so
/// the timing can be judged before picking.
private struct RecordPreview: View {
    let record: LyricsRecord
    let time: (() -> Double)?
    private let lines: [LyricLine]
    private let plain: String

    init(record: LyricsRecord, time: (() -> Double)?) {
        self.record = record
        self.time = time
        if case .synced(let l) = record.result { lines = l } else { lines = [] }
        plain = record.plainLyrics ?? ""
    }

    var body: some View {
        if lines.isEmpty {
            if plain.isEmpty {
                Text(record.instrumental == true ? "♪ Instrumental ♪" : "No lyrics in this entry").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    Text(plain).textSelection(.enabled).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                }
            }
        } else {
            TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                let now = time?()
                TimedLines(lines: lines, current: now.flatMap { t in lines.lastIndex { $0.time <= t } })
                    .equatable()
            }
        }
    }
}

private struct TimedLines: View, Equatable {
    let lines: [LyricLine]
    let current: Int?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(lines) { l in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(clock(l.time)).font(.caption).monospacedDigit().foregroundStyle(.tertiary)
                                .frame(width: 34, alignment: .trailing)
                            Text(l.text.isEmpty ? "♪" : l.text)
                                .foregroundStyle(l.id == current ? Color.accentColor : .primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .id(l.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            // Start at the line playing now; after that, scrolling is the reader's.
            .onAppear { if let current { proxy.scrollTo(current, anchor: .center) } }
        }
        .animation(.easeOut(duration: 0.2), value: current)
    }
}

/// 200.4 -> "3:20"
private func clock(_ seconds: Double) -> String {
    let s = Int(seconds.rounded(.down))
    return String(format: "%d:%02d", s / 60, s % 60)
}
