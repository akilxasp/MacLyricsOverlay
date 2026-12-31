import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let settings: AppSettings
    private let model: LyricsModel
    private let searchLyrics: () -> Void
    /// Lets the previews pause while the window is closed, minimized or covered.
    private let activity = PreviewActivity()
    private var observers: [NSObjectProtocol] = []

    init(settings: AppSettings, model: LyricsModel, searchLyrics: @escaping () -> Void) {
        self.searchLyrics = searchLyrics
        self.settings = settings
        self.model = model
    }

    func show() {
        if window == nil {
            // An AppKit split view with a real sidebar item: on macOS 26 the sidebar floats as Liquid Glass,
            // on older versions it's the translucent full-height sidebar. Both halves are SwiftUI.
            let split = NSSplitViewController()
            let sidebar = NSSplitViewItem(sidebarWithViewController: NSHostingController(rootView: SettingsSidebar()))
            sidebar.minimumThickness = 180
            sidebar.maximumThickness = 240
            sidebar.canCollapse = false
            let detail = NSHostingController(rootView: SettingsDetail(settings: settings, model: model, activity: activity, searchLyrics: searchLyrics) { [weak self] title in
                self?.window?.title = title
            })
            detail.sizingOptions = [.minSize]
            split.addSplitViewItem(sidebar)
            split.addSplitViewItem(NSSplitViewItem(viewController: detail))

            let w = NSWindow(contentViewController: split)
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.toolbar = NSToolbar(identifier: "LyricsOverlaySettings")
            w.toolbarStyle = .unified
            w.isReleasedWhenClosed = false
            w.title = (UserDefaults.standard.string(forKey: "settingsPane").flatMap(SettingsPane.init) ?? .nowPlaying).title
            w.contentMinSize = NSSize(width: 660, height: 560)
            w.setContentSize(NSSize(width: 760, height: 680))
            w.setFrameAutosaveName("LyricsOverlaySettingsWindow")   // new name: the old one-column frame was 500×760
            if !w.setFrameUsingName("LyricsOverlaySettingsWindow") { w.center() }
            window = w
            let nc = NotificationCenter.default
            let activity = activity
            observers.append(nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { _ in
                MainActor.assumeIsolated { activity.isVisible = w.isVisible && w.occlusionState.contains(.visible) }
            })
            observers.append(nc.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                MainActor.assumeIsolated { activity.isVisible = false }
            })
        }
        settings.refreshLaunchAtLogin()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        activity.isVisible = true
    }
}

enum SettingsPane: String, CaseIterable, Identifiable {
    case nowPlaying, overlay, position, size, text, background, behavior, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .nowPlaying: "Now Playing"
        case .overlay: "Overlay"
        case .position: "Position"
        case .size: "Size"
        case .text: "Text"
        case .background: "Background"
        case .behavior: "Behavior"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .nowPlaying: "music.note"
        case .overlay: "macwindow"
        case .position: "arrow.up.and.down.and.arrow.left.and.right"
        case .size: "arrow.up.left.and.arrow.down.right"
        case .text: "textformat"
        case .background: "circle.lefthalf.filled"
        case .behavior: "gearshape"
        case .about: "info.circle"
        }
    }

    var color: Color {
        switch self {
        case .nowPlaying: .pink
        case .overlay: .blue
        case .position: .green
        case .size: .teal
        case .text: .orange
        case .background: .purple
        case .behavior: .gray
        case .about: .indigo
        }
    }
}

/// The sidebar and the detail share the selected pane through UserDefaults (@AppStorage).
struct SettingsSidebar: View {
    @AppStorage("settingsPane") private var pane: SettingsPane = .nowPlaying

    var body: some View {
        List(SettingsPane.allCases, selection: Binding(get: { pane }, set: { if let p = $0 { pane = p } })) { p in
            Label {
                Text(p.title)
            } icon: {
                Image(systemName: p.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.color.gradient))
            }
            .tag(p)
        }
        .listStyle(.sidebar)
    }
}

struct SettingsDetail: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: LyricsModel
    let activity: PreviewActivity
    let searchLyrics: () -> Void
    let setTitle: (String) -> Void
    @AppStorage("settingsPane") private var pane: SettingsPane = .nowPlaying

    var body: some View {
        detail
            .environmentObject(settings)
            .environmentObject(model)
            .environmentObject(activity)
            .frame(minWidth: 460, minHeight: 500)
            .onAppear { setTitle(pane.title) }
            .onChange(of: pane) { setTitle($0.title) }
    }

    @ViewBuilder private var detail: some View {
        switch pane {
        case .nowPlaying: NowPlayingPane(settings: settings, model: model, searchLyrics: searchLyrics)
        case .overlay: OverlayPane(settings: settings)
        case .position: PositionPane(settings: settings)
        case .size: SizePane(settings: settings)
        case .text: TextPane(settings: settings)
        case .background: BackgroundPane(settings: settings, model: model)
        case .behavior: BehaviorPane(settings: settings)
        case .about: AboutPane()
        }
    }
}

// MARK: Panes

private struct NowPlayingPane: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: LyricsModel
    let searchLyrics: () -> Void

    private var lyricsSummary: String {
        let picked = model.track.flatMap(model.chosenRecord) != nil
        return (model.lines.isEmpty ? model.status : "\(model.lines.count) synced lines") + (picked ? " (picked by you)" : "")
    }

    var body: some View {
        WithPreview(.lyrics) {
        Form {
            Section {
                LabeledContent("Track", value: model.track.map { "\($0.title) — \($0.artist)" } ?? "Nothing playing")
                LabeledContent("Source", value: model.track?.source ?? "–")
                LabeledContent("Lyrics", value: lyricsSummary)
                LabeledContent("Album colors") {
                    if let p = model.palette { PaletteSwatches(colors: p) } else { Text("No artwork").foregroundStyle(.secondary) }
                }
                HStack {
                    Button("Search Lyrics…", action: searchLyrics).secondaryButton()
                    Button("Reload Lyrics & Colors") { model.reloadLyrics() }.secondaryButton()
                }
            }
        }
        .formStyle(.grouped)
        }
    }
}

private struct OverlayPane: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        WithPreview(.overlay) {
        Form {
            ResettableSection("Overlay", onReset: { settings.reset(.overlay) }) {
                Toggle("Show lyrics overlay", isOn: $settings.showOverlay)
                Picker("Mouse", selection: $settings.clickThrough) {
                    Text("Draggable").tag(false)
                    Text("Click-through").tag(true)
                }
                .pickerStyle(.segmented)
                Text(settings.clickThrough
                     ? "Clicks pass through the lyrics to the apps below."
                     : "Drag the lyrics to move them.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        }
    }
}

private struct PositionPane: View {
    @ObservedObject var settings: AppSettings
    @State private var screens: [ScreenInfo] = []

    var body: some View {
        WithPreview(.position) {
        Form {
            ResettableSection("Position", onReset: { settings.reset(.position) }) {
                Picker("Display", selection: $settings.displayID) {
                    Text("Main display").tag(UInt32(0))
                    ForEach(screens) { Text($0.name).tag($0.id) }
                }
                LabeledContent("Presets") {
                    VStack(alignment: .trailing, spacing: 6) {
                        AnchorGrid(selection: settings.positionPreset) { settings.applyPreset($0) }
                        Text(settings.positionPreset?.title ?? "Custom")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                SliderRow(title: "Horizontal", value: $settings.posX, range: 0...1,
                          format: { "\(Int(($0 * 100).rounded()))%" })
                SliderRow(title: "Vertical", value: $settings.posY, range: 0...1,
                          format: { "\(Int(($0 * 100).rounded()))%" })
                Text("0% is the left or top edge, 100% the right or bottom edge.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        }
        .onAppear { screens = ScreenInfo.all() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = ScreenInfo.all()
        }
    }
}

private struct SizePane: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        WithPreview(.lyrics) {
        Form {
            ResettableSection("Size", onReset: { settings.reset(.size) }) {
                SliderRow(title: "Scale", value: $settings.scale, range: 0.5...2, step: 0.05,
                          format: { "\(Int(($0 * 100).rounded()))%" })
                LabeledContent("Scale from") {
                    VStack(alignment: .trailing, spacing: 6) {
                        AnchorGrid(selection: settings.scaleAnchor) { settings.scaleAnchor = $0 }
                        Text("\(settings.scaleAnchor.title) stays put when scaling")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                SliderRow(title: "Lyrics width", value: $settings.lyricsWidth, range: 300...1600, step: 10,
                          format: { "\(Int($0)) pt" })
                SliderRow(title: "Font size", value: $settings.fontSize, range: 14...64, step: 1, format: { "\(Int($0))" })
            }
        }
        .formStyle(.grouped)
        }
    }
}

private struct TextPane: View {
    @ObservedObject var settings: AppSettings
    @State private var showFonts = false
    /// Imported font files and the families in each, read once rather than on every redraw.
    @State private var imported = Self.importedFonts()
    @State private var fontError: String?

    var body: some View {
        WithPreview(.lyrics) {
        Form {
            ResettableSection("Text", onReset: { settings.reset(.text) }) {
                LabeledContent("Font") {
                    Button {
                        showFonts = true
                    } label: {
                        HStack {
                            Text(settings.fontFamily.isEmpty ? "System" : settings.fontFamily)
                                .font(settings.fontFamily.isEmpty ? .body : .custom(settings.fontFamily, size: 13))
                            Image(systemName: "chevron.up.chevron.down").font(.caption2)
                        }
                    }
                    .popover(isPresented: $showFonts, arrowEdge: .bottom) {
                        FontPicker(selection: $settings.fontFamily) { showFonts = false }
                    }
                }
                Picker("Current line weight", selection: $settings.currentLineWeight) {
                    ForEach(FontWeight.allCases) { Text($0.title).tag($0) }
                }
                Picker("Alignment", selection: $settings.lyricsAlignment) {
                    ForEach(LyricsAlignment.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Visible lines", selection: $settings.visibleLines) {
                    ForEach([1, 3, 5], id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Line transition", selection: $settings.scrollLines) {
                    Text("Scroll").tag(true)
                    Text("Fade").tag(false)
                }
                .pickerStyle(.segmented)
                Toggle("Blur other lines", isOn: $settings.blurContext)
                SliderRow(title: "Blur amount", value: $settings.blurAmount, range: 0.5...10, step: 0.5,
                          format: { String(format: "%.1f", $0) })
                    .disabled(!settings.blurContext)
            }

            Section("Text Shadow") {
                Toggle("Drop shadow", isOn: $settings.shadowOn)
                Group {
                    LabeledContent("Position") {
                        HStack(spacing: 8) {
                            NumberField(label: "X", value: $settings.shadowX, range: -20...20)
                            NumberField(label: "Y", value: $settings.shadowY, range: -20...20)
                        }
                    }
                    LabeledContent("Blur") { NumberField(label: "", value: $settings.shadowBlur, range: 0...40) }
                    LabeledContent("Color") {
                        HStack(spacing: 8) {
                            ColorPicker("Shadow color", selection: Binding(
                                get: { Palette.color(hex: settings.shadowColor) ?? .black },
                                set: { settings.shadowColor = Palette.hex($0) }), supportsOpacity: false)
                                .labelsHidden()
                            TextField("Hex", text: Binding(
                                get: { String(settings.shadowColor.dropFirst()) },
                                set: { t in if Palette.color(hex: "#" + t) != nil { settings.shadowColor = "#" + t.uppercased() } }))
                                .textFieldStyle(.roundedBorder).labelsHidden().multilineTextAlignment(.leading).frame(width: 84)
                            NumberField(label: "", value: Binding(get: { settings.shadowOpacity * 100 },
                                                                  set: { settings.shadowOpacity = $0 / 100 }),
                                        range: 0...100, suffix: "%")
                        }
                    }
                }
                .disabled(!settings.shadowOn)
            }

            Section {
                ForEach(imported, id: \.url) { font in
                    let url = font.url, fams = font.families
                    HStack {
                        Text(fams.joined(separator: ", "))
                            .font(fams.first.map { .custom($0, size: 13) } ?? .body)
                        Spacer()
                        Text(url.lastPathComponent).font(.caption).foregroundStyle(.secondary)
                        Button { remove(url, families: fams) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .help("Remove this font (moves the file to the Trash)")
                    }
                }
                HStack {
                    Button("Add Font…", action: addFont).secondaryButton()
                    Spacer()
                    Button("Show in Finder") {
                        try? FileManager.default.createDirectory(at: FontLibrary.folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(FontLibrary.folder)
                    }
                    .buttonStyle(.link)
                }
                if let fontError {
                    Text(fontError).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("Imported Fonts")
            } footer: {
                Text("TrueType and OpenType fonts (.ttf, .otf, .ttc). They are only used by Lyrics Overlay, not installed for other apps.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        }
    }

    private func addFont() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = FontLibrary.fileTypes.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.message = "Choose font files to use for the lyrics"
        guard panel.runModal() == .OK else { return }
        fontError = nil
        var last: String?
        for url in panel.urls {
            do { last = try FontLibrary.importFont(url) ?? last } catch { fontError = error.localizedDescription }
        }
        imported = Self.importedFonts()
        if let last { settings.fontFamily = last }
    }

    private func remove(_ url: URL, families: [String]) {
        do {
            try FontLibrary.remove(url)
            if families.contains(settings.fontFamily) { settings.fontFamily = "" }
            fontError = nil
        } catch {
            fontError = error.localizedDescription
        }
        imported = Self.importedFonts()
    }

    private struct ImportedFont { let url: URL; let families: [String] }

    private static func importedFonts() -> [ImportedFont] {
        FontLibrary.files().map { ImportedFont(url: $0, families: FontLibrary.families(in: $0)) }
    }
}

/// Searchable list of installed and imported font families, each shown in its own font.
struct FontPicker: View {
    @Binding var selection: String
    let done: () -> Void
    @State private var search = ""
    // NSFontManager doesn't always list fonts registered after launch, so add the imported ones.
    private let families = Set(NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }
                               + FontLibrary.files().flatMap(FontLibrary.families(in:)))
        .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

    var body: some View {
        let shown = [""] + families.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search fonts", text: $search)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary))
            .padding(8)
            List(shown, id: \.self) { name in
                Button {
                    selection = name
                    done()
                } label: {
                    HStack {
                        Text(name.isEmpty ? "System" : name)
                            .font(name.isEmpty ? .system(size: 14) : .custom(name, size: 14))
                            .lineLimit(1)
                        Spacer()
                        if name == selection { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(name.isEmpty ? "System" : name)
            }
            .listStyle(.plain)
        }
        .frame(width: 300, height: 380)
        // The popover hangs off a trailing-aligned form row, whose alignment would otherwise leak in.
        .multilineTextAlignment(.leading)
    }
}

private struct BackgroundPane: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: LyricsModel

    var body: some View {
        let halo = settings.backgroundStyle.isGlow
        let ascii = settings.backgroundStyle == .ascii
        WithPreview(.lyrics) {
        Form {
            ResettableSection("Background", onReset: { settings.reset(.background) }) {
                Picker("Style", selection: $settings.backgroundStyle) {
                    ForEach(BackgroundStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if !halo {
                    SliderRow(title: "Pill opacity", value: $settings.backgroundOpacity, range: 0...1, step: 0.01,
                              format: { "\(Int(($0 * 100).rounded()))%" })
                }
                SliderRow(title: "Overlay opacity", value: $settings.widgetOpacity, range: 0.1...1, step: 0.01,
                          format: { "\(Int(($0 * 100).rounded()))%" })
            }

            if halo {
                Section {
                    Picker("Colors", selection: $settings.haloColorSource) {
                        ForEach(HaloColorSource.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    switch settings.haloColorSource {
                    case .preset:
                        PresetGrid(selection: $settings.haloPreset)
                        HStack {
                            Spacer()
                            Button("Customize…") {
                                settings.haloCustomColors = Palette.preset(settings.haloPreset).hex
                                settings.haloColorSource = .custom
                            }
                            .secondaryButton()
                        }
                    case .custom:
                        LabeledContent("Custom colors") {
                            HStack(spacing: 10) {
                                ForEach(0..<4, id: \.self) { i in
                                    ColorPicker("Color \(i + 1)", selection: customColor(i), supportsOpacity: false)
                                        .labelsHidden()
                                }
                            }
                        }
                    case .album:
                        LabeledContent("Album colors") {
                            if let p = model.palette {
                                PaletteSwatches(colors: p)
                            } else {
                                Text("No artwork: using \(Palette.preset(settings.haloPreset).name)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    SliderRow(title: "Intensity", value: $settings.haloOpacity, range: 0.1...1, step: 0.01,
                              format: { "\(Int(($0 * 100).rounded()))%" })
                    SliderRow(title: "Brightness", value: $settings.haloBrightness, range: -1...1, step: 0.05,
                              format: { String(format: "%+.2f", $0) })
                    SliderRow(title: "Contrast", value: $settings.haloContrast, range: 0.5...2, step: 0.05,
                              format: { String(format: "%.2f", $0) })
                    SliderRow(title: "Size", value: $settings.haloSize, range: 1...3, step: 0.1,
                              format: { String(format: "%.1f×", $0) })
                    SliderRow(title: "Blur", value: $settings.haloBlur, range: 0...80, step: 1, format: { "\(Int($0))" })
                    if ascii {
                        SliderRow(title: "Glyph size", value: $settings.asciiGlyphSize, range: 0.5...2, step: 0.05,
                                  format: { String(format: "%.2f×", $0) })
                    }
                    SliderRow(title: "Animation speed", value: $settings.haloSpeed, range: 0...3, step: 0.1,
                              format: { $0 == 0 ? "Still" : String(format: "%.1f×", $0) })
                } header: {
                    Text(ascii ? "ASCII Halo" : "Halo")
                } footer: {
                    Text(ascii
                         ? "The halo drawn as a grid of glowing glyphs: squares where it's brightest, then plus signs, bars and dots toward the edge. Blur softens the faint glow behind the grid. When a track has no artwork, the selected preset is used."
                         : "A soft glow behind the lyrics. Colors are darkened when needed so white text stays readable. When a track has no artwork, the selected preset is used.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        }
    }

    private func customColor(_ i: Int) -> Binding<Color> {
        Binding(
            get: { Palette.color(hex: settings.haloCustomColors[i]) ?? .gray },
            set: { c in
                var all = settings.haloCustomColors
                all[i] = Palette.hex(c)
                settings.haloCustomColors = all
            })
    }
}

private struct BehaviorPane: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        WithPreview(.behavior) {
        Form {
            ResettableSection("Behavior", onReset: { settings.reset(.behavior) }) {
                Toggle("Only show while music is playing", isOn: $settings.hideWhenIdle)
                SliderRow(title: "Hide after", value: $settings.hideDelay, range: 0...60, step: 1, format: { "\(Int($0)) s" })
                    .disabled(!settings.hideWhenIdle)
                Toggle("Launch at login", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.setLaunchAtLogin($0) }))
                if let note = settings.launchNote {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                SliderRow(title: "Lyrics timing", value: $settings.lyricsOffset, range: -2...2, step: 0.1,
                          format: { String(format: "%+.1f s", $0) })
            }
        }
        .formStyle(.grouped)
        }
    }
}

private struct AboutPane: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let b = info?["CFBundleVersion"] as? String ?? "–"
        return "Version \(v) (\(b))"
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text("Lyrics Overlay").font(.title.bold())
            Text(version).foregroundStyle(.secondary)
            Link("github.com/akilxasp/MacLyricsOverlay", destination: URL(string: "https://github.com/akilxasp/MacLyricsOverlay")!)
            Divider().frame(width: 220).padding(.vertical, 6)
            Text("Synced lyrics from LRCLIB, a free, community-run lyrics database.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Link("lrclib.net", destination: URL(string: "https://lrclib.net")!)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PaletteSwatches: View {
    let colors: [Color]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(colors.enumerated()), id: \.offset) { _, c in
                Circle().fill(c).frame(width: 16, height: 16).overlay(Circle().stroke(.black.opacity(0.15)))
            }
        }
    }
}

/// A form section with a "Reset" button in its header.
private struct ResettableSection<Content: View>: View {
    let title: String
    let onReset: () -> Void
    let content: Content
    init(_ title: String, onReset: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.title = title; self.onReset = onReset; self.content = content()
    }
    var body: some View {
        Section { content } header: {
            HStack {
                Text(title)
                Spacer()
                Button("Reset to Defaults", action: onReset)
                    .secondaryButton(fallback: .link)
                    .controlSize(.small)
            }
        }
    }
}

private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    let format: (Double) -> String

    var body: some View {
        // No `step:` on the Slider itself: macOS draws a tick mark per step under the track.
        // Round the value instead.
        let rounded = Binding(
            get: { value },
            set: { v in value = step.map { min(max(($0 * (v / $0).rounded()), range.lowerBound), range.upperBound) } ?? v })
        LabeledContent(title) {
            HStack {
                Slider(value: rounded, in: range)
                Text(format(value)).monospacedDigit().frame(width: 52, alignment: .trailing)
            }
            .frame(width: 240)
        }
    }
}

/// 3×3 grid of presets. `selection` is nil when the current value isn't on a preset.
private struct AnchorGrid: View {
    let selection: Anchor?
    let onPick: (Anchor) -> Void

    var body: some View {
        let all = Anchor.allCases
        let rows = stride(from: 0, to: 9, by: 3).map { Array(all[$0..<$0 + 3]) }
        VStack(spacing: 3) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(row) { a in
                        Button { onPick(a) } label: {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(selection == a ? Color.accentColor : Color.secondary.opacity(0.25))
                                .frame(width: 26, height: 16)
                        }
                        .buttonStyle(.plain)
                        .help(a.title)
                    }
                }
            }
        }
    }
}

enum SecondaryButtonFallback { case bordered, link }

extension View {
    /// Liquid Glass buttons on macOS 26; the older look before that.
    @ViewBuilder func secondaryButton(fallback: SecondaryButtonFallback = .bordered) -> some View {
        if #available(macOS 26.0, *) {
            buttonStyle(.glass)
        } else if fallback == .link {
            buttonStyle(.link).font(.caption)
        } else {
            buttonStyle(.bordered)
        }
    }
}

/// Presets as round chips of their four colors, with names. The selected one gets an accent ring.
private struct PresetGrid: View {
    @Binding var selection: String

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 12) {
            ForEach(Palette.presets) { p in
                Button { selection = p.id } label: {
                    VStack(spacing: 5) {
                        Circle()
                            .fill(AngularGradient(colors: p.colors + [p.colors[0]], center: .center))
                            .frame(width: 34, height: 34)
                            .blur(radius: 1.5)
                            .clipShape(Circle())
                            .padding(3)
                            .overlay(Circle().strokeBorder(selection == p.id ? Color.accentColor : .clear, lineWidth: 2.5))
                        Text(p.name).font(.caption).lineLimit(1)
                            .foregroundStyle(selection == p.id ? .primary : .secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(p.name)
            }
        }
        .padding(.vertical, 4)
    }
}

/// A compact number field like Figma's: an optional label in front, a stepper, arrow keys in the field step by 1.
private struct NumberField: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var suffix = ""

    var body: some View {
        HStack(spacing: 4) {
            if !label.isEmpty { Text(label).foregroundStyle(.secondary).font(.callout) }
            TextField(label, value: Binding(get: { value }, set: { value = min(max($0, range.lowerBound), range.upperBound) }),
                      format: .number.precision(.fractionLength(0...1)))
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .multilineTextAlignment(.leading)
                .frame(width: 52)
            if !suffix.isEmpty { Text(suffix).foregroundStyle(.secondary).font(.callout) }
            Stepper(label, value: $value, in: range, step: 1).labelsHidden()
        }
    }
}
