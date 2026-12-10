import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = LyricsModel()
    private var overlay: OverlayWindowController!
    private var statusItem: NSStatusItem!
    private var toggleItem: NSMenuItem!
    private var lockItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        overlay = OverlayWindowController(model: model)
        overlay.show()
        setupStatusItem()
        model.start()
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "music.note.list", accessibilityDescription: "Lyrics Overlay")

        let menu = NSMenu()
        toggleItem = NSMenuItem(title: "Hide Lyrics", action: #selector(toggleOverlay), keyEquivalent: "l")
        lockItem = NSMenuItem(title: "Click-Through (lock position)", action: #selector(toggleLock), keyEquivalent: "")
        menu.addItem(toggleItem)
        menu.addItem(lockItem)
        menu.addItem(NSMenuItem(title: "Reload Lyrics", action: #selector(reload), keyEquivalent: "r"))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        for item in menu.items where item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
        statusItem.menu = menu
    }

    @objc private func toggleOverlay() {
        if overlay.isVisible { overlay.hide(); toggleItem.title = "Show Lyrics" }
        else { overlay.show(); toggleItem.title = "Hide Lyrics" }
    }

    @objc private func toggleLock() {
        overlay.clickThrough.toggle()
        lockItem.state = overlay.clickThrough ? .on : .off
    }

    @objc private func reload() { model.reloadLyrics() }
}
