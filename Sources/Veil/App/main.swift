import AppKit
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)   // no Dock icon, no app switcher entry
        WindowManager.shared.setup()
        registerHotKeys()
        _ = AppModel.shared
        if Settings.shared.repoPath.isEmpty && !UserDefaults.standard.bool(forKey: "onboarded") {
            UserDefaults.standard.set(true, forKey: "onboarded")
            WindowManager.shared.showSettings()
        }
    }

    /// Automation hooks (Raycast, Shortcuts, scripts):
    ///   veil://ask?q=…   veil://action/assist|followUps|recap|screen|codeLookup|branchBrief
    ///   veil://assist (same as ⌘↵)   veil://listen    veil://toggle    veil://settings
    func application(_ application: NSApplication, open urls: [URL]) {
        let wm = WindowManager.shared, model = AppModel.shared
        for url in urls where url.scheme == "veil" {
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            switch url.host {
            case "ask":
                wm.ensureVisible()
                model.ask(custom: comps?.queryItems?.first { $0.name == "q" }?.value ?? "")
            case "action":
                if let a = Prompts.Action(rawValue: url.lastPathComponent) { wm.ensureVisible(); model.run(action: a) }
            case "assist": wm.ensureVisible(); model.assistNow()
            case "listen": model.toggleListening()
            case "toggle": wm.toggleOverlay()
            case "settings": wm.showSettings()
            default: break
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func registerHotKeys() {
        let hk = HotKeys.shared, wm = WindowManager.shared, model = AppModel.shared
        hk.register(Shortcuts.assist) { wm.ensureVisible(); model.assistNow() }
        hk.register(Shortcuts.toggle, alwaysOn: true) { wm.toggleOverlay() }
        hk.register(Shortcuts.type) { wm.focusInput() }
        hk.register(Shortcuts.listen, alwaysOn: true) { wm.ensureVisible(); model.toggleListening() }
        hk.register(Shortcuts.code) { wm.ensureVisible(); model.run(action: .codeLookup) }
        hk.register(Shortcuts.clear) { model.resetSession() }
        hk.register(Shortcuts.clickThrough) { wm.toggleClickThrough() }
        hk.register(Shortcuts.up) { wm.move(dx: 0, dy: 60) }
        hk.register(Shortcuts.down) { wm.move(dx: 0, dy: -60) }
        hk.register(Shortcuts.left) { wm.move(dx: -80, dy: 0) }
        hk.register(Shortcuts.right) { wm.move(dx: 80, dy: 0) }
        hk.register(Shortcuts.prev) { model.showHistory(-1) }
        hk.register(Shortcuts.next) { model.showHistory(1) }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
