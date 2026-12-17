import AppKit
import SwiftUI
import UniformTypeIdentifiers

public enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general
    case appearance
    case integrations
    case about

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .general: return "一般"
        case .appearance: return "表示"
        case .integrations: return "入力・連携"
        case .about: return "このアプリについて"
        }
    }

    public var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "rectangle.on.rectangle"
        case .integrations: return "keyboard"
        case .about: return "info.circle"
        }
    }
}

@MainActor
final class SettingsNavigation: ObservableObject {
    @Published var tab: SettingsTab

    init(tab: SettingsTab = .general) {
        self.tab = tab
    }
}

public struct SettingsView: View {
    @ObservedObject private var model: AppModel
    @StateObject private var navigation: SettingsNavigation
    @State private var diagnosticsExpanded = false

    public init(model: AppModel, tab: SettingsTab = .general) {
        self.model = model
        _navigation = StateObject(wrappedValue: SettingsNavigation(tab: tab))
    }

    init(model: AppModel, navigation: SettingsNavigation) {
        self.model = model
        _navigation = StateObject(wrappedValue: navigation)
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 212)
            Rectangle()
                .fill(BrandPalette.separator)
                .frame(width: 1)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 780, minHeight: 560)
        .background(BrandPalette.windowBackground)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BrandMark(size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("KeyOverlay")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(BrandPalette.textPrimary)
                    Text("キーボードオーバーレイ")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(BrandPalette.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.top, 26)
            .padding(.bottom, 16)

            VStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    Button {
                        navigation.tab = tab
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 13, weight: .medium))
                                .frame(width: 18)
                            Text(tab.title)
                                .font(.system(size: 13, weight: navigation.tab == tab ? .semibold : .medium))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(navigation.tab == tab
                            ? BrandPalette.selectionForeground
                            : BrandPalette.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(navigation.tab == tab
                                    ? BrandPalette.selectionBackground
                                    : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 20)

            VStack(alignment: .leading, spacing: 6) {
                BrandGradientRule(height: 2)
                    .frame(width: 34)
                    .opacity(0.9)
                Text("Version \(AppInfo.displayVersion)")
                    .font(BrandTypography.small)
                    .foregroundStyle(BrandPalette.textTertiary)
                Text("macOS 26 以降")
                    .font(BrandTypography.small)
                    .foregroundStyle(BrandPalette.textTertiary)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(BrandPalette.sidebarBackground)
    }

    // MARK: - Content

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(navigation.tab.title)
                        .font(BrandTypography.paneTitle)
                        .foregroundStyle(BrandPalette.textPrimary)
                    Text(subtitle(for: navigation.tab))
                        .font(BrandTypography.paneSubtitle)
                        .foregroundStyle(BrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                switch navigation.tab {
                case .general:
                    generalPane
                case .appearance:
                    appearancePane
                case .integrations:
                    integrationsPane
                case .about:
                    aboutPane
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 26)
            .padding(.bottom, 30)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(BrandPalette.windowBackground)
    }

    private func subtitle(for tab: SettingsTab) -> String {
        switch tab {
        case .general: return "入力監視の権限と、表示するキーボードレイアウトを設定します。"
        case .appearance: return "Liquid Glass オーバーレイの表示位置・フェード・レイヤーを調整します。"
        case .integrations: return "既定では入力監視のみで動作します。Vial・Karabiner・カスタム JSON は任意のオプションです。"
        case .about: return "KeyOverlay について"
        }
    }

    // MARK: - General

    private var generalPane: some View {
        VStack(spacing: 14) {
            brandCard(title: "入力監視") {
                HStack(spacing: 9) {
                    Circle()
                        .fill(model.isPermissionGranted ? BrandPalette.textPrimary : BrandPalette.textTertiary)
                        .frame(width: 8, height: 8)
                    Text("入力監視: \(permissionStatusText)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BrandPalette.textPrimary)
                    Spacer()
                }
                Text("KeyOverlay が必要とする権限は「入力監視（Input Monitoring）」のみです。キー入力の内容をディスクへ保存したり外部へ送信したりすることはありません。")
                    .font(BrandTypography.cardCaption)
                    .foregroundStyle(BrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if !model.isPermissionGranted {
                        Button("許可をリクエスト") {
                            model.requestInputMonitoringPermission()
                        }
                        .buttonStyle(.brandPrimary)
                    }
                    Button("システム設定を開く") {
                        SystemSettingsLauncher.openInputMonitoringSettings()
                    }
                    .buttonStyle(.brandSecondary)
                    Button("入力監視を再開始") {
                        model.restartInputMonitoring()
                    }
                    .buttonStyle(.brandSecondary)
                }
                Text("ad-hoc 署名のアプリを再ビルドした直後は、macOS が入力監視の許可を無効にすることがあります。その場合は許可し直して再起動するか「入力監視を再開始」を押してください。")
                    .font(BrandTypography.small)
                    .foregroundStyle(BrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            brandCard(title: "キーボードレイアウト") {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("表示するレイアウト")
                            .font(BrandTypography.cardTitle)
                            .foregroundStyle(BrandPalette.textPrimary)
                        Text(model.layoutSelection.detailName)
                            .font(BrandTypography.cardCaption)
                            .foregroundStyle(BrandPalette.textSecondary)
                    }
                    Spacer(minLength: 12)
                    Picker("", selection: Binding(
                        get: { model.layoutSelection.rawValue },
                        set: { raw in
                            if let selection = LayoutSelection(rawValue: raw) {
                                model.layoutSelection = selection
                            }
                        }
                    )) {
                        ForEach(LayoutSelection.allCases, id: \.rawValue) { selection in
                            Text(selection.displayName).tag(selection.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 220)
                }
                HStack(spacing: 14) {
                    infoPill(label: "キー", value: "\(model.currentPreset.keys.count)")
                    infoPill(label: "レイヤー", value: "\(max(1, model.layerCount))")
                    if let device = model.activeDeviceName {
                        infoPill(label: "デバイス", value: device)
                    }
                }
                if model.recommendsAutomaticLayoutForVial {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(BrandPalette.textPrimary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Vial Raw HID 連携が ON です")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(BrandPalette.textPrimary)
                            Text("レイアウトが標準キーボードのままのため、Cornix LP の自動判定が働きません。自動判定に切り替えると、Cornix LP を打鍵したときに 48 キーレイアウトへ自動で切り替わります。")
                                .font(BrandTypography.small)
                                .foregroundStyle(BrandPalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Button("自動判定に切り替える") {
                            model.layoutSelection = .automatic
                        }
                        .buttonStyle(.brandPrimary)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(BrandPalette.controlBackground)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(BrandPalette.controlBorder, lineWidth: 1)
                    )
                }
                if model.layoutSelection == .automatic {
                    Text(model.vialRawHIDEnabled
                        ? "Vial Raw HID 連携が ON のため、接続・打鍵したデバイスに合わせて Cornix LP / Magic Keyboard を自動で切り替えます（Cornix LP は 48 キーレイアウトで表示）。"
                        : "自動判定は接続・打鍵したデバイスに合わせて Magic Keyboard / Cornix LP を切り替えます。汎用レイアウトを固定したい場合は「標準キーボード (JIS)」または「標準キーボード (US)」を選択してください。")
                        .font(BrandTypography.small)
                        .foregroundStyle(BrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if model.layoutSelection == .cornixLP42 {
                    Text("Cornix LP は同梱の 10 レイヤー Vial キーマップをフォールバックとして表示します。実機からの自動取得は「入力・連携」の Vial Raw HID 連携を ON にすると有効になります。")
                        .font(BrandTypography.small)
                        .foregroundStyle(BrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if model.layoutSelection == .custom {
                    Text("カスタム JSON の内容を表示しています。README のスキーマに従って物理配置・ラベル・レイヤーを定義できます。")
                        .font(BrandTypography.small)
                        .foregroundStyle(BrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            brandCard(title: "クイック設定") {
                toggleRow(
                    title: "F13〜F19 を Layer 1〜7 に割当",
                    description: "Raw HID や任意のレイヤーバインディングでレイヤーを切り替えられない場合のフォールバックです（既定 ON）。",
                    isOn: $model.fallbackFnLayerEnabled
                )
                Divider().overlay(BrandPalette.separator)
                toggleRow(
                    title: "Vial Raw HID 連携",
                    description: "Cornix LP の実機キーマップ取得・Vial unlock 監視・Raw HID マトリクス解決（既定 OFF）。",
                    isOn: $model.vialRawHIDEnabled
                )
                Divider().overlay(BrandPalette.separator)
                toggleRow(
                    title: "Karabiner-Elements 連携",
                    description: "karabiner.json の監視とリマップ・変数レイヤーの適用（既定 OFF）。",
                    isOn: $model.karabinerIntegrationEnabled
                )
            }
        }
    }

    // MARK: - Appearance

    private var appearancePane: some View {
        VStack(spacing: 14) {
            brandCard(title: "表示位置") {
                toggleRow(
                    title: "表示位置を調整（ドラッグで移動）",
                    description: "ON の間はオーバーレイをドラッグして移動できます。OFF に戻した時点で位置を保存します。通常はクリックスルーで、入力のフォーカスを奪いません。",
                    isOn: $model.positionAdjustmentEnabled
                )
                HStack {
                    Text(model.positionAdjustmentEnabled
                        ? "位置調整中: OFF に戻すと座標を保存します"
                        : "位置はロックされています。")
                        .font(BrandTypography.cardCaption)
                        .foregroundStyle(BrandPalette.textSecondary)
                    Spacer()
                    Button("画面下部中央へリセット") {
                        model.resetPositionToDefault()
                    }
                    .buttonStyle(.brandSecondary)
                }
            }

            brandCard(title: "フェードアウト") {
                Text("最後のキーを離してからオーバーレイが消えるまでの時間")
                    .font(BrandTypography.cardCaption)
                    .foregroundStyle(BrandPalette.textSecondary)
                Picker("フェードアウト時間", selection: Binding(
                    get: { model.fadeOutDelay },
                    set: { model.setFadeOutDelay($0) }
                )) {
                    ForEach(FadeDelayOption.allCases, id: \.rawValue) { option in
                        Text(option.displayName).tag(option.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }

            brandCard(title: "手動レイヤー") {
                HStack(spacing: 8) {
                    Button {
                        model.selectPreviousManualLayer()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.brandSecondary)
                    .disabled(model.layerCount <= 1)

                    Picker("レイヤー", selection: Binding(
                        get: { model.manualLayerIndex },
                        set: { model.selectManualLayer($0) }
                    )) {
                        ForEach(0..<max(1, model.layerCount), id: \.self) { index in
                            Text("Layer \(index) — \(layerName(at: index))").tag(index)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(model.layerCount <= 1)

                    Button {
                        model.selectNextManualLayer()
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(.brandSecondary)
                    .disabled(model.layerCount <= 1)
                }
                Text("現在: \(model.currentLayerDisplayText)。レイヤー数は選択中のレイアウトに依存します（標準レイアウトは 1、Cornix LP は 10）。")
                    .font(BrandTypography.cardCaption)
                    .foregroundStyle(BrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            brandCard(title: "キーハイライト") {
                HStack(spacing: 14) {
                    highlightSwatch(title: "通常", fill: .clear, border: BrandPalette.controlBorder)
                    highlightSwatch(title: "押下", fill: BrandPalette.overlayPressedTint, border: BrandPalette.cardBorder)
                    highlightSwatch(title: "レイヤー起点", fill: BrandPalette.overlayLayerTint, border: BrandPalette.cardBorder)
                    Spacer()
                }
                Text("キー単体の Liquid Glass 描画、フェード、位置調整は維持しています。押下キーはモノクロ、長押しレイヤーの起点キーはブランドの紫でわずかに拡大して表示します。")
                    .font(BrandTypography.cardCaption)
                    .foregroundStyle(BrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Integrations

    private var integrationsPane: some View {
        VStack(spacing: 14) {
            brandCard(title: "Vial Raw HID 連携") {
                toggleRow(
                    title: "Vial Raw HID 連携を有効にする",
                    description: "Cornix LP の Raw HID（Usage Page 0xFF60 / Usage 0x61）を非排他で監視し、Vial unlock 状態の確認・実機キーマップ自動取得・Raw HID マトリクスのレイヤー解決・Cornix BLE レポート数による入力元判定を行います。OFF の間は Raw HID デバイスを開かず、Vial へのリクエストも送信しません。",
                    isOn: $model.vialRawHIDEnabled
                )
                Divider().overlay(BrandPalette.separator)
                VStack(alignment: .leading, spacing: 4) {
                    statusLine(model.rawHIDStatusText)
                    statusLine("Vial: \(model.vialSourceText)")
                    if model.vialRawHIDEnabled {
                        statusLine(model.rawHIDDiagnosticsText)
                        statusLine(model.cornixReportDiagnosticsText)
                    } else {
                        statusLine("Raw HID は未使用です（標準キーボード入力のみ）。")
                    }
                }
                if model.recommendsAutomaticLayoutForVial {
                    HStack(alignment: .center, spacing: 8) {
                        Text("レイアウトが標準キーボードのままです。Cornix LP を自動で表示するには自動判定に切り替えてください。")
                            .font(BrandTypography.small)
                            .foregroundStyle(BrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("自動判定に切り替える") {
                            model.layoutSelection = .automatic
                        }
                        .buttonStyle(.brandSecondary)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(BrandPalette.controlBackground)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(BrandPalette.controlBorder, lineWidth: 1)
                    )
                }
                HStack(spacing: 8) {
                    Button("Raw HID を再接続（Vial 再取得）") {
                        model.retryRawHIDConnection()
                    }
                    .buttonStyle(.brandSecondary)
                    .disabled(!model.vialRawHIDEnabled)
                    Button("Vial キーマップ (.vil) を読み込む…") {
                        presentVialOpenPanel()
                    }
                    .buttonStyle(.brandSecondary)
                    Button("内蔵 Vial レイヤーに戻す") {
                        model.restoreBundledVialKeymap()
                    }
                    .buttonStyle(.brandSecondary)
                }
                Text(".vil は Cornix LP レイアウトのレイヤー定義に適用されます。ファイルは読み取り専用で参照し、保存するのはパスのみです。")
                    .font(BrandTypography.small)
                    .foregroundStyle(BrandPalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            brandCard(title: "Karabiner-Elements 連携") {
                toggleRow(
                    title: "Karabiner-Elements 連携を有効にする",
                    description: "~/.config/karabiner/karabiner.json を読み取り専用で監視し、選択中プロファイルの simple_modifications・デバイス別設定・complex_modifications・変数レイヤーを表示へ反映します。OFF の間はファイルを監視・読み込みせず、物理キーの標準 HID キーコードから標準 JIS / US ラベルを表示します。",
                    isOn: $model.karabinerIntegrationEnabled
                )
                Divider().overlay(BrandPalette.separator)
                statusLine(model.karabinerStatusText)
                if let profile = model.karabinerProfileName, model.karabinerIntegrationEnabled {
                    statusLine("プロファイル: \(profile) / complex manipulators: \(model.karabinerRuleCount)")
                }
                HStack {
                    Button("Karabiner 設定を再読み込み") {
                        model.reloadKarabinerConfig()
                    }
                    .buttonStyle(.brandSecondary)
                    .disabled(!model.karabinerIntegrationEnabled)
                }
            }

            brandCard(title: "カスタムバインディング JSON") {
                Text(model.customLayoutName.map { "読み込み中: \($0)" } ?? "カスタムレイアウトは未読み込みです。")
                    .font(BrandTypography.cardTitle)
                    .foregroundStyle(BrandPalette.textPrimary)
                if let path = model.customLayoutPathForDisplay {
                    Text(path)
                        .font(BrandTypography.mono)
                        .foregroundStyle(BrandPalette.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                Text("任意のキーボード物理配置（x / y / w / h / 回転）、キーラベル・バインディング、レイヤーを JSON で定義できます。Vial や Karabiner がなくても表示でき、Karabiner 連携を ON にした場合はさらにそのリマップを重ねて表示します。スキーマとサンプルは README を参照してください。")
                    .font(BrandTypography.cardCaption)
                    .foregroundStyle(BrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("JSON を読み込む…") {
                        presentCustomLayoutOpenPanel()
                    }
                    .buttonStyle(.brandPrimary)
                    Button("標準 JIS に戻す") {
                        model.resetCustomLayout()
                    }
                    .buttonStyle(.brandSecondary)
                }
            }

            brandCard(title: "状態と診断") {
                DisclosureGroup(isExpanded: $diagnosticsExpanded) {
                    VStack(alignment: .leading, spacing: 4) {
                        statusLine("入力監視: \(permissionStatusText)")
                        statusLine("HID: \(model.hidMonitorStatusText)")
                        statusLine(model.rawHIDStatusText)
                        statusLine("Vial: \(model.vialSourceText)")
                        statusLine(model.karabinerStatusText)
                        statusLine(model.cornixReportDiagnosticsText)
                        statusLine(model.keyboardSourceStatusText)
                        statusLine(model.lastKeyboardInputDiagnosticsText)
                        statusLine(model.rawHIDDiagnosticsText)
                        statusLine("ショートカット: \(model.hotKeyStatusText)")
                        if let error = model.lastErrorMessage {
                            statusLine("注意: \(error)")
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    Text("診断情報を表示")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BrandPalette.textPrimary)
                }
                .tint(BrandPalette.textSecondary)
            }
        }
    }

    // MARK: - About

    private var aboutPane: some View {
        VStack(spacing: 16) {
            VStack(spacing: 10) {
                BrandMark(size: 132)
                    .shadow(color: .black.opacity(0.12), radius: 14, x: 0, y: 6)
                Text("KeyOverlay")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(BrandPalette.textPrimary)
                Text("Version \(AppInfo.displayVersion)")
                    .font(BrandTypography.cardCaption)
                    .foregroundStyle(BrandPalette.textSecondary)
                BrandGradientRule(height: 3)
                    .frame(width: 120)
                Text("macOS 26 の Liquid Glass で、物理キーボードの打鍵を画面上にキー単体で表示するメニューバーアプリ。")
                    .font(BrandTypography.body)
                    .foregroundStyle(BrandPalette.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 520)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)

            brandCard(title: "特徴") {
                featureRow("Liquid Glass のキー単体オーバーレイ（枠線・背景なしの透明パネル）")
                featureRow("標準キーボード JIS / US、Magic Keyboard (JIS)、Cornix LP (48キー)、カスタム JSON に対応")
                featureRow("入力監視だけで動作。Vial Raw HID 連携と Karabiner-Elements 連携は既定 OFF のオプション")
                featureRow("フェードアウト時間、位置ドラッグ調整とリセット、手動レイヤー切替、F13〜F19 フォールバック")
                featureRow("キー入力の内容をディスクへ保存せず、ネットワーク送信も行いません")
            }

            brandCard(title: "プライバシーとライセンス") {
                Text("押下状態はメモリ内の一時的な表示状態のみに使用し、打鍵履歴や入力文字列をログとして保存しません。Karabiner 設定・Vial ファイルは読み取り専用で参照します。")
                    .font(BrandTypography.cardCaption)
                    .foregroundStyle(BrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("ライセンス: MIT License")
                    .font(BrandTypography.cardCaption)
                    .foregroundStyle(BrandPalette.textSecondary)
            }
        }
    }

    // MARK: - Shared pieces

    private func brandCard<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(BrandPalette.textPrimary)
            content()
        }
        .brandCard()
    }

    private func toggleRow(
        title: String,
        description: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(BrandTypography.cardTitle)
                    .foregroundStyle(BrandPalette.textPrimary)
                Text(description)
                    .font(BrandTypography.cardCaption)
                    .foregroundStyle(BrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(BrandPalette.toggleTint)
        }
    }

    private func statusLine(_ text: String) -> some View {
        Text(text)
            .font(BrandTypography.mono)
            .foregroundStyle(BrandPalette.textSecondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func infoPill(label: String, value: String) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(BrandPalette.textTertiary)
            Text(value)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(BrandPalette.textPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(BrandPalette.controlBackground)
        )
    }

    private func highlightSwatch(title: String, fill: Color, border: Color) -> some View {
        VStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(fill)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(border, lineWidth: 1)
                )
                .frame(width: 56, height: 44)
                .overlay(
                    Text("A")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(BrandPalette.textPrimary)
                )
            Text(title)
                .font(BrandTypography.small)
                .foregroundStyle(BrandPalette.textSecondary)
        }
    }

    private func featureRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(BrandPalette.textPrimary)
                .padding(.top, 2)
            Text(text)
                .font(BrandTypography.cardCaption)
                .foregroundStyle(BrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var permissionStatusText: String {
        switch model.inputMonitoringStatus {
        case .granted: return "許可済み"
        case .denied: return "未許可（拒否）"
        case .unknown: return "未確認"
        }
    }

    private func layerName(at index: Int) -> String {
        let names = model.layerNames
        if index >= 0, index < names.count { return names[index] }
        return index == 0 ? "Base" : "Layer \(index)"
    }

    // MARK: - File pickers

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

/// Owns the Amical-inspired settings window. Reuses a single window and routes
/// menu actions to a specific tab.
@MainActor
public final class SettingsWindowController: NSWindowController {
    public static let shared = SettingsWindowController()
    private let navigation = SettingsNavigation()

    private init() {
        super.init(window: nil)
    }

    public required init?(coder: NSCoder) {
        return nil
    }

    public func show(model: AppModel, tab: SettingsTab = .general) {
        navigation.tab = tab
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(model: model, navigation: navigation))
            let newWindow = NSWindow(contentViewController: hosting)
            newWindow.title = "KeyOverlay 設定"
            newWindow.styleMask = [.titled, .closable, .miniaturizable]
            newWindow.setContentSize(NSSize(width: 840, height: 620))
            newWindow.minSize = NSSize(width: 780, height: 560)
            newWindow.isReleasedWhenClosed = false
            newWindow.collectionBehavior = [.moveToActiveSpace]
            newWindow.center()
            self.window = newWindow
        }
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
}
