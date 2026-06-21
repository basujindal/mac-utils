import Cocoa
import ApplicationServices

/// Accessibility permission manager
/// Responsible for checking and requesting accessibility permissions
@MainActor
final class AccessibilityManager {
    /// Singleton instance
    static let shared = AccessibilityManager()

    private init() {}

    // MARK: - Permission Check

    /// Check if accessibility permission has been granted
    var isAccessibilityEnabled: Bool {
        AXIsProcessTrusted()
    }

    /// Request accessibility permission
    /// Shows system dialog to guide user authorization
    nonisolated func requestAccessibility() {
        // Use string literal to avoid concurrency safety issues
        // kAXTrustedCheckOptionPrompt value is "AXTrustedCheckOptionPrompt"
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Open System Preferences accessibility page
    func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        guard let settingsUrl = url else { return }
        NSWorkspace.shared.open(settingsUrl)
    }

    /// Check permission and request if needed
    /// - Returns: Current permission status
    @discardableResult
    func checkAndRequestIfNeeded() -> Bool {
        if isAccessibilityEnabled {
            return true
        }
        requestAccessibility()
        return false
    }
}
