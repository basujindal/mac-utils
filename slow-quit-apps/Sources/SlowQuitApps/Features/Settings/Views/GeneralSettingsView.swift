import SwiftUI
import UniformTypeIdentifiers

/// General settings view
struct GeneralSettingsView: View {
    @Bindable var appState = AppState.shared

    @State private var showingExporter = false
    @State private var showingImporter = false
    @State private var importError: String?

    /// Whether running in a valid app bundle environment
    private var isValidAppBundle: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    var body: some View {
        Form {
            // Permission status (at top)
            Section {
                AccessibilityStatusRow()
            }

            // Feature toggles
            Section {
                Toggle("Enable long press to quit", isOn: $appState.isEnabled)

                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Launch at login", isOn: $appState.launchAtLogin)
                        .disabled(!isValidAppBundle)

                    if !isValidAppBundle {
                        Text("Requires building as .app bundle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Toggle("Show progress animation", isOn: $appState.showProgressAnimation)
            }

            // Hold duration
            Section {
                LabeledContent("Hold duration") {
                    Text(String(format: "%.1f seconds", appState.holdDuration))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                Slider(
                    value: $appState.holdDuration,
                    in: Constants.Progress.minHoldDuration...Constants.Progress.maxHoldDuration,
                    step: 0.1
                )
            }

            // Configuration management
            Section("Configuration") {
                HStack {
                    Button("Export") { showingExporter = true }
                    Divider().frame(height: 16)
                    Button("Import") { showingImporter = true }
                }

                Button("Reset to Defaults", role: .destructive) {
                    appState.resetToDefaults()
                }
            }
        }
        .formStyle(.grouped)
        .fileExporter(
            isPresented: $showingExporter,
            document: ConfigDocument(),
            contentType: .json,
            defaultFilename: "slow-quit-apps-config"
        ) { result in
            if case .failure(let error) = result {
                print("Export failed: \(error)")
            }
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.json]
        ) { result in
            switch result {
            case .success(let url):
                do {
                    _ = url.startAccessingSecurityScopedResource()
                    defer { url.stopAccessingSecurityScopedResource() }
                    try appState.importConfig(from: url)
                } catch {
                    importError = error.localizedDescription
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        .alert("Import Failed", isPresented: .constant(importError != nil)) {
            Button("OK") { importError = nil }
        } message: {
            Text(importError ?? "")
        }
    }
}

// MARK: - Config Document (for export)

struct ConfigDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    init() {}

    init(configuration: ReadConfiguration) throws {
        // No need to read from file
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let config = ConfigManager.shared.load()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        return FileWrapper(regularFileWithContents: data)
    }
}

// MARK: - Accessibility Permission Status

struct AccessibilityStatusRow: View {
    @State private var isEnabled = AccessibilityManager.shared.isAccessibilityEnabled

    var body: some View {
        LabeledContent {
            if isEnabled {
                Text("Permission Granted")
                    .foregroundStyle(.green)
            } else {
                HStack(spacing: 8) {
                    Button("Open System Settings") {
                        AccessibilityManager.shared.openAccessibilitySettings()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Restart App") {
                        restartApplication()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        } label: {
            Label(
                "Accessibility Status",
                systemImage: isEnabled ? "checkmark.shield.fill" : "exclamationmark.shield"
            )
        }
        .foregroundStyle(isEnabled ? Color.primary : Color.orange)
        .onAppear {
            isEnabled = AccessibilityManager.shared.isAccessibilityEnabled
        }
    }

    /// Restart the application
    private func restartApplication() {
        guard let bundleURL = Bundle.main.bundleURL as URL? else { return }

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-n", bundleURL.path]

        try? task.run()

        // Delay exit of current instance
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            NSApplication.shared.terminate(nil)
        }
    }
}
