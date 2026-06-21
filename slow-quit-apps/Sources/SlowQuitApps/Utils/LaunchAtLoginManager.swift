import ServiceManagement

/// Launch at login manager
/// Uses SMAppService (macOS 13+) to manage login items
/// Note: Only works in signed .app bundles, not in swift run development mode
enum LaunchAtLoginManager {

    /// Whether running in a valid app bundle environment
    private static var isValidAppBundle: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    /// Whether launch at login is currently enabled
    static var isEnabled: Bool {
        guard isValidAppBundle else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    /// Set launch at login state
    /// - Parameter enabled: Whether to enable
    /// - Returns: Whether the operation succeeded
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        guard isValidAppBundle else {
            print("Warning: Not in app bundle environment, skipping launch at login (development mode)")
            return false
        }

        do {
            if enabled {
                // Register for launch at login
                if SMAppService.mainApp.status == .enabled {
                    print("Launch at login already enabled")
                    return true
                }
                try SMAppService.mainApp.register()
                print("Launch at login enabled")
            } else {
                // Unregister from launch at login
                if SMAppService.mainApp.status != .enabled {
                    print("Launch at login not enabled")
                    return true
                }
                try SMAppService.mainApp.unregister()
                print("Launch at login disabled")
            }
            return true
        } catch {
            print("Error: Failed to set launch at login: \(error)")
            return false
        }
    }

    /// Get current status description
    static var statusDescription: String {
        guard isValidAppBundle else {
            return "Development mode (unavailable)"
        }
        switch SMAppService.mainApp.status {
        case .notRegistered:
            return "Not registered"
        case .enabled:
            return "Enabled"
        case .requiresApproval:
            return "Requires user approval"
        case .notFound:
            return "App not found"
        @unknown default:
            return "Unknown status"
        }
    }
}
