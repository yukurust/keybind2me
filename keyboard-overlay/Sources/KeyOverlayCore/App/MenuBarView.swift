import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct MenuBarView: View {
    @ObservedObject private var model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        if !model.isPermissionGranted {
            Text("入力監視が未許可です")
            Button("入力監視をリクエスト") {
                model.requestInputMonitoringPermission()
            }
            Button("システム設定を開く（入力監視）") {
                SystemSettingsLauncher.openInputMonitoringSettings()
            }
            Button("権限の案内を表示…") {
                PermissionGuideWindowController.shared.show(model: model)
            }
            Divider()
        }

        Text("KeyOverlay — \(model.activeLayoutDisplayName)")
        Text("レイヤー: \(model.currentLayerDisplayText)")
        if let device = model.activeDeviceName {
            Text("デバイス: \(device)")
        }
        Button("入力監視を再開始（許可後・反応なし時）") {
            model.restartInputMonitoring()
        }

        Divider()

        Toggle("表示位置を調整（ドラッグで移動）", isOn: $model.positionAdjustmentEnabled)
        Button("画面下部中央へリセット") {
            model.resetPositionToDefault()
        }
        if model.positionAdjustmentEnabled {
            Text("位置調整中: OFF に戻すと座標を保存します")
        }

        Divider()

        Menu("レイアウト: \(model.layoutSelection.displayName)") {
            ForEach(LayoutSelection.allCases, id: \.rawValue) { selection in
                Button(mark(selection.displayName, selected: model.layoutSelection == selection)) {
                    model.layoutSelection = selection
                }
            }
        }

        Menu("手動レイヤー: \(model.manualLayerIndex)（全 \(max(1, model.layerCount)) レイヤー）") {
            Button("前のレイヤー  \(shortcut(.previousLayer))") {
                model.selectPreviousManualLayer()
            }
            Button("次のレイヤー  \(shortcut(.nextLayer))") {
                model.selectNextManualLayer()
            }
            Divider()
            ForEach(0..<max(1, model.layerCount), id: \.self) { index in
                Button(mark("Layer \(index)", selected: model.manualLayerIndex == index)) {
                    model.selectManualLayer(index)
                }
            }
        }

        Toggle("Cornix HID 監視（\(shortcut(.toggleCornixHIDMonitoring))）", isOn: $model.cornixHIDMonitoringEnabled)
        Button("Raw HID を再接続（Vial 再取得）") {
            model.retryRawHIDConnection()
        }
        Toggle("F13〜F19 を Layer 1〜7 に割当", isOn: $model.fallbackFnLayerEnabled)
        Button("Vial キーマップを読み込む…") {
            presentVialOpenPanel()
        }
        Button("内蔵 Vial レイヤーに戻す") {
            model.restoreBundledVialKeymap()
        }
        Button("Karabiner 設定を再読み込み") {
            model.reloadKarabinerConfig()
        }

        Menu("フェードアウト時間: \(String(format: "%.1f", model.fadeOutDelay)) 秒") {
            ForEach(FadeDelayOption.allCases, id: \.rawValue) { option in
                Button(mark(option.displayName, selected: abs(model.fadeOutDelay - option.rawValue) < 0.001)) {
                    model.setFadeOutDelay(option.rawValue)
                }
            }
        }

        Divider()

        Text(model.rawHIDStatusText)
        Text("Vial 診断: \(model.rawHIDDiagnosticsText)")
        Text(model.karabinerStatusText)
        Text("Vial: \(model.vialSourceText)")
        Text("入力監視: \(permissionStatusText)")
        Text("HID: \(model.hidMonitorStatusText)")
        Text(model.cornixReportDiagnosticsText)
        Text(model.keyboardSourceStatusText)
        Text(model.lastKeyboardInputDiagnosticsText)
        Text("ショートカット: \(model.hotKeyStatusText)")
        if let error = model.lastErrorMessage {
            Text("注意: \(error)")
        }

        Divider()

        Button("権限と入力監視について…") {
            PermissionGuideWindowController.shared.show(model: model)
        }
        Button("終了") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private var permissionStatusText: String {
        switch model.inputMonitoringStatus {
        case .granted: return "許可済み"
        case .denied: return "未許可（拒否）"
        case .unknown: return "未確認"
        }
    }

    private func mark(_ title: String, selected: Bool) -> String {
        selected ? "✓ \(title)" : title
    }

    private func shortcut(_ action: HotKeyAction) -> String {
        HotKeyCatalog.spec(forAction: action)?.displayString ?? ""
    }

    private func presentVialOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "Vial キーマップ (.vil) を選択"
        panel.message = "Vial からエクスポートした .vil（JSON）ファイルを選択してください。ファイルは読み取り専用で参照します。"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        var types: [UTType] = [.json]
        if let vil = UTType(filenameExtension: "vil") {
            types.append(vil)
        }
        panel.allowedContentTypes = types
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try model.loadVialKeymap(from: url)
            } catch {
                model.reportVialLoadFailure(error)
            }
        }
    }
}
