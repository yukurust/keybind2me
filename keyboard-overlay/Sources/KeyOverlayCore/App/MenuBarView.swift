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
            Button("許可をリクエスト") {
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

        Button("設定…") {
            SettingsWindowController.shared.show(model: model, tab: .general)
        }
        .keyboardShortcut(",", modifiers: .command)
        Button("このアプリについて…") {
            SettingsWindowController.shared.show(model: model, tab: .about)
        }

        Divider()

        Toggle("表示位置を調整（ドラッグで移動）", isOn: $model.positionAdjustmentEnabled)
        Button("画面下部中央へリセット") {
            model.resetPositionToDefault()
        }
        if model.positionAdjustmentEnabled {
            Text("位置調整中: OFF に戻すと座標を保存します")
        }

        Menu("レイアウト: \(model.layoutSelection.displayName)") {
            ForEach(LayoutSelection.allCases, id: \.rawValue) { selection in
                Button(mark(selection.displayName, selected: model.layoutSelection == selection)) {
                    model.layoutSelection = selection
                }
            }
        }
        if model.recommendsAutomaticLayoutForVial {
            Text("Vial Raw HID 連携 ON: レイアウトが標準キーボードのため Cornix LP を自動判定しません")
            Button("レイアウトを自動判定に切り替える") {
                model.layoutSelection = .automatic
            }
        }

        Menu("手動レイヤー: \(model.manualLayerIndex)（全 \(max(1, model.layerCount)) レイヤー）") {
            Button("前のレイヤー  \(shortcut(.previousLayer))") {
                model.selectPreviousManualLayer()
            }
            .disabled(model.layerCount <= 1)
            Button("次のレイヤー  \(shortcut(.nextLayer))") {
                model.selectNextManualLayer()
            }
            .disabled(model.layerCount <= 1)
            Divider()
            ForEach(0..<max(1, model.layerCount), id: \.self) { index in
                Button(mark("Layer \(index)", selected: model.manualLayerIndex == index)) {
                    model.selectManualLayer(index)
                }
            }
        }

        Menu("フェードアウト時間: \(String(format: "%.1f", model.fadeOutDelay)) 秒") {
            ForEach(FadeDelayOption.allCases, id: \.rawValue) { option in
                Button(mark(option.displayName, selected: abs(model.fadeOutDelay - option.rawValue) < 0.001)) {
                    model.setFadeOutDelay(option.rawValue)
                }
            }
        }

        Toggle("F13〜F19 を Layer 1〜7 に割当", isOn: $model.fallbackFnLayerEnabled)

        Divider()

        Toggle("Vial Raw HID 連携（\(shortcut(.toggleCornixHIDMonitoring))）", isOn: $model.vialRawHIDEnabled)
        if model.vialRawHIDEnabled {
            Button("Raw HID を再接続（Vial 再取得）") {
                model.retryRawHIDConnection()
            }
            Button("Vial キーマップ (.vil) を読み込む…") {
                presentVialOpenPanel()
            }
            Button("内蔵 Vial レイヤーに戻す") {
                model.restoreBundledVialKeymap()
            }
            Text(model.rawHIDStatusText)
            Text("Vial 診断: \(model.rawHIDDiagnosticsText)")
            Text(model.cornixReportDiagnosticsText)
        } else {
            Text("Vial Raw HID 連携: OFF（Raw HID を開かず標準入力のみ使用）")
        }

        Toggle("Karabiner-Elements 連携", isOn: $model.karabinerIntegrationEnabled)
        if model.karabinerIntegrationEnabled {
            Button("Karabiner 設定を再読み込み") {
                model.reloadKarabinerConfig()
            }
            Text(model.karabinerStatusText)
        } else {
            Text("Karabiner-Elements 連携: OFF（karabiner.json を読込・監視しません）")
        }

        Button("カスタムバインディング JSON を読み込む…") {
            presentCustomLayoutOpenPanel()
        }
        if model.activeLayoutID == .custom || model.customLayoutName != nil {
            Button("標準 JIS に戻す（カスタム解除）") {
                model.resetCustomLayout()
            }
        }

        Divider()

        Button("入力監視を再開始（許可後・反応なし時）") {
            model.restartInputMonitoring()
        }
        Menu("状態と診断") {
            Text("入力監視: \(permissionStatusText)")
            Text("HID: \(model.hidMonitorStatusText)")
            Text(model.rawHIDStatusText)
            Text("Vial: \(model.vialSourceText)")
            Text(model.karabinerStatusText)
            Text(model.cornixReportDiagnosticsText)
            Text(model.keyboardSourceStatusText)
            Text(model.lastKeyboardInputDiagnosticsText)
            Text("ショートカット: \(model.hotKeyStatusText)")
            if let error = model.lastErrorMessage {
                Text("注意: \(error)")
            }
        }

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

    private func presentCustomLayoutOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "カスタムバインディング JSON を選択"
        panel.message = "KeyOverlay のカスタムレイアウト JSON を選択してください。ファイルは読み取り専用で参照します。"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try model.loadCustomLayout(from: url)
            } catch {
                model.reportCustomLayoutLoadFailure(error)
            }
        }
    }
}
