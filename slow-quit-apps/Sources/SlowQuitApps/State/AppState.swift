import SwiftUI

/// Global application state
/// Single source of truth, persisted using JSON file
@MainActor
@Observable
final class AppState {
    static let shared = AppState()

    // MARK: - Configuration Properties

    /// Whether long press to quit is enabled
    var isEnabled: Bool {
        didSet { saveConfig() }
    }

    /// Hold duration in seconds
    var holdDuration: Double {
        didSet { saveConfig() }
    }

    /// Whether to launch at login
    var launchAtLogin: Bool {
        didSet {
            // Call system API to set launch at login
            LaunchAtLoginManager.setEnabled(launchAtLogin)
            saveConfig()
        }
    }

    /// Whether to show progress animation
    var showProgressAnimation: Bool {
        didSet { saveConfig() }
    }

    /// Excluded apps list (can quit without long press)
    var excludedApps: [ManagedApp] {
        didSet { saveConfig() }
    }

    // MARK: - Runtime State (Not Persisted)

    /// Current quit progress (0.0 - 1.0)
    var quitProgress: Double = 0.0

    /// Whether quit progress is being shown
    var isShowingQuitProgress: Bool = false

    /// Current target app's Bundle ID
    var targetAppBundleId: String?

    // MARK: - Initialization

    private init() {
        let config = ConfigManager.shared.load()
        self.isEnabled = config.isEnabled
        self.holdDuration = config.holdDuration
        // Read actual system state, not config file
        self.launchAtLogin = LaunchAtLoginManager.isEnabled
        self.showProgressAnimation = config.showProgressAnimation
        self.excludedApps = config.excludedApps
    }

    // MARK: - Persistence

    private func saveConfig() {
        let config = Config(
            isEnabled: isEnabled,
            holdDuration: holdDuration,
            launchAtLogin: launchAtLogin,
            showProgressAnimation: showProgressAnimation,
            excludedApps: excludedApps
        )
        ConfigManager.shared.save(config)
    }

    // MARK: - Actions

    func toggleEnabled() {
        isEnabled.toggle()
    }

    func setHoldDuration(_ duration: Double) {
        holdDuration = max(
            Constants.Progress.minHoldDuration,
            min(duration, Constants.Progress.maxHoldDuration)
        )
    }

    func addExcludedApp(_ app: ManagedApp) {
        guard !excludedApps.contains(where: { $0.bundleIdentifier == app.bundleIdentifier }) else {
            print("Warning: App already in list: \(app.bundleIdentifier)")
            return
        }
        excludedApps.append(app)
        print("Added app: \(app.name)")
    }

    func removeExcludedApp(_ app: ManagedApp) {
        excludedApps.removeAll { $0.bundleIdentifier == app.bundleIdentifier }
    }

    func isAppExcluded(_ bundleId: String) -> Bool {
        excludedApps.contains { $0.bundleIdentifier == bundleId && $0.isExcluded }
    }

    func startQuitProgress(for bundleId: String) {
        targetAppBundleId = bundleId
        quitProgress = 0.0
        isShowingQuitProgress = true
    }

    func updateQuitProgress(_ progress: Double) {
        quitProgress = min(1.0, max(0.0, progress))
    }

    func cancelQuitProgress() {
        quitProgress = 0.0
        isShowingQuitProgress = false
        targetAppBundleId = nil
    }

    func completeQuit() {
        quitProgress = 1.0
        isShowingQuitProgress = false
    }

    func resetToDefaults() {
        let config = ConfigManager.shared.reset()
        isEnabled = config.isEnabled
        holdDuration = config.holdDuration
        launchAtLogin = config.launchAtLogin
        showProgressAnimation = config.showProgressAnimation
        excludedApps = config.excludedApps
    }

    // MARK: - Import/Export

    func exportConfig(to url: URL) throws {
        try ConfigManager.shared.exportConfig(to: url)
    }

    func importConfig(from url: URL) throws {
        let config = try ConfigManager.shared.importConfig(from: url)
        isEnabled = config.isEnabled
        holdDuration = config.holdDuration
        launchAtLogin = config.launchAtLogin
        showProgressAnimation = config.showProgressAnimation
        excludedApps = config.excludedApps
    }
}
