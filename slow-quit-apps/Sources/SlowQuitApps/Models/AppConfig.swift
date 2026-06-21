import Foundation

/// App configuration model
/// Stores all user preferences
struct AppConfig: Codable, Sendable {
    /// Whether long press to quit is enabled
    var isEnabled: Bool

    /// Hold duration (seconds)
    var holdDuration: Double

    /// Whether to show menu bar icon
    var showMenuBarIcon: Bool

    /// Whether to launch at login
    var launchAtLogin: Bool

    /// Whether to show progress animation
    var showProgressAnimation: Bool

    /// Default configuration
    static let `default` = AppConfig(
        isEnabled: true,
        holdDuration: 1.0,
        showMenuBarIcon: true,
        launchAtLogin: false,
        showProgressAnimation: true
    )
}
