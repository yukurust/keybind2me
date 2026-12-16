import AppKit
import SwiftUI

public struct PermissionGuideView: View {
    @ObservedObject private var model: AppModel
    private let onClose: () -> Void

    public init(model: AppModel, onClose: @escaping () -> Void) {
        self.model = model
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: model.isPermissionGranted ? "checkmark.shield.fill" : "hand.raised.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(model.isPermissionGranted ? Color.green : Color.orange)
                Text(model.isPermissionGranted ? "入力監視は許可されています" : "入力監視の許可が必要です")
                    .font(.title2.weight(.semibold))
            }
            Text("KeyOverlay はキーボードの打鍵を画面にオーバーレイ表示するために、macOS の「入力監視（Input Monitoring）」権限を使用します。")
                .fixedSize(horizontal: false, vertical: true)
            Text("キー入力の内容をログとして保存したり、外部へ送信したりすることはありません。設定ファイル（Karabiner / Vial）は読み取り専用で参照します。")
                .fixedSize(horizontal: false, vertical: true)
            Text("許可済みと表示されても、許可した後にアプリを起動したままの場合は反映されないことがあります。その場合は一度終了して再起動するか、下の「入力監視を再開始」を押してください。")
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text("許可の手順").font(.headline)
                Text("1. 下の「システム設定を開く」を押す")
                Text("2. 「プライバシーとセキュリティ」→「入力監視」を開く")
                Text("3. KeyOverlay を ON にする（必要なら「+」で追加）")
                Text("4. KeyOverlay を一度終了して再起動する")
            }
            .font(.callout)
            Text("現在の状態: \(statusText)")
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            Text("HID 診断: \(model.hidMonitorStatusText)\n\(model.rawHIDStatusText)\n\(model.cornixReportDiagnosticsText)\n\(model.keyboardSourceStatusText)\n\(model.lastKeyboardInputDiagnosticsText)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("許可をリクエスト") {
                    model.requestInputMonitoringPermission()
                }
                Button("入力監視を再開始") {
                    model.restartInputMonitoring()
                }
                Button("システム設定を開く") {
                    SystemSettingsLauncher.openInputMonitoringSettings()
                }
                Spacer()
                Button("閉じる") {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private var statusText: String {
        switch model.inputMonitoringStatus {
        case .granted: return "許可済み"
        case .denied: return "未許可（拒否）"
        case .unknown: return "未確認"
        }
    }
}

/// Non-modal guidance window shown on first launch when Input Monitoring is not
/// granted, and from the menu at any time. Closing it never blocks the menu bar app.
@MainActor
public final class PermissionGuideWindowController: NSWindowController {
    public static let shared = PermissionGuideWindowController()

    private init() {
        super.init(window: nil)
    }

    public required init?(coder: NSCoder) {
        return nil
    }

    public func show(model: AppModel) {
        if window == nil {
            let content = PermissionGuideView(model: model) { [weak self] in
                self?.close()
            }
            let hosting = NSHostingController(rootView: content)
            let newWindow = NSWindow(contentViewController: hosting)
            newWindow.title = "KeyOverlay の権限"
            newWindow.styleMask = [.titled, .closable]
            newWindow.isReleasedWhenClosed = false
            newWindow.center()
            self.window = newWindow
        } else if let hosting = window?.contentViewController as? NSHostingController<PermissionGuideView> {
            hosting.rootView = PermissionGuideView(model: model) { [weak self] in
                self?.close()
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}
