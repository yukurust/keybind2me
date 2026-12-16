import Foundation
import AppKit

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
        if lower.contains("cornix") { return .cornixLP42 }
        if lower.contains("custom") { return .custom }
        if lower.contains("magic") { return .magicKeyboardJIS }
        if lower == "us" || lower.contains("standard_us") || lower.contains("standard-us") {
            return .standardUS
        }
        return .standardJIS
    }()

    /// Optional launch argument/env for opening the settings window directly.
    /// Used by screenshot/QA runs: `--settings`, `--settings integrations`, or
    /// `KEYOVERLAY_OPEN_SETTINGS=about`.
    public static let settingsTabOnLaunch: SettingsTab? = {
        let environment = ProcessInfo.processInfo.environment
        var requested = environment["KEYOVERLAY_OPEN_SETTINGS"]
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--settings") {
            if index + 1 < arguments.count, !arguments[index + 1].hasPrefix("-") {
                requested = arguments[index + 1]
            } else {
                requested = "general"
            }
        }
        guard let requested else { return nil }
        let lower = requested.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty || lower == "0" || lower == "false" || lower == "no" {
            return nil
        }
        switch lower {
        case "appearance", "display", "表示": return .appearance
        case "integrations", "input", "入力", "連携": return .integrations
        case "about", "このアプリについて": return .about
        default: return .general
        }
    }()

    /// Optional QA/screenshot override for light/dark appearance.
    /// `KEYOVERLAY_APPEARANCE=light` or `dark`.
    public static let forcedAppearance: NSAppearance.Name? = {
        guard let raw = ProcessInfo.processInfo.environment["KEYOVERLAY_APPEARANCE"] else { return nil }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "light", "aqua": return .aqua
        case "dark": return .darkAqua
        default: return nil
        }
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
