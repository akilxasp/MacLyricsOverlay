import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = AppSettings()
    private lazy var model = LyricsModel(settings: settings)
    private var overlay: OverlayWindowController!
    private var settingsWindow: SettingsWindowController!
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        overlay = OverlayWindowController(model: model, settings: settings)
        settingsWindow = SettingsWindowController(settings: settings, model: model)
        setupStatusItem()
        model.start()
        if settings.isFirstLaunch { settingsWindow.show() }
    }

    /// Opening the app again (Finder, Spotlight, Dock) shows the settings window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show()
        return true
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

        let now = NSMenuItem(title: model.track.map { "\($0.title) — \($0.artist)" } ?? "Nothing playing",
                             action: nil, keyEquivalent: "")
        now.isEnabled = false
        menu.addItem(now)
        menu.addItem(.separator())

        menu.addItem(item("Show Lyrics", #selector(toggleShow), on: settings.showOverlay, key: "l"))
        menu.addItem(item("Draggable", #selector(setDraggable), on: !settings.clickThrough))
        menu.addItem(item("Click-Through", #selector(setClickThrough), on: settings.clickThrough))
        menu.addItem(item("Only Show While Playing", #selector(toggleHideWhenIdle), on: settings.hideWhenIdle))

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
        menu.addItem(item("Reload Lyrics", #selector(reload), key: "r"))
        menu.addItem(item("Settings…", #selector(openSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Lyrics Overlay", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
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
    @objc private func openSettings() { settingsWindow.show() }
}
