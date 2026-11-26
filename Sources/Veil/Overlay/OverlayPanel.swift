import AppKit
import SwiftUI

/// Borderless, non-activating, always-on-top panel that is excluded from screen sharing and recording.
final class OverlayPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        applyPrivacy()
    }

    func applyPrivacy() {
        sharingType = Settings.shared.hideFromCapture ? .none : .readOnly
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

extension NSWindow {
    /// Hide any auxiliary window (settings, alerts) from capture as well.
    func veilProtect() {
        sharingType = Settings.shared.hideFromCapture ? .none : .readOnly
    }
}

/// Hosting view that reacts to the first click without needing the panel to be key first.
/// Fully transparent regions of the (non-opaque) window are click-through by the window server.
final class OverlayHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
