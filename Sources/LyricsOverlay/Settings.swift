import AppKit
import SwiftUI
import ServiceManagement

/// A point on a 3×3 grid. Used for position presets and for the scale anchor.
enum Anchor: String, CaseIterable, Identifiable {
    case topLeft, topCenter, topRight
    case middleLeft, center, middleRight
    case bottomLeft, bottomCenter, bottomRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .topLeft: "Top Left"
        case .topCenter: "Top Center"
        case .topRight: "Top Right"
        case .middleLeft: "Middle Left"
        case .center: "Center"
        case .middleRight: "Middle Right"
        case .bottomLeft: "Bottom Left"
        case .bottomCenter: "Bottom Center"
        case .bottomRight: "Bottom Right"
        }
    }

    /// 0 = left, 0.5 = center, 1 = right
    var x: Double {
        switch self {
        case .topLeft, .middleLeft, .bottomLeft: 0
        case .topRight, .middleRight, .bottomRight: 1
        default: 0.5
        }
    }

    /// 0 = top, 0.5 = middle, 1 = bottom
    var y: Double {
        switch self {
        case .topLeft, .topCenter, .topRight: 0
        case .bottomLeft, .bottomCenter, .bottomRight: 1
        default: 0.5
        }
    }

    /// The preset matching a position, if it sits exactly on one.
    static func matching(x: Double, y: Double) -> Anchor? {
        allCases.first { abs($0.x - x) < 0.001 && abs($0.y - y) < 0.001 }
    }
}

enum LyricsAlignment: String, CaseIterable, Identifiable {
    case left, center, right
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var text: TextAlignment { switch self { case .left: .leading; case .center: .center; case .right: .trailing } }
    var horizontal: HorizontalAlignment { switch self { case .left: .leading; case .center: .center; case .right: .trailing } }
}

struct ScreenInfo: Identifiable, Hashable {
    let id: UInt32
    let name: String

    static func all() -> [ScreenInfo] {
        NSScreen.screens.map { ScreenInfo(id: $0.displayID, name: $0.localizedName) }
    }
}

extension NSScreen {
    var displayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

/// All user settings, saved to UserDefaults. Shared by the overlay, menu bar and settings window.
@MainActor
final class AppSettings: ObservableObject {
    private let d = UserDefaults.standard

    @Published var showOverlay: Bool { didSet { d.set(showOverlay, forKey: "showOverlay") } }
    /// true: clicks pass through to apps below. false: the overlay can be dragged.
    @Published var clickThrough: Bool { didSet { d.set(clickThrough, forKey: "clickThrough") } }
    /// 0 means "the main display".
    @Published var displayID: UInt32 { didSet { d.set(Int(displayID), forKey: "displayID") } }
    /// Horizontal position on the display: 0 = left edge, 1 = right edge.
    @Published var posX: Double { didSet { d.set(posX, forKey: "posX") } }
    /// Vertical position on the display: 0 = top edge, 1 = bottom edge.
    @Published var posY: Double { didSet { d.set(posY, forKey: "posY") } }
    /// Size multiplier for the whole widget.
    @Published var scale: Double {
        didSet {
            d.set(scale, forKey: "scale")
            if oldValue != scale { onScaleChange?(oldValue, scale) }
        }
    }
    /// The point of the widget that stays put when scale changes.
    @Published var scaleAnchor: Anchor { didSet { d.set(scaleAnchor.rawValue, forKey: "scaleAnchor") } }
    /// Width of the lyrics area at scale 1. Lines wrap inside it and align to its left, center or right.
    @Published var lyricsWidth: Double { didSet { d.set(lyricsWidth, forKey: "lyricsWidth") } }
    @Published var blurContext: Bool { didSet { d.set(blurContext, forKey: "blurContext") } }
    /// Blur radius for the previous and next lines, at scale 1.
    @Published var blurAmount: Double { didSet { d.set(blurAmount, forKey: "blurAmount") } }
    @Published var lyricsAlignment: LyricsAlignment { didSet { d.set(lyricsAlignment.rawValue, forKey: "lyricsAlignment") } }
    @Published var fontSize: Double { didSet { d.set(fontSize, forKey: "fontSize") } }
    @Published var backgroundOpacity: Double { didSet { d.set(backgroundOpacity, forKey: "backgroundOpacity") } }
    @Published var widgetOpacity: Double { didSet { d.set(widgetOpacity, forKey: "widgetOpacity") } }
    @Published var hideWhenIdle: Bool { didSet { d.set(hideWhenIdle, forKey: "hideWhenIdle") } }
    /// Seconds to wait after playback stops before hiding.
    @Published var hideDelay: Double { didSet { d.set(hideDelay, forKey: "hideDelay") } }
    /// Shift lyrics earlier (+) or later (-) in seconds.
    @Published var lyricsOffset: Double { didSet { d.set(lyricsOffset, forKey: "lyricsOffset") } }

    @Published private(set) var launchAtLogin = false
    @Published private(set) var launchNote: String?

    static let defaultValues: [String: Any] = [
        "showOverlay": true, "clickThrough": false,
        "displayID": 0, "posX": 0.5, "posY": 1.0,
        "scale": 1.0, "scaleAnchor": Anchor.center.rawValue, "lyricsWidth": 800.0, "fontSize": 28.0,
        "lyricsAlignment": "center", "blurContext": false, "blurAmount": 3.0,
        "backgroundOpacity": 0.45, "widgetOpacity": 1.0,
        "hideWhenIdle": true, "hideDelay": 5.0, "lyricsOffset": 0.3
    ]

    let isFirstLaunch: Bool
    /// Set by the overlay so it can keep the scale anchor fixed. Args: old scale, new scale.
    var onScaleChange: ((Double, Double) -> Void)?

    init() {
        // One-time move of settings from the old bundle ID (local.lyricsoverlay).
        if d.object(forKey: "hasLaunched") == nil, let old = UserDefaults(suiteName: "local.lyricsoverlay") {
            for k in Array(Self.defaultValues.keys) + ["hasLaunched"] {
                if let v = old.object(forKey: k) { d.set(v, forKey: k) }
            }
        }
        d.register(defaults: Self.defaultValues)
        isFirstLaunch = !d.bool(forKey: "hasLaunched")
        d.set(true, forKey: "hasLaunched")

        showOverlay = d.bool(forKey: "showOverlay")
        clickThrough = d.bool(forKey: "clickThrough")
        displayID = UInt32(clamping: d.integer(forKey: "displayID"))
        posX = d.double(forKey: "posX")
        posY = d.double(forKey: "posY")
        scale = d.double(forKey: "scale")
        scaleAnchor = Anchor(rawValue: d.string(forKey: "scaleAnchor") ?? "") ?? .center
        fontSize = d.double(forKey: "fontSize")
        lyricsWidth = d.double(forKey: "lyricsWidth")
        blurContext = d.bool(forKey: "blurContext")
        blurAmount = d.double(forKey: "blurAmount")
        lyricsAlignment = LyricsAlignment(rawValue: d.string(forKey: "lyricsAlignment") ?? "") ?? .center
        backgroundOpacity = d.double(forKey: "backgroundOpacity")
        widgetOpacity = d.double(forKey: "widgetOpacity")
        hideWhenIdle = d.bool(forKey: "hideWhenIdle")
        hideDelay = d.double(forKey: "hideDelay")
        lyricsOffset = d.double(forKey: "lyricsOffset")
        refreshLaunchAtLogin()
    }

    var positionPreset: Anchor? { Anchor.matching(x: posX, y: posY) }

    func applyPreset(_ a: Anchor) {
        posX = a.x
        posY = a.y
    }

    enum ResetGroup { case overlay, position, size, lyrics, behavior }

    /// Puts one settings section back to its defaults (launch at login is left alone).
    func reset(_ section: ResetGroup) {
        func b(_ k: String) -> Bool { Self.defaultValues[k] as! Bool }
        func n(_ k: String) -> Double { Self.defaultValues[k] as! Double }
        func s(_ k: String) -> String { Self.defaultValues[k] as! String }
        switch section {
        case .overlay:
            showOverlay = b("showOverlay"); clickThrough = b("clickThrough")
        case .position:
            displayID = 0; posX = n("posX"); posY = n("posY")
        case .size:
            let keep = onScaleChange
            onScaleChange = nil          // a reset shouldn't nudge the position
            scale = n("scale")
            onScaleChange = keep
            scaleAnchor = Anchor(rawValue: s("scaleAnchor")) ?? .center
            lyricsWidth = n("lyricsWidth"); fontSize = n("fontSize")
        case .lyrics:
            lyricsAlignment = LyricsAlignment(rawValue: s("lyricsAlignment")) ?? .center
            blurContext = b("blurContext"); blurAmount = n("blurAmount")
            backgroundOpacity = n("backgroundOpacity"); widgetOpacity = n("widgetOpacity")
        case .behavior:
            hideWhenIdle = b("hideWhenIdle"); hideDelay = n("hideDelay"); lyricsOffset = n("lyricsOffset")
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            launchNote = error.localizedDescription
        }
        refreshLaunchAtLogin()
    }

    func refreshLaunchAtLogin() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled || status == .requiresApproval
        if status == .requiresApproval {
            launchNote = "Approve Lyrics Overlay in System Settings > General > Login Items."
        } else if status == .enabled {
            launchNote = nil
        }
    }
}
