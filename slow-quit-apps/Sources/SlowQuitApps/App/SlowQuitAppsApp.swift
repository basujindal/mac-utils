import SwiftUI

/// Slow Quit Apps main entry point
/// A macOS utility to prevent accidental Cmd+Q
@main
struct SlowQuitAppsApp: App {
    /// App delegate
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // Menu bar app, no main window needed
        Settings {
            SettingsWindowView()
        }
    }
}
