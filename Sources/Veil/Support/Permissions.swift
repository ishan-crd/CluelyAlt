import AppKit
import CoreGraphics

enum Permissions {
    static var hasScreenCapture: Bool { CGPreflightScreenCaptureAccess() }

    /// Registers Veil in the Screen & System Audio Recording list and opens that Settings pane.
    @MainActor static func requestScreenCapture() {
        if !CGRequestScreenCaptureAccess() {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
    }
}
