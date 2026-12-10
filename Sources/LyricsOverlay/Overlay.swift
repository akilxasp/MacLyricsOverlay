import AppKit
import SwiftUI

@MainActor
final class OverlayWindowController {
    private let panel: NSPanel

    var isVisible: Bool { panel.isVisible }

    /// When on, clicks pass through to apps underneath and the overlay can't be dragged.
    var clickThrough = false {
        didSet { panel.ignoresMouseEvents = clickThrough }
    }

    init(model: LyricsModel) {
        let size = NSSize(width: 900, height: 170)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.contentView = DraggableHostingView(rootView: OverlayView(model: model))

        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.midX - size.width / 2, y: screen.minY + 60))
        }
        panel.setFrameAutosaveName("LyricsOverlayPanel")
    }

    func show() { panel.orderFrontRegardless() }
    func hide() { panel.orderOut(nil) }
}

struct OverlayView: View {
    @ObservedObject var model: LyricsModel

    var body: some View {
        VStack(spacing: 6) {
            if model.lines.isEmpty {
                if let t = model.track {
                    Text("\(t.title) · \(t.artist)").font(.system(size: 15, weight: .medium)).opacity(0.7)
                }
                Text(model.status).font(.system(size: 20, weight: .semibold))
            } else {
                line(offset: -1).font(.system(size: 16)).opacity(0.45)
                line(offset: 0).font(.system(size: 28, weight: .bold))
                line(offset: 1).font(.system(size: 16)).opacity(0.45)
            }
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .lineLimit(2)
        .shadow(color: .black.opacity(0.6), radius: 3)
        .padding(.horizontal, 28)
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color.black.opacity(0.45)))
        .animation(.easeInOut(duration: 0.25), value: model.currentIndex)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

/// Lets the borderless panel be dragged from anywhere on the lyrics.
final class DraggableHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { true }
}
