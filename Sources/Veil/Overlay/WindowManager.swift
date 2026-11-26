import AppKit
import SwiftUI

@MainActor
final class WindowManager: NSObject, NSWindowDelegate {
    static let shared = WindowManager()

    private(set) var panel: OverlayPanel!
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var visible = true

    func setup() {
        let size = NSSize(width: 1100, height: 820)
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let origin = NSPoint(x: screen.visibleFrame.midX - size.width / 2,
                             y: screen.visibleFrame.maxY - size.height - 4)
        panel = OverlayPanel(contentRect: NSRect(origin: origin, size: size))
        let host = OverlayHostingView(rootView: OverlayView())
        host.frame = NSRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.orderFrontRegardless()
        setupStatusItem()
    }

    // MARK: Overlay

    func toggleOverlay() {
        visible ? hideOverlay() : showOverlay()
    }

    func showOverlay() {
        visible = true
        HotKeys.shared.setActive(true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.14; panel.animator().alphaValue = 1 }
    }

    func hideOverlay() {
        visible = false
        HotKeys.shared.setActive(false)
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; panel.animator().alphaValue = 0 }) {
            Task { @MainActor in if !self.visible { self.panel.orderOut(nil) } }
        }
    }

    func ensureVisible() { if !visible { showOverlay() } }

    func move(dx: CGFloat, dy: CGFloat) {
        var f = panel.frame
        f.origin.x += dx; f.origin.y += dy
        panel.setFrame(f, display: true, animate: false)
    }

    func toggleClickThrough() {
        let model = AppModel.shared
        model.clickThrough.toggle()
        panel.ignoresMouseEvents = model.clickThrough
        model.flash(model.clickThrough ? "Click-through on — ⌘⌥⇧T to interact again" : "Click-through off")
    }

    func focusInput() {
        ensureVisible()
        if AppModel.shared.clickThrough { toggleClickThrough() }
        AppModel.shared.showInput = true
        panel.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            NotificationCenter.default.post(name: .veilFocusInput, object: nil)
        }
    }

    func applyPrivacy() {
        panel.applyPrivacy()
        settingsWindow?.veilProtect()
    }

    // MARK: Settings

    func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
                             styleMask: [.titled, .closable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Veil Settings"
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView())
            w.center()
            w.delegate = self
            settingsWindow = w
        }
        settingsWindow?.veilProtect()
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Status item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "eye.slash.circle", accessibilityDescription: "Veil")
        let menu = NSMenu()
        menu.addItem(withTitle: "Show / Hide   ⌘\\", action: #selector(menuToggle), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Start / Stop Listening   ⌘⇧L", action: #selector(menuListen), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Ask AI   ⌘↵", action: #selector(menuAssist), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Open Sessions Folder", action: #selector(menuSessions), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Veil", action: #selector(menuQuit), keyEquivalent: "q").target = self
        item.menu = menu
        statusItem = item
    }

    @objc private func menuToggle() { toggleOverlay() }
    @objc private func menuListen() { AppModel.shared.toggleListening() }
    @objc private func menuAssist() { ensureVisible(); AppModel.shared.run(action: .assist) }
    @objc private func menuSettings() { showSettings() }
    @objc private func menuSessions() { NSWorkspace.shared.open(AppModel.sessionsDir) }
    @objc private func menuQuit() { NSApp.terminate(nil) }
}

/// Opens `veil-open://path:line` links from answers in the user's editor.
enum FileOpener {
    static func open(_ url: URL, repoRoot: URL?) -> Bool {
        guard url.scheme == "veil-open" else { return false }
        var ref = (url.absoluteString.dropFirst("veil-open://".count)).removingPercentEncoding ?? ""
        if let dash = ref.range(of: #"-\d+$"#, options: .regularExpression) { ref.removeSubrange(dash) }
        var path = ref, line: String?
        if let colon = ref.lastIndex(of: ":"), ref[ref.index(after: colon)...].allSatisfy(\.isNumber) {
            path = String(ref[..<colon]); line = String(ref[ref.index(after: colon)...])
        }
        guard let root = repoRoot else { return true }
        var file = root.appendingPathComponent(path)
        if !FileManager.default.fileExists(atPath: file.path) {
            let all = Shell.run("/usr/bin/git", ["ls-files"], cwd: root)?.split(separator: "\n") ?? []
            if let match = all.first(where: { $0.hasSuffix(path) }) { file = root.appendingPathComponent(String(match)) }
        }
        guard FileManager.default.fileExists(atPath: file.path) else { return true }
        let target = line.map { "\(file.path):\($0)" } ?? file.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let editors = ["/usr/local/bin/cursor", "/opt/homebrew/bin/cursor", "\(home)/.local/bin/cursor",
                       "/Applications/Cursor.app/Contents/Resources/app/bin/cursor",
                       "/usr/local/bin/code", "/opt/homebrew/bin/code",
                       "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code"]
        if let editor = editors.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            DispatchQueue.global().async { _ = Shell.run(editor, ["-g", target]) }
        } else {
            NSWorkspace.shared.open(file)
        }
        return true
    }
}
