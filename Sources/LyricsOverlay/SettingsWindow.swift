import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let settings: AppSettings
    private let model: LyricsModel

    init(settings: AppSettings, model: LyricsModel) {
        self.settings = settings
        self.model = model
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(settings: settings, model: model))
            let w = NSWindow(contentViewController: host)
            w.title = "Lyrics Overlay"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.setFrameAutosaveName("LyricsOverlaySettings")
            if !w.setFrameUsingName("LyricsOverlaySettings") { w.center() }
            window = w
        }
        settings.refreshLaunchAtLogin()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: LyricsModel
    @State private var screens: [ScreenInfo] = []

    var body: some View {
        Form {
            Section("Now Playing") {
                LabeledContent("Track", value: model.track.map { "\($0.title) — \($0.artist)" } ?? "Nothing playing")
                LabeledContent("Source", value: model.track?.source ?? "–")
                LabeledContent("Lyrics", value: model.lines.isEmpty ? model.status : "\(model.lines.count) synced lines")
                Button("Reload Lyrics") { model.reloadLyrics() }
            }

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
                SliderRow(title: "Font size", value: $settings.fontSize, range: 14...64, format: { "\(Int($0))" })
            }

            ResettableSection("Lyrics", onReset: { settings.reset(.lyrics) }) {
                Picker("Alignment", selection: $settings.lyricsAlignment) {
                    ForEach(LyricsAlignment.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Blur previous and next lines", isOn: $settings.blurContext)
                SliderRow(title: "Blur amount", value: $settings.blurAmount, range: 0.5...10, step: 0.5,
                          format: { String(format: "%.1f", $0) })
                    .disabled(!settings.blurContext)
                SliderRow(title: "Background opacity", value: $settings.backgroundOpacity, range: 0...1, format: { "\(Int($0 * 100))%" })
                SliderRow(title: "Overlay opacity", value: $settings.widgetOpacity, range: 0.1...1, format: { "\(Int($0 * 100))%" })
            }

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
        .frame(width: 500, height: 760)
        .onAppear { screens = ScreenInfo.all() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = ScreenInfo.all()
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
                Button("Reset to Defaults", action: onReset).buttonStyle(.link).font(.caption)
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
        LabeledContent(title) {
            HStack {
                if let step {
                    Slider(value: $value, in: range, step: step)
                } else {
                    Slider(value: $value, in: range)
                }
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
                            RoundedRectangle(cornerRadius: 3)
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
