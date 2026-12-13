import AppKit
import CoreGraphics

/// The Mac's own screen and the TV.
enum Displays {
    static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }

    static func isBuiltIn(_ screen: NSScreen) -> Bool {
        displayID(of: screen).map { CGDisplayIsBuiltin($0) != 0 } ?? false
    }

    /// The laptop's built-in screen, if there is one.
    static var builtIn: NSScreen? { NSScreen.screens.first(where: isBuiltIn) }

    /// The first external display (the TV), if one is connected.
    static var external: NSScreen? { NSScreen.screens.first { !isBuiltIn($0) } }

    /// Physical size of the screen's visible pixels in millimeters (from the display's EDID).
    static func physicalSizeMM(of screen: NSScreen) -> CGSize? {
        guard let id = displayID(of: screen) else { return nil }
        let s = CGDisplayScreenSize(id)
        return s.width > 10 && s.height > 10 ? s : nil
    }
}
