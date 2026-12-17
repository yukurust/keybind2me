import AppKit
import KeyLensCore
import SwiftUI

@main
struct KeyLensApp: App {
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
                .accessibilityLabel("KeyLens")
        }
        .menuBarExtraStyle(.menu)
    }
}
