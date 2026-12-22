import AppKit
import Combine
import SwiftUI

/// Geometry shared between the SwiftUI view and the window controller.
final class OverlayLayout: ObservableObject, @unchecked Sendable {
    /// Published so the halo can pause while the overlay is hidden.
    @Published var isShown = false
    /// Where the visible lyrics pill is, in the panel's top-left-origin coordinates.
    var pillFrame: CGRect = .zero
    var isDragging = false
    static let inset: CGFloat = 12
}

/// A transparent panel that covers the chosen display's visible area. The lyrics are drawn
/// inside it at the saved position, and only the lyrics themselves take mouse clicks.
@MainActor
final class OverlayWindowController: NSObject {
    private let panel: NSPanel
    private let model: LyricsModel
    private let settings: AppSettings
    private let layout = OverlayLayout()
    private var cancellables = Set<AnyCancellable>()
    private var hideTask: Task<Void, Never>?
    private var hitTimer: Timer?
    private var lastDisplayID: UInt32?
    private(set) var isShown = false

    init(model: LyricsModel, settings: AppSettings) {
        self.model = model
        self.settings = settings
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0
        panel.contentView = OverlayHostingView(rootView: OverlayRoot(model: model, settings: settings, layout: layout))

        settings.onScaleChange = { [weak self] old, new in self?.keepScaleAnchor(old: old, new: new) }

        // objectWillChange fires before the value changes, so hop to the next run loop pass.
        settings.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.applySettings() } }
            .store(in: &cancellables)
        model.$isPlaying
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.updateVisibility() } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.coverScreen() } }
            .store(in: &cancellables)

        // Only the lyrics pill should catch the mouse; everywhere else clicks fall through.
        hitTimer = LyricsModel.commonTimer(1.0 / 30) { [weak self] in self?.updateMouseHandling() }

        coverScreen()
        applySettings()
    }

    // MARK: Settings

    private func applySettings() {
        if settings.displayID != lastDisplayID { coverScreen() }
        updateMouseHandling()
        updateVisibility()
    }

    private func targetScreen() -> NSScreen {
        if settings.displayID != 0,
           let s = NSScreen.screens.first(where: { $0.displayID == settings.displayID }) { return s }
        return NSScreen.main ?? NSScreen.screens[0]
    }

    private func coverScreen() {
        lastDisplayID = settings.displayID
        panel.setFrame(targetScreen().visibleFrame, display: true)
    }

    private func updateMouseHandling() {
        let ignore: Bool
        if settings.clickThrough || !isShown {
            ignore = true
        } else if layout.isDragging {
            ignore = false
        } else {
            let r = layout.pillFrame
            let f = panel.frame
            let onScreen = NSRect(x: f.minX + r.minX, y: f.maxY - r.maxY, width: r.width, height: r.height)
            ignore = !onScreen.contains(NSEvent.mouseLocation)
        }
        if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
    }

    /// Adjusts the position so the scale anchor point of the lyrics area stays put on screen.
    private func keepScaleAnchor(old: Double, new: Double) {
        guard old > 0, layout.pillFrame.height > 0 else { return }
        let a = settings.scaleAnchor
        let areaW = panel.frame.width - 2 * OverlayLayout.inset
        let areaH = panel.frame.height - 2 * OverlayLayout.inset
        let w0 = min(settings.lyricsWidth * old, areaW), w1 = min(settings.lyricsWidth * new, areaW)
        let h0 = layout.pillFrame.height, h1 = h0 * new / old

        func shift(_ pos: Double, _ free0: Double, _ free1: Double, _ s0: Double, _ s1: Double, _ f: Double) -> Double {
            guard free1 > 0 else { return pos }
            let point = pos * max(0, free0) + f * s0
            return min(max((point - f * s1) / free1, 0), 1)
        }
        settings.posX = shift(settings.posX, areaW - w0, areaW - w1, w0, w1, a.x)
        settings.posY = shift(settings.posY, areaH - h0, areaH - h1, h0, h1, a.y)
    }

    // MARK: Visibility

    func updateVisibility() {
        guard settings.showOverlay else {
            hideTask?.cancel(); hideTask = nil
            setShown(false)
            return
        }
        if !settings.hideWhenIdle || model.isPlaying {
            hideTask?.cancel(); hideTask = nil
            setShown(true)
        } else if isShown && hideTask == nil {
            let delay = settings.hideDelay
            hideTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                self.hideTask = nil
                if !self.model.isPlaying { self.setShown(false) }
            }
        }
    }

    private func setShown(_ show: Bool) {
        guard show != isShown else { return }
        isShown = show
        layout.isShown = show
        if show {
            coverScreen()
            panel.orderFrontRegardless()
        }
        let panel = panel
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.35
            panel.animator().alphaValue = show ? 1 : 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                if let self, !self.isShown { self.panel.orderOut(nil) }
            }
        })
    }
}

/// What the lyrics view shows: the synced lines and the current one, or a status message.
/// The overlay fills it from the player; the settings preview can fill it with demo lines.
struct LyricsContent: Equatable {
    var lines: [LyricLine]
    var currentIndex: Int?
    /// "Title · Artist", shown above the status while there are no lines.
    var trackLine: String?
    var status: String

    @MainActor init(model: LyricsModel) {
        lines = model.lines
        currentIndex = model.currentIndex
        trackLine = model.track.map { "\($0.title) · \($0.artist)" }
        status = model.status
    }

    init(lines: [LyricLine], currentIndex: Int?, trackLine: String? = nil, status: String = "") {
        self.lines = lines
        self.currentIndex = currentIndex
        self.trackLine = trackLine
        self.status = status
    }
}

/// The floating overlay's content view: observes the player and hands its lyrics to OverlayView.
struct OverlayRoot: View {
    @ObservedObject var model: LyricsModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var layout: OverlayLayout

    var body: some View {
        OverlayView(settings: settings, layout: layout, content: LyricsContent(model: model),
                    albumPalette: model.palette, draggable: !settings.clickThrough, haloPaused: !layout.isShown)
    }
}

/// The lyrics placed on a display-sized area at the saved position, draggable to move them.
/// `fit` draws the whole thing smaller than the real screen (1 for the overlay panel).
struct OverlayView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var layout: OverlayLayout
    let content: LyricsContent
    let albumPalette: [Color]?
    /// Drawing size relative to the real screen: 1 for the overlay itself.
    var fit: Double = 1
    let draggable: Bool
    let haloPaused: Bool
    @State private var pillSize: CGSize = .zero
    @State private var dragStart: CGPoint?

    var body: some View {
        GeometryReader { geo in
            let inset = OverlayLayout.inset * fit
            let areaW = geo.size.width - 2 * inset
            let areaH = geo.size.height - 2 * inset
            let boxW = min(settings.lyricsWidth * settings.scale * fit, areaW)
            let freeW = max(0, areaW - boxW)
            let freeH = max(0, areaH - pillSize.height)
            let x = inset + settings.posX * freeW
            let y = inset + settings.posY * freeH
            let posY = settings.posY

            LyricsPill(settings: settings, content: content, albumPalette: albumPalette,
                       scale: settings.scale * fit, haloPaused: haloPaused)
                // Report where the pill is, for mouse hit-testing. (A PreferenceKey here stopped updating
                // when built with the macOS 26+ SDK, so the pill never took clicks and couldn't be dragged.)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("overlay")) } action: { frame in
                    layout.pillFrame = frame
                    pillSize = frame.size
                }
                .gesture(DragGesture(coordinateSpace: .named("overlay"))
                    .onChanged { g in
                        layout.isDragging = true
                        let start = dragStart ?? CGPoint(x: x, y: y)
                        if dragStart == nil { dragStart = start }
                        if freeW > 0 { settings.posX = min(max((start.x + g.translation.width - inset) / freeW, 0), 1) }
                        if freeH > 0 { settings.posY = min(max((start.y + g.translation.height - inset) / freeH, 0), 1) }
                    }
                    .onEnded { _ in
                        dragStart = nil
                        layout.isDragging = false
                    }, including: draggable ? .all : .none)
                .frame(width: boxW, alignment: Alignment(horizontal: settings.lyricsAlignment.horizontal, vertical: .top))
                // Place by the pill's live size (not a measured value from the last frame),
                // so it can never start outside the screen.
                .alignmentGuide(.leading) { _ in -x }
                .alignmentGuide(.top) { d in -(inset + posY * max(0, areaH - d.height)) }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .coordinateSpace(name: "overlay")
    }
}

/// The lyrics themselves with their Solid or Halo background, text style, shadow and opacity.
/// The one place the overlay's look is defined: the overlay and every settings preview draw this view.
/// `scale` is the full drawing scale (the Scale setting, times the preview's fit).
struct LyricsPill: View {
    @ObservedObject var settings: AppSettings
    let content: LyricsContent
    let albumPalette: [Color]?
    let scale: Double
    let haloPaused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let k: Double = scale
        let size: Double = settings.fontSize * k
        let shadowColor: Color = (Palette.color(hex: settings.shadowColor) ?? .black)
            .opacity(settings.shadowOn ? settings.shadowOpacity : 0)
        return VStack(alignment: settings.lyricsAlignment.horizontal, spacing: size * 0.2) {
            if content.lines.isEmpty {
                if let t = content.trackLine {
                    Text(t).font(font(size * 0.55, .medium)).opacity(0.7)
                }
                Text(content.status).font(font(size * 0.72, .semibold))
            } else {
                LyricColumn(settings: settings, lines: content.lines, currentIndex: content.currentIndex, size: size,
                            blur: settings.blurContext ? settings.blurAmount * k : 0,
                            scroll: settings.scrollLines && !reduceMotion)
            }
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(settings.lyricsAlignment.text)
        .lineLimit(2)
        .shadow(color: shadowColor, radius: settings.shadowBlur / 2 * k, x: settings.shadowX * k, y: settings.shadowY * k)
        .padding(.horizontal, 28 * k)
        .padding(.vertical, 14 * k)
        .background(background)
        .contentShape(RoundedRectangle(cornerRadius: 18 * k))
        .opacity(settings.widgetOpacity)
    }

    /// The pill's height with synced lines, worked out from the settings the way LyricColumn lays them out
    /// (a line is about 1.2 × the font size). For drawings too small to measure, like the Position preview.
    @MainActor static func estimatedHeight(settings: AppSettings, scale k: Double) -> Double {
        let size = settings.fontSize * k
        let one = size * 1.2, gap = size * 0.3
        let rest = one * LyricColumn.small + gap
        let pad = rest * 0.6
        let r = Double(settings.visibleLines / 2)
        return 2 * one + 2 * r * rest + 2 * pad + 2 * 14 * k
    }

    private func font(_ size: Double, _ weight: Font.Weight = .regular) -> Font {
        settings.fontFamily.isEmpty ? .system(size: size, weight: weight) : .custom(settings.fontFamily, size: size).weight(weight)
    }

    @ViewBuilder private var background: some View {
        let k = scale
        if settings.backgroundStyle.isGlow {
            // Halo styles have no pill: the halo sits right behind the text.
            GeometryReader { g in
                let palette = settings.haloColors(album: albumPalette)
                Group {
                    if settings.backgroundStyle == .ascii {
                        GlyphHaloBackground(palette: palette, speed: settings.haloSpeed, blur: settings.haloBlur * k,
                                            cell: settings.fontSize * k * 0.6 * settings.asciiGlyphSize,
                                            paused: haloPaused)
                    } else {
                        BlobBackground(palette: palette, speed: settings.haloSpeed, blur: settings.haloBlur * k,
                                       paused: haloPaused)
                    }
                }
                // At least 35% as tall as it is wide, so wide lyrics still get a roundish halo.
                .frame(width: g.size.width * settings.haloSize,
                       height: max(g.size.height, g.size.width * 0.35) * settings.haloSize)
                .position(x: g.size.width / 2, y: g.size.height / 2)
                .opacity(settings.haloOpacity)
            }
        } else {
            RoundedRectangle(cornerRadius: 18 * k).fill(Color.black.opacity(settings.backgroundOpacity))
        }
    }
}

/// The lyric lines. Every row is laid out once at the current line's font and only moved, scaled,
/// dimmed and blurred (GPU work) when the line changes, so text never re-wraps mid-animation.
/// The column has a fixed height, so the pill or halo doesn't resize either.
private struct LyricColumn: View {
    @ObservedObject var settings: AppSettings
    let lines: [LyricLine]
    let currentIndex: Int?
    let size: Double
    let blur: Double
    let scroll: Bool
    @State private var heights: [Int: CGFloat] = [:]
    @State private var oneLine: CGFloat = 0

    static let small = 0.6           // scale of the other lines

    var body: some View {
        let base = currentIndex ?? -1
        let r = settings.visibleLines / 2
        let one = oneLine > 0 ? oneLine : size * 1.2
        let gap = size * 0.3
        let rest = one * Self.small + gap                       // a context line's slot
        let pad = rest * 0.6                               // fade-out margin above and below
        let height = 2 * one + 2 * Double(r) * rest + 2 * pad  // room for a current line wrapped to 2 lines
        let ax = settings.lyricsAlignment.unitX
        let h = { (i: Int) in heights[i] ?? one }
        let curTop = pad + Double(r) * rest + (2 * one - h(base)) / 2

        ZStack(alignment: Alignment(horizontal: settings.lyricsAlignment.horizontal, vertical: .top)) {
            // Measures one line of text for the fixed height.
            Text("Ag").hidden()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { oneLine = $0 }
            ForEach(base - r - 1...base + r + 1, id: \.self) { i in
                let d = i - base
                let y: Double = d == 0 ? curTop
                    : d > 0 ? curTop + h(base) + gap + (base + 1..<i).reduce(0) { $0 + h($1) * Self.small + gap }
                    : curTop - (i..<base).reduce(0) { $0 + h($1) * Self.small + gap }
                let text = lines.indices.contains(i) ? lines[i].text : ""
                Text(text.isEmpty ? (d == 0 ? "♪" : " ") : text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: Alignment(horizontal: settings.lyricsAlignment.horizontal, vertical: .top))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[i] = $0 }
                    .scaleEffect(d == 0 ? 1 : Self.small, anchor: UnitPoint(x: ax, y: 0))
                    .opacity(d == 0 ? 1 : abs(d) == 1 ? 0.5 : abs(d) <= r ? 0.25 : 0)
                    .blur(radius: d == 0 ? 0 : blur)
                    .offset(y: y)
                    .id(scroll ? "\(i)" : "\(i)@\(d)")      // Fade: rows are replaced, not moved
                    .transition(.opacity)
            }
        }
        .font(settings.fontFamily.isEmpty ? .system(size: size, weight: settings.currentLineWeight.weight)
              : .custom(settings.fontFamily, size: size).weight(settings.currentLineWeight.weight))
        .frame(height: height, alignment: .top)
        // Rows scrolling in and out fade at the edges instead of being cut.
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: pad / height),
                                     .init(color: .black, location: 1 - pad / height), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .animation(scroll ? .spring(response: 0.5, dampingFraction: 0.86) : .easeInOut(duration: 0.25), value: base)
    }
}

/// Takes the first click without activating the app, so dragging works right away.
final class OverlayHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
