import AppKit
import Foundation

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panelController: PanelController?
    private var hotKeyManager: GlobalHotKeyManager?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar agent: hide Dock icon even when launched unbundled (swift run).
        NSApp.setActivationPolicy(.accessory)
        if let appearance = AppEnvironment.forcedAppearance {
            NSApp.appearance = NSAppearance(named: appearance)
        }
        let model = AppEnvironment.model
        model.start()

        let controller = PanelController(model: model, positionStore: model.positionStore)
        panelController = controller
        model.attachPanelController(controller)

        if let previewLayout = AppEnvironment.previewLayout {
            // Dev-only visual preview; no real HID, no global hotkeys, no persistent settings.
            model.configurePreview(layoutID: previewLayout)
        } else {
            let hotKeys = GlobalHotKeyManager()
            hotKeys.onAction = { action in
                switch action {
                case .toggleCornixHIDMonitoring:
                    model.cornixHIDMonitoringEnabled.toggle()
                case .previousLayer:
                    model.selectPreviousManualLayer()
                case .nextLayer:
                    model.selectNextManualLayer()
                }
            }
            hotKeys.start()
            hotKeyManager = hotKeys
            let shortcutText = HotKeyCatalog.specs
                .map { "\($0.displayString)=\($0.action.title)" }
                .joined(separator: " / ")
            model.updateHotKeyStatus("\(hotKeys.registrationStatus)（\(shortcutText)）")

        }

        if let tab = AppEnvironment.settingsTabOnLaunch {
            SettingsWindowController.shared.show(model: model, tab: tab)
        } else if model.shouldShowPermissionGuideOnLaunch {
            PermissionGuideWindowController.shared.show(model: model)
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        AppEnvironment.model.stop()
        hotKeyManager?.stop()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
