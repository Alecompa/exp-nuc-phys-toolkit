#if DEBUG
import AppKit
import Foundation

/// Screenshot automation for development: with GAMOW_SNAPSHOT=<name> the app captures its own window after
/// GAMOW_SNAPSHOT_DELAY seconds (default 4) and quits. The PNG is printed as base64, because the sandbox container is
/// private to the app. GAMOW_WINDOW=<width>x<height> sets the window size, GAMOW_APPEARANCE=dark or light the appearance.
enum DebugSnapshot {
    @MainActor static func scheduleIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let name = env["GAMOW_SNAPSHOT"] else { return }
        if let a = env["GAMOW_APPEARANCE"] { NSApp.appearance = NSAppearance(named: a == "dark" ? .darkAqua : .aqua) }
        DispatchQueue.main.async {
            let size = (env["GAMOW_WINDOW"] ?? "").split(separator: "x").compactMap { Double($0) }
            if size.count == 2 { NSApp.windows.first { $0.isVisible }?.setContentSize(NSSize(width: size[0], height: size[1])) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (Double(env["GAMOW_SNAPSHOT_DELAY"] ?? "") ?? 4)) {
            if let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }), let png = image(of: window) {
                print("SNAPSHOT-BEGIN \(name)\n\(png.base64EncodedString())\nSNAPSHOT-END")
                fflush(stdout)
            }
            if env["GAMOW_SNAPSHOT_KEEP"] != "1" { NSApp.terminate(nil) }
        }
    }

    /// The window as the window server composites it, with an attached sheet in its place. An app may read its own
    /// windows without the screen-recording permission. `cacheDisplay` leaves scroll views and glass blank.
    @MainActor private static func image(of window: NSWindow) -> Data? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        // Not in the current SDK, whose replacement (ScreenCaptureKit) asks for the permission.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        func shot(_ w: NSWindow) -> CGImage? {
            capture(.null, CGWindowListOption.optionIncludingWindow.rawValue, UInt32(w.windowNumber), CGWindowImageOption.boundsIgnoreFraming.rawValue)?.takeRetainedValue()
        }
        guard let base = shot(window) else { return nil }
        let size = window.frame.size, result = NSImage(size: size)
        result.lockFocus()
        NSImage(cgImage: base, size: size).draw(in: NSRect(origin: .zero, size: size))
        if let sheet = window.attachedSheet, let top = shot(sheet) {
            let f = sheet.frame
            NSImage(cgImage: top, size: f.size).draw(in: NSRect(x: f.minX - window.frame.minX, y: f.minY - window.frame.minY, width: f.width, height: f.height))
        }
        result.unlockFocus()
        return result.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
    }
}
#endif
