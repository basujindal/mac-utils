import Foundation

/// Application constants
enum Constants {
    /// App information
    enum App {
        static let name = "Slow Quit Apps"
        static let bundleIdentifier = "com.slowquitapps.app"
        static let version = "1.0.0"
    }

    /// Keyboard shortcuts
    enum Keyboard {
        /// Key code for Q key
        static let qKeyCode: UInt16 = 12
        /// Command modifier key
        static let commandModifier: UInt = 1 << 20
    }

    /// Progress bar configuration
    enum Progress {
        /// Default hold duration (seconds)
        static let defaultHoldDuration: Double = 1.0
        /// Minimum duration
        static let minHoldDuration: Double = 0.3
        /// Maximum duration
        static let maxHoldDuration: Double = 3.0
        /// Progress update interval (seconds)
        static let updateInterval: Double = 1.0 / 60.0
    }

    /// Window dimensions
    enum Window {
        /// Progress overlay window width
        static let overlayWidth: CGFloat = 200
        /// Progress overlay window height
        static let overlayHeight: CGFloat = 60
        /// Settings window width
        static let settingsWidth: CGFloat = 500
        /// Settings window height
        static let settingsHeight: CGFloat = 350
    }
}
