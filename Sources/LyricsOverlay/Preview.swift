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
    @State private var tick = 0
    /// Height of the lyrics pill at drawing scale 1, measured, for fitting it in the banner.
    @State private var unitHeight: CGFloat = 0

    /// Position draws a whole display, so it gets more room.
    private var height: CGFloat { kind == .position ? 260 : 200 }
    /// "light", "dark", or "" to follow the window's appearance.
    @AppStorage("previewBackdrop") private var backdropChoice = ""
    @Environment(\.colorScheme) private var colorScheme
    private var light: Bool { backdropChoice.isEmpty ? colorScheme == .light : backdropChoice == "light" }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                neutralBackdrop
                switch kind {
                case .position: PositionPreview(light: light)
                default: lyrics(in: geo.size)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the lyrics overlay")
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(light ? .black.opacity(0.08) : .white.opacity(0.1)))
        .overlay(alignment: .top) {
            Text("Preview")
                .font(.caption.weight(.semibold))
                .foregroundStyle(light ? .black.opacity(0.55) : .white.opacity(0.7))
                .padding(.top, 8)
        }
        .overlay(alignment: .topTrailing) { backdropToggle.padding(8) }
        .task(id: activity.isVisible) {
            // One timer for the demo lines and the behavior demo, only while the window is on screen.
            // Position has no running animations: its lyrics only change with the real track.
            guard activity.isVisible, kind != .position else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(DemoLyrics.step * 1e9))
                if Task.isCancelled { break }
                if model.lines.isEmpty || kind == .behavior { tick += 1 }
            }
        }
    }

    // MARK: Backdrop

    /// A plain gray surface, dark or light, so the lyrics are judged on their own (and stay readable
    /// over both). Light is a mid-light gray: white text on near-white would only show the shadow.
    private var neutralBackdrop: some View {
        LinearGradient(colors: light ? [Color(white: 0.80), Color(white: 0.72)] : [Color(white: 0.20), Color(white: 0.13)],
                       startPoint: .top, endPoint: .bottom)
            .animation(.easeInOut(duration: 0.3), value: light)
    }

    private var backdropToggle: some View {
        Picker("Backdrop", selection: Binding(get: { light }, set: { backdropChoice = $0 ? "light" : "dark" })) {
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
            .foregroundStyle(light ? .black.opacity(0.55) : .white.opacity(0.7))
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

    static func targetScreen(_ id: UInt32) -> NSScreen? {
        if id != 0, let s = NSScreen.screens.first(where: { $0.displayID == id }) { return s }
        return NSScreen.main ?? NSScreen.screens.first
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
