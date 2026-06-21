import SwiftUI

/// Settings window main view
/// Uses Apple's recommended TabView settings pattern, automatically adapts to Liquid Glass effect
struct SettingsWindowView: View {
    var body: some View {
        settingsContent
            .scenePadding()
    }

    // MARK: - Version-adaptive TabView

    @ViewBuilder
    private var settingsContent: some View {
        if #available(macOS 15.0, *) {
            // macOS 15+ uses new Tab API
            TabView {
                Tab("General", systemImage: "gearshape") {
                    GeneralSettingsView()
                        .fixedSize()
                }

                Tab("App List", systemImage: "app.badge.checkmark") {
                    AppListSettingsView()
                        .frame(minWidth: 450, minHeight: 300)
                }

                Tab("About", systemImage: "info.circle") {
                    AboutView()
                        .fixedSize()
                }
            }
        } else {
            // macOS 14 uses legacy tabItem API
            TabView {
                GeneralSettingsView()
                    .fixedSize()
                    .tabItem {
                        Label("General", systemImage: "gearshape")
                    }

                AppListSettingsView()
                    .frame(minWidth: 450, minHeight: 300)
                    .tabItem {
                        Label("App List", systemImage: "app.badge.checkmark")
                    }

                AboutView()
                    .fixedSize()
                    .tabItem {
                        Label("About", systemImage: "info.circle")
                    }
            }
        }
    }
}
