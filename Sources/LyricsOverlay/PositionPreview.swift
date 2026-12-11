import AppKit
import ImageIO
import SwiftUI

/// The Position pane's preview: the chosen display drawn as a monitor, with its own wallpaper, menu bar and
/// Dock, and the lyrics block at its true size and place. Drag the block (or click anywhere on the screen)
/// to move the real overlay; it snaps to the nine presets.
struct PositionPreview: View {
    let light: Bool
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: LyricsModel
    @State private var screens = NSScreen.screens.count
    @State private var wallpaper: NSImage?
    @State private var dragging = false
    /// Where in the block the drag started, so it doesn't jump under the pointer.
    @State private var grab: CGPoint?
    @State private var snapped: Anchor?

    /// Within this many points (in the preview) of a preset, the block snaps to it.
    private static let snap: CGFloat = 5

    var body: some View {
        let screen = PreviewHeader.targetScreen(settings.displayID)
        GeometryReader { geo in
            let frame = screen?.frame ?? CGRect(x: 0, y: 0, width: 1512, height: 982)
            let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1512, height: 949)
            let roomW = geo.size.width - 40
            let roomH = geo.size.height - 30 - 30   // "Preview" above, the readout below
            let fit = min(roomW / frame.width, roomH / frame.height)

            VStack(spacing: 8) {
                Spacer(minLength: 24)
                monitor(frame: frame, visible: visible, fit: fit)
                readout(screen)
                    .padding(.bottom, 10)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .task(id: wallpaperKey(screen)) { await loadWallpaper(screen) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = NSScreen.screens.count
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)) { _ in
            Task { await loadWallpaper(PreviewHeader.targetScreen(settings.displayID), force: true) }
        }
    }

    // MARK: Monitor

    private func monitor(frame: CGRect, visible: CGRect, fit: CGFloat) -> some View {
        let w = frame.width * fit, h = frame.height * fit
        // The overlay covers the visible frame: below the menu bar, beside the Dock.
        let area = CGRect(x: (visible.minX - frame.minX) * fit, y: (frame.maxY - visible.maxY) * fit,
                          width: visible.width * fit, height: visible.height * fit)
        let menuBar = max(2.5, (frame.maxY - visible.maxY) * fit)

        return ZStack(alignment: .topLeading) {
            // Sized explicitly: an aspect-filled picture would otherwise grow the stack and shift everything.
            wallpaperView.frame(width: w, height: h).clipped()
            // Menu bar
            Rectangle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                .overlay(Rectangle().fill(.white.opacity(0.08)))
                .frame(width: w, height: menuBar)
            dockHint(frame: frame, visible: visible, fit: fit)
            if dragging { guides(area: area, fit: fit) }
            block(area: area, fit: fit)
        }
        .frame(width: w, height: h)
        .contentShape(Rectangle())
        .gesture(moveGesture(area: area, fit: fit))
        // A display tile like System Settings > Wallpaper: rounded, a hairline border, a soft shadow.
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(light ? .black.opacity(0.15) : .white.opacity(0.18), lineWidth: 0.5))
        .shadow(color: .black.opacity(light ? 0.2 : 0.4), radius: 8, y: 3)
        .help("Drag the lyrics, or click where they should go")
    }

    @ViewBuilder private var wallpaperView: some View {
        if let wallpaper {
            Image(nsImage: wallpaper).resizable().aspectRatio(contentMode: .fill)
        } else {
            LinearGradient(colors: [Color(red: 0.23, green: 0.27, blue: 0.36), Color(red: 0.10, green: 0.11, blue: 0.16)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    /// A faint Dock where the visible frame leaves room for one (bottom, left or right).
    @ViewBuilder private func dockHint(frame: CGRect, visible: CGRect, fit: CGFloat) -> some View {
        let bottom = (visible.minY - frame.minY) * fit
        let left = (visible.minX - frame.minX) * fit
        let right = (frame.maxX - visible.maxX) * fit
        let w = frame.width * fit, h = frame.height * fit
        let dock = RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(.white.opacity(0.28))
        if bottom > 1.5 {
            dock.frame(width: w * 0.45, height: max(2, bottom - 2))
                .offset(x: w * 0.275, y: h - bottom + 1)
        } else if left > 1.5 {
            dock.frame(width: max(2, left - 2), height: h * 0.5).offset(x: 1, y: h * 0.25)
        } else if right > 1.5 {
            dock.frame(width: max(2, right - 2), height: h * 0.5).offset(x: w - right + 1, y: h * 0.25)
        }
    }

    // MARK: Lyrics block

    /// The block's size and top-left in the preview: the same placement math as the overlay.
    private func layout(area: CGRect, fit: CGFloat) -> (box: CGSize, origin: CGPoint, free: CGSize, inset: CGFloat) {
        let inset = OverlayLayout.inset * fit
        let areaW = area.width - 2 * inset, areaH = area.height - 2 * inset
        let k = settings.scale * fit
        let boxW = min(settings.lyricsWidth * k, areaW)
        let boxH = min(LyricsPill.estimatedHeight(settings: settings, scale: k), areaH)
        let free = CGSize(width: max(0, areaW - boxW), height: max(0, areaH - boxH))
        let origin = CGPoint(x: area.minX + inset + settings.posX * free.width,
                             y: area.minY + inset + settings.posY * free.height)
        return (CGSize(width: boxW, height: boxH), origin, free, inset)
    }

    private func block(area: CGRect, fit: CGFloat) -> some View {
        let l = layout(area: area, fit: fit)
        let box = l.box
        return ZStack(alignment: .bottom) {
            LyricsMiniature(settings: settings, albumPalette: model.palette)
                .frame(width: box.width, height: box.height)
            if box.width < 40 {
                callout.fixedSize().offset(y: -box.height - 6)
            }
        }
        .frame(width: box.width, height: box.height)
        .offset(x: l.origin.x, y: l.origin.y)
        .animation(dragging ? nil : .spring(response: 0.3, dampingFraction: 0.85), value: settings.posX)
        .animation(dragging ? nil : .spring(response: 0.3, dampingFraction: 0.85), value: settings.posY)
    }

    /// The current line, magnified: the block itself is too small to read.
    private var callout: some View {
        let text = model.lines.isEmpty ? DemoLyrics.lines[0].text
            : model.currentIndex.flatMap { model.lines.indices.contains($0) ? model.lines[$0].text : nil } ?? "♪"
        let font: Font = settings.fontFamily.isEmpty
            ? .system(size: 11, weight: settings.currentLineWeight.weight)
            : .custom(settings.fontFamily, size: 11).weight(settings.currentLineWeight.weight)
        return Text(text.isEmpty ? "♪" : text)
            .font(font)
            .foregroundStyle(.white)
            .lineLimit(1)
            .frame(maxWidth: 180)
            .shadow(color: (Palette.color(hex: settings.shadowColor) ?? .black).opacity(settings.shadowOn ? settings.shadowOpacity : 0),
                    radius: 1.5, y: 0.5)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(.black.opacity(0.6)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
            .allowsHitTesting(false)
    }

    /// Lines through the nine preset positions, shown while dragging.
    private func guides(area: CGRect, fit: CGFloat) -> some View {
        let l = layout(area: area, fit: fit)
        let xs = [0, 0.5, 1].map { area.minX + l.inset + $0 * l.free.width + l.box.width / 2 }
        let ys = [0, 0.5, 1].map { area.minY + l.inset + $0 * l.free.height + l.box.height / 2 }
        return Path { p in
            for x in xs { p.move(to: CGPoint(x: x, y: area.minY)); p.addLine(to: CGPoint(x: x, y: area.maxY)) }
            for y in ys { p.move(to: CGPoint(x: area.minX, y: y)); p.addLine(to: CGPoint(x: area.maxX, y: y)) }
        }
        .stroke(.white.opacity(0.35), style: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
        .allowsHitTesting(false)
    }

    // MARK: Moving

    /// Dragging the block moves it; pressing on empty screen first jumps the block there.
    private func moveGesture(area: CGRect, fit: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                let l = layout(area: area, fit: fit)
                if grab == nil {
                    let rect = CGRect(origin: l.origin, size: l.box)
                    grab = rect.contains(g.startLocation)
                        ? CGPoint(x: g.startLocation.x - l.origin.x, y: g.startLocation.y - l.origin.y)
                        : CGPoint(x: l.box.width / 2, y: l.box.height / 2)
                    dragging = true
                }
                guard let grab else { return }
                var x = l.free.width > 0 ? (g.location.x - grab.x - area.minX - l.inset) / l.free.width : settings.posX
                var y = l.free.height > 0 ? (g.location.y - grab.y - area.minY - l.inset) / l.free.height : settings.posY
                x = min(max(x, 0), 1); y = min(max(y, 0), 1)
                // Snap to a preset when within a few points of it.
                let near = Anchor.allCases.first {
                    abs(($0.x - x) * l.free.width) < Self.snap && abs(($0.y - y) * l.free.height) < Self.snap
                }
                if let near { x = near.x; y = near.y }
                if near != snapped {
                    snapped = near
                    if near != nil { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
                }
                if settings.posX != x { settings.posX = x }
                if settings.posY != y { settings.posY = y }
            }
            .onEnded { _ in
                grab = nil
                dragging = false
                snapped = nil
            }
    }

    // MARK: Readout

    private func readout(_ screen: NSScreen?) -> some View {
        let preset = settings.positionPreset?.title ?? "Custom"
        let pct = { (v: Double) in "\(Int((v * 100).rounded()))%" }
        return Text("\(preset) · \(pct(settings.posX)), \(pct(settings.posY)) · \(screen?.localizedName ?? "Main display")")
            .font(.caption.monospacedDigit())
            .foregroundStyle(light ? .black.opacity(0.6) : .white.opacity(0.75))
            .lineLimit(1)
    }

    // MARK: Wallpaper

    private func wallpaperKey(_ screen: NSScreen?) -> String {
        guard let screen else { return "" }
        return "\(screen.displayID)|\(screens)|\(NSWorkspace.shared.desktopImageURL(for: screen)?.path ?? "")"
    }

    private func loadWallpaper(_ screen: NSScreen?, force: Bool = false) async {
        guard let screen, let url = NSWorkspace.shared.desktopImageURL(for: screen) else { wallpaper = nil; return }
        wallpaper = await WallpaperCache.thumbnail(url)
    }
}

/// Desktop pictures, decoded once as small thumbnails.
enum WallpaperCache {
    @MainActor private static var cache: [URL: NSImage] = [:]

    @MainActor static func thumbnail(_ url: URL) async -> NSImage? {
        if let hit = cache[url] { return hit }
        let image = await Task.detached(priority: .utility) { () -> NSImage? in
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceThumbnailMaxPixelSize: 1000]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }.value
        if let image { cache[url] = image }
        return image
    }
}

/// The lyrics block drawn small: its real background (pill or halo, in the real colors) with three line
/// bars in place of text, the middle one brighter, aligned like the lyrics, and an accent outline.
struct LyricsMiniature: View {
    @ObservedObject var settings: AppSettings
    let albumPalette: [Color]?

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let bar = max(1.5, h * 0.11)
            let a = settings.lyricsAlignment
            ZStack {
                background(w: w, h: h)
                VStack(alignment: a.horizontal, spacing: max(1.5, h * 0.09)) {
                    ForEach([-1, 0, 1], id: \.self) { d in
                        Capsule()
                            .fill(.white.opacity(d == 0 ? 0.95 : 0.4))
                            .frame(width: (w - 2 * pad(w)) * (d == 0 ? 0.7 : 0.5), height: d == 0 ? bar : bar * 0.7)
                    }
                }
                .frame(maxWidth: .infinity, alignment: Alignment(horizontal: a.horizontal, vertical: .center))
                .padding(.horizontal, pad(w))
            }
            .opacity(settings.widgetOpacity)
            .overlay(RoundedRectangle(cornerRadius: min(4, h / 3), style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 1))
        }
    }

    private func pad(_ w: CGFloat) -> CGFloat { min(w * 0.12, 8) }

    @ViewBuilder private func background(w: CGFloat, h: CGFloat) -> some View {
        if settings.backgroundStyle == .halo {
            let c = settings.haloColors(album: albumPalette)
            Ellipse()
                .fill(RadialGradient(colors: c + [c.last ?? .clear], center: .center, startRadius: 0, endRadius: max(w, h) * 0.6))
                .frame(width: w * settings.haloSize, height: max(h, w * 0.35) * settings.haloSize)
                .blur(radius: max(2, min(w, h) * 0.15))
                .opacity(settings.haloOpacity)
                .frame(width: w, height: h)
        } else {
            RoundedRectangle(cornerRadius: min(4, h / 3), style: .continuous)
                .fill(Color.black.opacity(max(0.3, settings.backgroundOpacity)))
        }
    }
}
