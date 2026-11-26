import AppKit
import ScreenCaptureKit

/// Takes a screenshot of the display under the cursor, excluding Veil's own windows.
enum ScreenGrabber {
    static func captureJPEG(maxWidth: Int = 1568) async throws -> Data {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let displayID = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
            throw VeilError.message("No display available")
        }
        let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])

        let config = SCStreamConfiguration()
        let scale = screen?.backingScaleFactor ?? 2
        let pxW = Int(CGFloat(display.width) * scale)
        let pxH = Int(CGFloat(display.height) * scale)
        let targetW = min(maxWidth, pxW)
        config.width = targetW
        config.height = Int(Double(pxH) * Double(targetW) / Double(pxW))
        config.showsCursor = false

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.72]) else {
            throw VeilError.message("Could not encode screenshot")
        }
        return data
    }
}
