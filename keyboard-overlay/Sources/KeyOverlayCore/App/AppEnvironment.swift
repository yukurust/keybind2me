import Foundation

/// Builds the process-wide AppModel. Preview launches use an isolated UserDefaults
/// suite so smoke tests never modify the user's saved settings.
@MainActor
public enum AppEnvironment {
    public static let previewLayout: LayoutPresetID? = {
        let environment = ProcessInfo.processInfo.environment
        var requested = environment["KEYOVERLAY_PREVIEW"]
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--preview") {
            if index + 1 < arguments.count, !arguments[index + 1].hasPrefix("-") {
                requested = arguments[index + 1]
            } else {
                requested = "magic"
            }
        }
        guard let requested else { return nil }
        let lower = requested.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty || lower == "0" || lower == "false" || lower == "no" {
            return nil
        }
        return lower.contains("cornix") ? .cornixLP42 : .magicKeyboardJIS
    }()

    public static let model: AppModel = {
        if previewLayout != nil {
            let suiteName = "KeyOverlay.preview.\(ProcessInfo.processInfo.processIdentifier)"
            let previewDefaults = UserDefaults(suiteName: suiteName) ?? UserDefaults.standard
            previewDefaults.removePersistentDomain(forName: suiteName)
            return AppModel(
                defaults: previewDefaults,
                permission: StaticInputMonitoringPermission(status: .granted),
                keyboardMonitor: NoopKeyboardMonitor(),
                rawHIDTransport: MockRawHIDTransport(),
                karabinerFileURL: nil,
                previewMode: true
            )
        }
        return AppModel()
    }()
}
