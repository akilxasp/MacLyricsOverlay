import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = AppSettings()
    private lazy var model = LyricsModel(settings: settings)
    private var overlay: OverlayWindowController!
    private var settingsWindow: SettingsWindowController!
    private var searchWindow: LyricsSearchWindowController!
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        FontLibrary.registerAll()
        overlay = OverlayWindowController(model: model, settings: settings)
        searchWindow = LyricsSearchWindowController(model: model)
        settingsWindow = SettingsWindowController(settings: settings, model: model) { [weak self] in self?.searchWindow.show() }
        setupMainMenu()
        setupStatusItem()
        model.start()
        if settings.isFirstLaunch { settingsWindow.show() }
    }

    /// Opening the app again (Finder, Spotlight, Dock) shows the settings window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show()
        return true
    }

    /// Never visible (the app has no Dock icon), but without it ⌘V, ⌘A, ⌘Z and ⌘W do nothing in the app's windows.
    private func setupMainMenu() {
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu()
        main.addItem(submenu("App", NSMenu()))      // macOS always treats the first menu as the app's
        main.addItem(submenu("File", file))
        main.addItem(submenu("Edit", edit))
        NSApp.mainMenu = main
    }

    // MARK: Menu bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: "Lyrics Overlay")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    /// Rebuilt each time it opens so checkmarks always match the settings.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let now = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        now.attributedTitle = nowPlayingTitle()
        now.isEnabled = false
        if let t = model.track { now.toolTip = "\(t.title) — \(t.artist)" }
        menu.addItem(now)
        menu.addItem(.separator())

        menu.addItem(item("Show Lyrics", #selector(toggleShow), on: settings.showOverlay, key: "l"))
        menu.addItem(item("Draggable", #selector(setDraggable), on: !settings.clickThrough))
        menu.addItem(item("Click-Through", #selector(setClickThrough), on: settings.clickThrough))
        menu.addItem(item("Hide When Idle", #selector(toggleHideWhenIdle), on: settings.hideWhenIdle))

        let display = NSMenu()
        display.addItem(item("Main Display", #selector(pickDisplay(_:)), on: settings.displayID == 0, tag: 0))
        for s in ScreenInfo.all() {
            display.addItem(item(s.name, #selector(pickDisplay(_:)), on: settings.displayID == s.id, tag: Int(s.id)))
        }
        menu.addItem(submenu("Display", display))

        let position = NSMenu()
        for (i, a) in Anchor.allCases.enumerated() {
            position.addItem(item(a.title, #selector(pickAnchor(_:)), on: settings.positionPreset == a, tag: i))
        }
        menu.addItem(submenu("Position", position))

        let opacity = NSMenu()
        for pct in [100, 80, 60, 40, 20] {
            opacity.addItem(item("\(pct)%", #selector(pickOpacity(_:)),
                                 on: Int((settings.widgetOpacity * 100).rounded()) == pct, tag: pct))
        }
        menu.addItem(submenu("Opacity", opacity))

        let scale = NSMenu()
        for pct in [50, 75, 100, 125, 150, 200] {
            scale.addItem(item("\(pct)%", #selector(pickScale(_:)),
                               on: Int((settings.scale * 100).rounded()) == pct, tag: pct))
        }
        menu.addItem(submenu("Scale", scale))

        menu.addItem(.separator())
        menu.addItem(item("Launch at Login", #selector(toggleLaunchAtLogin), on: settings.launchAtLogin))
        menu.addItem(item("Search Lyrics…", #selector(searchLyrics), key: "f"))
        menu.addItem(item("Reload Lyrics & Colors", #selector(reload), key: "r"))
        menu.addItem(item("Settings…", #selector(openSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    /// Track title (semibold) over artist (small, secondary), each cut to fit 150 pt so the menu stays about as narrow as its other items.
    private func nowPlayingTitle() -> NSAttributedString {
        let titleFont = NSFont.menuFont(ofSize: 0)
        let semibold = NSFont.systemFont(ofSize: titleFont.pointSize, weight: .semibold)
        guard let t = model.track else {
            return NSAttributedString(string: "Nothing playing", attributes: [.font: titleFont])
        }
        let small = NSFont.menuFont(ofSize: NSFont.smallSystemFontSize)
        let out = NSMutableAttributedString(string: Self.fit(t.title, font: semibold), attributes: [.font: semibold])
        if !t.artist.isEmpty {
            out.append(NSAttributedString(string: "\n" + Self.fit(t.artist, font: small),
                                          attributes: [.font: small, .foregroundColor: NSColor.secondaryLabelColor]))
        }
        return out
    }

    /// Shortens `s` at a word boundary (or mid-word if one word is too long) until it fits `width`.
    static func fit(_ s: String, font: NSFont, width: CGFloat = 150) -> String {
        func w(_ x: String) -> CGFloat { NSAttributedString(string: x, attributes: [.font: font]).size().width }
        guard w(s) > width else { return s }
        var words = s.split(separator: " ").map(String.init)
        while words.count > 1 && w(words.joined(separator: " ") + "…") > width { words.removeLast() }
        var cut = words.joined(separator: " ").trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        while cut.count > 1 && w(cut + "…") > width { cut.removeLast() }
        return cut + "…"
    }

    private func item(_ title: String, _ action: Selector, on: Bool? = nil, key: String = "", tag: Int = 0) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: key)
        it.target = self
        it.tag = tag
        if let on { it.state = on ? .on : .off }
        return it
    }

    private func submenu(_ title: String, _ sub: NSMenu) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        it.submenu = sub
        return it
    }

    @objc private func toggleShow() { settings.showOverlay.toggle() }
    @objc private func setDraggable() { settings.clickThrough = false }
    @objc private func setClickThrough() { settings.clickThrough = true }
    @objc private func toggleHideWhenIdle() { settings.hideWhenIdle.toggle() }
    @objc private func toggleLaunchAtLogin() { settings.setLaunchAtLogin(!settings.launchAtLogin) }
    @objc private func pickDisplay(_ sender: NSMenuItem) { settings.displayID = UInt32(sender.tag) }
    @objc private func pickAnchor(_ sender: NSMenuItem) { settings.applyPreset(Anchor.allCases[sender.tag]) }
    @objc private func pickOpacity(_ sender: NSMenuItem) { settings.widgetOpacity = Double(sender.tag) / 100 }
    @objc private func pickScale(_ sender: NSMenuItem) { settings.scale = Double(sender.tag) / 100 }
    @objc private func reload() { model.reloadLyrics() }
    @objc private func searchLyrics() { searchWindow.show() }
    @objc private func openSettings() { settingsWindow.show() }
}
