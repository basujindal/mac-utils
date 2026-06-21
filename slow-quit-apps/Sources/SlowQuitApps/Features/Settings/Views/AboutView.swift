import SwiftUI

/// About page view
struct AboutView: View {
    var body: some View {
        VStack(spacing: 20) {
            // App icon
            Image(systemName: "hand.raised.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.linearGradient(
                    colors: [.blue, .purple],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))

            // App name and version
            VStack(spacing: 4) {
                Text("Slow Quit Apps")
                    .font(.title2)
                    .fontWeight(.bold)

                Text("Version \(Constants.App.version)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            // App description
            Text("Prevent accidental app quits by requiring long press on ⌘Q")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Divider()
                .padding(.horizontal, 40)

            // Feature list
            VStack(alignment: .leading, spacing: 10) {
                FeatureRow(icon: "keyboard", text: "Monitor ⌘Q shortcut")
                FeatureRow(icon: "timer", text: "Require long press to quit")
                FeatureRow(icon: "list.bullet", text: "Support app whitelist")
                FeatureRow(icon: "gearshape", text: "Customize hold duration")
            }

            // Copyright
            Text("© 2025 Slow Quit Apps")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.top, 8)
        }
        .padding()
    }
}

/// Feature row
struct FeatureRow: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundColor(.accentColor)
                .frame(width: 24)

            Text(text)
                .font(.system(size: 13))
        }
    }
}
