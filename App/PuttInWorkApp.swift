import AppKit
import SwiftUI

@main
struct PuttInWorkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Putt In Work", id: "control") {
            ControlView()
                .frame(minWidth: 720, minHeight: 560)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = PlayController.launchedAt  // the TV's Setup card counts mat marks set from now
        // CI: render the green to PNGs and quit (SnapshotRunner).
        if SnapshotRunner.runIfAsked() { exit(0) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
