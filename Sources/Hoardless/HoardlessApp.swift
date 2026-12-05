import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched with `swift run` (no .app bundle) so the window comes to the front.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        Task { @MainActor in
            DiskMonitor.shared.start()
            UpdateChecker.shared.checkIfDue()
        }
    }

    /// Keep running in the menu bar after the window is closed, when the menu bar item is on.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        Prefs.registerDefaults()
        return !UserDefaults.standard.bool(forKey: Prefs.showMenuBar)
    }
}

@main
struct HoardlessApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(Prefs.showMenuBar) private var showMenuBar = true

    var body: some Scene {
        WindowGroup("Hoardless", id: "main") {
            ContentView()
                .frame(minWidth: 900, minHeight: 600)
        }

        MenuBarExtra(isInserted: $showMenuBar) {
            MenuBarContent()
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
        }
    }
}
