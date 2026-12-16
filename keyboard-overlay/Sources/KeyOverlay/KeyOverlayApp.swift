import KeyOverlayCore
import SwiftUI

@main
struct KeyOverlayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model: AppModel

    init() {
        _model = StateObject(wrappedValue: AppEnvironment.model)
    }

    var body: some Scene {
        MenuBarExtra("KeyOverlay", systemImage: "keyboard") {
            MenuBarView(model: model)
        }
        .menuBarExtraStyle(.menu)
    }
}
