import AppKit
import Foundation

@MainActor
public enum SystemSettingsLauncher {
    public static let inputMonitoringURLStrings: [String] = [
        "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent",
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ListenEvent"
    ]

    /// Opens System Settings → Privacy & Security → Input Monitoring.
    @discardableResult
    public static func openInputMonitoringSettings() -> Bool {
        for string in inputMonitoringURLStrings {
            if let url = URL(string: string), NSWorkspace.shared.open(url) {
                return true
            }
        }
        return false
    }
}
