import AppKit
import SwiftUI

/// Whether the settings window is on screen. Previews stop their demo timer and halo animation when it isn't.
@MainActor
final class PreviewActivity: ObservableObject {
    @Published var isVisible = false
}

/// Lines for the preview while nothing with synced lyrics is playing.
enum DemoLyrics {
    static let trackLine = "Demo Track · Lyrics Overlay"
    static let lines: [LyricLine] = [
        "Streetlights hum a quiet tune",
        "I'm counting windows on the way home",
        "Every color softens into blue",
        "and the night keeps time for me",
        "One more chorus, one more mile",
        "till the morning finds the sound",
    ].enumerated().map { LyricLine(id: $0.offset, time: Double($0.offset) * 2.5, text: $0.element) }
    /// Seconds per demo line.
    static let step = 2.5
}

/// A banner at the top of a settings pane that draws the overlay as it looks with the current settings.
/// Every control writes to AppSettings, which this view observes, so changes show up as they're made.
struct PreviewHeader: View {
    enum Kind {
        /// The lyrics on their own, as on screen (Now Playing, Size, Text, Background).
        case lyrics
        /// The lyrics with a hint of how the mouse behaves, and hidden when the overlay is off.
        case overlay
        /// A small copy of the chosen display with the lyrics at their position. Drag them to move.
        case position
        /// Playback starting and stopping, and the overlay hiding when idle.
        case behavior
    }

    let kind: Kind
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: LyricsModel
    @EnvironmentObject private var activity: PreviewActivity
    @AppStorage("previewLightBackdrop") private var light = false
    @State private var tick = 0
    /// Height of the lyrics pill at drawing scale 1, measured, for fitting it in the banner.
    @State private var unitHeight: CGFloat = 0
    @StateObject private var miniLayout = OverlayLayout()

    static let height: CGFloat = 200

    var body: some View {
        GeometryReader { geo in
            ZStack {
                backdrop
                switch kind {
                case .position: miniScreen(in: geo.size)
                default: lyrics(in: geo.size)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: Self.height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the lyrics overlay")
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1)))
        .overlay(alignment: .top) {
            Text("Preview")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.8))
                .shadow(color: .black.opacity(0.3), radius: 2)
                .padding(.top, 8)
        }
        .overlay(alignment: .topTrailing) { backdropToggle.padding(8) }
        .task(id: activity.isVisible) {
            // One timer for the demo lines and the behavior demo, only while the window is on screen.
            guard activity.isVisible else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(DemoLyrics.step * 1e9))
                if Task.isCancelled { break }
                if model.lines.isEmpty || kind == .behavior { tick += 1 }
            }
        }
    }

    // MARK: Backdrop

    /// A softly blurred gradient of the current palette, dimmed (or lightened) like a wallpaper.
    private var backdrop: some View {
        let c = settings.baseColors(album: model.palette)
        let at = { (i: Int) in c[i % c.count] }
        // Overlapping soft gradients rather than a blur: blurring a gradient costs GPU time on every
        // redraw and leaves dark, blocky edges.
        return ZStack {
            LinearGradient(colors: [at(0), at(1)], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(stops: [.init(color: at(2), location: 0), .init(color: at(2).opacity(0.5), location: 0.45),
                                   .init(color: at(2).opacity(0), location: 1)],
                           center: UnitPoint(x: 0.1, y: 0.9), startRadius: 0, endRadius: 360)
            RadialGradient(stops: [.init(color: at(3), location: 0), .init(color: at(3).opacity(0.5), location: 0.45),
                                   .init(color: at(3).opacity(0), location: 1)],
                           center: UnitPoint(x: 0.9, y: 0.1), startRadius: 0, endRadius: 340)
        }
        .overlay(light ? Color.white.opacity(0.45) : Color.black.opacity(0.35))
        .animation(.easeInOut(duration: 0.4), value: light)
    }

    private var backdropToggle: some View {
        Picker("Backdrop", selection: $light) {
            Image(systemName: "moon.fill").help("Dark backdrop").tag(false)
            Image(systemName: "sun.max.fill").help("Light backdrop").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.mini)
        .frame(width: 64)
        .help("Check readability over a dark or a light wallpaper")
    }

    // MARK: Content

    private var playing: Bool { kind != .behavior || tick % 4 < 2 }

    private var content: LyricsContent {
        // Behavior always uses the demo, whose playback it can stop and start.
        if !model.lines.isEmpty && kind != .behavior { return LyricsContent(model: model) }
        // Behavior: the lines stop advancing while "paused".
        let step = kind == .behavior ? tick / 4 * 2 + min(tick % 4, 1) : tick
        return LyricsContent(lines: DemoLyrics.lines, currentIndex: step % DemoLyrics.lines.count,
                             trackLine: DemoLyrics.trackLine)
    }

    private var caption: String? {
        switch kind {
        case .lyrics, .position: nil
        case .overlay:
            !settings.showOverlay ? "Overlay is off"
                : settings.clickThrough ? "Clicks pass through to the apps below" : "Drag the lyrics to move them"
        case .behavior:
            playing ? "Playing"
                : !settings.hideWhenIdle ? "Paused · lyrics stay on screen"
                : "Paused · hides after \(Int(settings.hideDelay)) s"
        }
    }

    /// Lyrics centered in the banner, shrunk (keeping proportions) to fit. The fit is worked out for
    /// Scale 100% or the current scale, whichever is larger, so below 100% the Scale slider visibly
    /// grows and shrinks the preview; above it the preview stays put and the caption says how much
    /// smaller than the overlay it's drawn.
    private func lyrics(in size: CGSize) -> some View {
        let reference = max(settings.scale, 1)
        let roomW = size.width - 32, roomH = size.height - 54
        var fit = min(1, roomW / (settings.lyricsWidth * reference))
        if unitHeight > 0 { fit = min(fit, roomH / (unitHeight * reference)) }
        let k = settings.scale * fit
        let hidden = kind == .overlay && !settings.showOverlay
        let idle = kind == .behavior && !playing && settings.hideWhenIdle && tick % 4 == 3

        return VStack(spacing: 6) {
            Spacer(minLength: 0)
            LyricsPill(settings: settings, content: content, albumPalette: model.palette,
                       scale: k, haloPaused: !activity.isVisible)
                .frame(width: settings.lyricsWidth * k,
                       alignment: Alignment(horizontal: settings.lyricsAlignment.horizontal, vertical: .top))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                    if k > 0 { unitHeight = h / k }
                }
                .overlay { if kind == .overlay && !hidden { mouseHint } }
                .opacity(hidden ? 0.2 : idle ? 0 : 1)
                .animation(.easeInOut(duration: 0.35), value: idle)
            Spacer(minLength: 0)
            HStack {
                if let caption { Text(caption) }
                Spacer()
                Text(fit > 0.995 ? "Actual size" : "\(Int((fit * 100).rounded()))% of actual size")
                    .help("The preview is drawn smaller than the overlay. Scale \(Int((settings.scale * 100).rounded()))%.")
            }
            .font(.caption2)
            .foregroundStyle(.white.opacity(0.75))
            .shadow(color: .black.opacity(0.35), radius: 2)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .padding(.top, 24)
        .frame(width: size.width, height: size.height)
    }

    /// A hand when the lyrics can be dragged, an arrow when clicks go through them.
    private var mouseHint: some View {
        let drag = !settings.clickThrough
        return Image(systemName: drag ? "hand.point.up.left.fill" : "cursorarrow")
            .font(.system(size: 16))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
            // Next to the current line, as if the pointer were over the lyrics.
            .offset(x: 18 + settings.fontSize * settings.scale * 0.8, y: 10)
            .transition(.opacity)
            .id(drag)
    }

    // MARK: Position

    /// The chosen display drawn small, with a menu bar and the lyrics at their saved position.
    private func miniScreen(in size: CGSize) -> some View {
        let screen = Self.targetScreen(settings.displayID)
        let frame = screen?.frame ?? CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1512, height: 949)
        let fit = min((size.width - 48) / frame.width, (size.height - 64) / frame.height)
        let menuBar = max(2, (frame.maxY - visible.maxY) * fit)
        let c = settings.baseColors(album: model.palette)

        return VStack(spacing: 6) {
            Spacer(minLength: 0)
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [c[0 % c.count], c[1 % c.count], c[2 % c.count]],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Color.black.opacity(light ? 0.05 : 0.35))
                Rectangle().fill(.white.opacity(0.35)).frame(height: menuBar)
                OverlayView(settings: settings, layout: miniLayout, content: content, albumPalette: model.palette,
                            fit: fit, draggable: true, haloPaused: !activity.isVisible)
                    .frame(width: visible.width * fit, height: visible.height * fit)
                    .offset(x: (visible.minX - frame.minX) * fit, y: (frame.maxY - visible.maxY) * fit)
            }
            .frame(width: frame.width * fit, height: frame.height * fit)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.black.opacity(0.5), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
            .help("Drag the lyrics to move them")
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                MiniAnchorGrid(selection: settings.positionPreset)
                Text(settings.positionPreset?.title ?? "Custom position")
                Spacer()
                Text(screen?.localizedName ?? "Main display").lineLimit(1)
            }
            .font(.caption2)
            .foregroundStyle(.white.opacity(0.8))
            .shadow(color: .black.opacity(0.35), radius: 2)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .padding(.top, 24)
        .frame(width: size.width, height: size.height)
    }

    static func targetScreen(_ id: UInt32) -> NSScreen? {
        if id != 0, let s = NSScreen.screens.first(where: { $0.displayID == id }) { return s }
        return NSScreen.main ?? NSScreen.screens.first
    }
}

/// A tiny 3×3 dot grid showing which position preset is in use, if any.
private struct MiniAnchorGrid: View {
    let selection: Anchor?

    var body: some View {
        let all = Anchor.allCases
        VStack(spacing: 1.5) {
            ForEach(0..<3, id: \.self) { r in
                HStack(spacing: 1.5) {
                    ForEach(0..<3, id: \.self) { c in
                        RoundedRectangle(cornerRadius: 1)
                            .fill(selection == all[r * 3 + c] ? Color.white : Color.white.opacity(0.3))
                            .frame(width: 5, height: 3.5)
                    }
                }
            }
        }
    }
}

/// Puts the preview banner above a pane's form.
struct WithPreview<Content: View>: View {
    let kind: PreviewHeader.Kind
    let content: Content

    init(_ kind: PreviewHeader.Kind, @ViewBuilder content: () -> Content) {
        self.kind = kind
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            PreviewHeader(kind: kind)
                .padding(.horizontal, 20)
                .padding(.top, 10)
            content
        }
    }
}
