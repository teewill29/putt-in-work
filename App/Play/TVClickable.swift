import AppKit
import SwiftUI

/// The owner uses the mouse on the TV as much as the clicker: every button on the TV is
/// clickable, and a click on one never also aims the putt. Clickable areas report their frames
/// (in the TV view, top-left origin) so the aim click can skip them.
struct TVClickRects: PreferenceKey {
    static var defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

extension View {
    /// Marks this view as a click target on the TV (no aiming through it).
    func tvClickArea() -> some View {
        background(GeometryReader { g in
            Color.clear.preference(key: TVClickRects.self, value: [g.frame(in: .named("tv"))])
        })
    }

    /// A tap action that also blocks aiming; nil action = shown but inert (CI snapshots).
    func tvTap(_ action: (() -> Void)?) -> some View {
        contentShape(Rectangle())
            .onTapGesture { action?() }
            .tvClickArea()
    }
}

/// Takes the first click even when the TV window isn't key, so a button works on the first try.
final class TVHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
