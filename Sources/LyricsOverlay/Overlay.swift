import AppKit
import Combine
import SwiftUI

/// Geometry shared between the SwiftUI view and the window controller.
final class OverlayLayout: @unchecked Sendable {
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
        panel.contentView = OverlayHostingView(rootView: OverlayView(model: model, settings: settings, layout: layout))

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
        hitTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMouseHandling() }
        }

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

private struct PillFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}

struct OverlayView: View {
    @ObservedObject var model: LyricsModel
    @ObservedObject var settings: AppSettings
    let layout: OverlayLayout
    @State private var pillSize: CGSize = .zero
    @State private var dragStart: CGPoint?

    var body: some View {
        GeometryReader { geo in
            let inset = OverlayLayout.inset
            let areaW = geo.size.width - 2 * inset
            let areaH = geo.size.height - 2 * inset
            let boxW = min(settings.lyricsWidth * settings.scale, areaW)
            let freeW = max(0, areaW - boxW)
            let freeH = max(0, areaH - pillSize.height)
            let x = inset + settings.posX * freeW
            let y = inset + settings.posY * freeH
            let posY = settings.posY

            pill
                .background(GeometryReader { p in
                    Color.clear.preference(key: PillFrameKey.self, value: p.frame(in: .named("overlay")))
                })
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
                    }, including: settings.clickThrough ? .none : .all)
                .frame(width: boxW, alignment: Alignment(horizontal: settings.lyricsAlignment.horizontal, vertical: .top))
                // Place by the pill's live size (not a measured value from the last frame),
                // so it can never start outside the screen.
                .alignmentGuide(.leading) { _ in -x }
                .alignmentGuide(.top) { d in -(inset + posY * max(0, areaH - d.height)) }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .coordinateSpace(name: "overlay")
        .onPreferenceChange(PillFrameKey.self) { frame in
            layout.pillFrame = frame
            pillSize = frame.size
        }
    }

    private var pill: some View {
        let k = settings.scale
        let size = settings.fontSize * k
        return VStack(alignment: settings.lyricsAlignment.horizontal, spacing: size * 0.2) {
            if model.lines.isEmpty {
                if let t = model.track {
                    Text("\(t.title) · \(t.artist)").font(.system(size: size * 0.55, weight: .medium)).opacity(0.7)
                }
                Text(model.status).font(.system(size: size * 0.72, weight: .semibold))
            } else {
                let blur = settings.blurContext ? settings.blurAmount * k : 0
                line(offset: -1).font(.system(size: size * 0.57)).opacity(0.45).blur(radius: blur)
                line(offset: 0).font(.system(size: size, weight: .bold))
                line(offset: 1).font(.system(size: size * 0.57)).opacity(0.45).blur(radius: blur)
            }
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(settings.lyricsAlignment.text)
        .lineLimit(2)
        .shadow(color: .black.opacity(0.6), radius: 3 * k)
        .padding(.horizontal, 28 * k)
        .padding(.vertical, 14 * k)
        .background(RoundedRectangle(cornerRadius: 18 * k).fill(Color.black.opacity(settings.backgroundOpacity)))
        .contentShape(RoundedRectangle(cornerRadius: 18 * k))
        .opacity(settings.widgetOpacity)
        .animation(.easeInOut(duration: 0.25), value: model.currentIndex)
    }

    private func line(offset: Int) -> some View {
        let base = model.currentIndex ?? -1
        let i = base + offset
        let text = model.lines.indices.contains(i) ? model.lines[i].text : ""
        return Text(text.isEmpty ? (offset == 0 ? "♪" : " ") : text)
            .id(i)
            .transition(.opacity)
    }
}

/// Takes the first click without activating the app, so dragging works right away.
final class OverlayHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
