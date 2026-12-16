import AppKit
import SwiftUI

public struct PermissionGuideView: View {
    @ObservedObject private var model: AppModel
    private let onClose: () -> Void
    @State private var showDiagnostics = false

    public init(model: AppModel, onClose: @escaping () -> Void) {
        self.model = model
        self.onClose = onClose
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 14) {
                    BrandMark(size: 58)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.isPermissionGranted ? "入力監視は許可されています" : "入力監視の許可が必要です")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(BrandPalette.textPrimary)
                        HStack(spacing: 6) {
                            Circle()
                                .fill(model.isPermissionGranted ? BrandPalette.textPrimary : BrandPalette.textTertiary)
                                .frame(width: 7, height: 7)
                            Text("現在の状態: \(statusText)")
                                .font(BrandTypography.cardCaption)
                                .foregroundStyle(BrandPalette.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                }

                Text("KeyOverlay はキーボードの打鍵を画面に表示するために、macOS の「入力監視（Input Monitoring）」のみを使用します。キー入力の内容をディスクへ保存したり、外部へ送信したりすることはありません。")
                    .font(BrandTypography.body)
                    .foregroundStyle(BrandPalette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 10) {
                    Text("許可の手順")
                        .font(BrandTypography.cardTitle)
                        .foregroundStyle(BrandPalette.textPrimary)
                    stepRow(1, "下の「システム設定を開く」を押す")
                    stepRow(2, "「プライバシーとセキュリティ」→「入力監視」を開く")
                    stepRow(3, "一覧で KeyOverlay を ON にする（表示されない場合は「+」で追加）")
                    stepRow(4, "KeyOverlay を一度終了して再起動する")
                }
                .brandCard(padding: 14)

                Text("許可済みと表示されても、許可した後にアプリを起動したままの場合は反映されないことがあります。その場合は再起動するか「入力監視を再開始」を押してください。ad-hoc 署名を再ビルドした直後も許可し直しが必要になることがあります。")
                    .font(BrandTypography.small)
                    .foregroundStyle(BrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button("許可をリクエスト") {
                        model.requestInputMonitoringPermission()
                    }
                    .buttonStyle(.brandPrimary)
                    Button("システム設定を開く") {
                        SystemSettingsLauncher.openInputMonitoringSettings()
                    }
                    .buttonStyle(.brandSecondary)
                    Button("入力監視を再開始") {
                        model.restartInputMonitoring()
                    }
                    .buttonStyle(.brandSecondary)
                    Spacer(minLength: 0)
                    Button("閉じる") {
                        onClose()
                    }
                    .buttonStyle(.brandSecondary)
                    .keyboardShortcut(.cancelAction)
                }

                DisclosureGroup(isExpanded: $showDiagnostics) {
                    VStack(alignment: .leading, spacing: 4) {
                        diagnosticLine("入力監視: \(statusText)")
                        diagnosticLine("HID: \(model.hidMonitorStatusText)")
                        diagnosticLine(model.rawHIDStatusText)
                        diagnosticLine("Vial: \(model.vialSourceText)")
                        diagnosticLine(model.karabinerStatusText)
                        diagnosticLine(model.cornixReportDiagnosticsText)
                        diagnosticLine(model.keyboardSourceStatusText)
                        diagnosticLine(model.lastKeyboardInputDiagnosticsText)
                        if let error = model.lastErrorMessage {
                            diagnosticLine("注意: \(error)")
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    Text("詳細な診断情報")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(BrandPalette.textSecondary)
                }
                .tint(BrandPalette.textSecondary)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(BrandPalette.windowBackground)
    }

    private func stepRow(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(BrandPalette.selectionForeground)
                .frame(width: 20, height: 20)
                .background(
                    Circle().fill(BrandPalette.selectionBackground)
                )
            Text(text)
                .font(BrandTypography.body)
                .foregroundStyle(BrandPalette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func diagnosticLine(_ text: String) -> some View {
        Text(text)
            .font(BrandTypography.mono)
            .foregroundStyle(BrandPalette.textSecondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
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
            let newWindow = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 580, height: 440),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            newWindow.contentViewController = hosting
            newWindow.title = "KeyOverlay の権限"
            newWindow.minSize = NSSize(width: 540, height: 380)
            newWindow.setContentSize(NSSize(width: 600, height: 460))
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
        window?.orderFrontRegardless()
    }
}
