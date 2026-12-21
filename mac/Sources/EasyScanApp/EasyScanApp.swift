// The Easy Scan window for macOS.
import SwiftUI
import AppKit

@main
struct EasyScanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Easy Scan") {
            ContentView()
        }
        .commands {
            CommandGroup(replacing: .newItem) {}   // one window is enough
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Also makes the window come to the front when run with `swift run`, outside the .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
