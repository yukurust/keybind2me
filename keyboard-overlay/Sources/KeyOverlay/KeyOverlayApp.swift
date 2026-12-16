import AppKit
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
        MenuBarExtra {
            MenuBarView(model: model)
        } label: {
            Image(nsImage: BrandAssets.menuBarImage())
                .accessibilityLabel("KeyOverlay")
        }
        .menuBarExtraStyle(.menu)
    }
}
