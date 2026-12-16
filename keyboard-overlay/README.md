# KeyOverlay

macOS 26（Tahoe）以降向けの、メニューバー常駐型キーボードオーバーレイアプリです。物理キーボードの打鍵に連動して、現在アクティブなキー配置・JIS 配列のラベル・Vial レイヤー・Karabiner-Elements のリマップ結果を、画面上にキー単体の Liquid Glass として表示します。

## 概要

- キー入力があるとフォーカスを奪わずにふわっと表示し、全キーが離されて一定時間（既定 1.4 秒）無入力なら自動で消えます。
- パネル自体は完全に透明な `NSPanel`（枠線・背景・影なし）で、`GlassEffectContainer` 内の個々のキーキャップ `Shape` にだけ `.glassEffect(_:in:)` を適用します。押下中のキーと長押しレイヤーの起点キーは `.tint(...)` とわずかなスケール変化でハイライトされます。
- 初期位置はメインディスプレイの画面下部中央。通常はクリックスルーで、メニューから「表示位置を調整」を ON にした間だけドラッグ移動できます。ロックを戻した時点で座標を `UserDefaults` に保存します。
- 同梱プリセットは **MacBook 内蔵 Magic Keyboard（JIS・全81キー）** と **Cornix LP（左右分割・48キー）** の2種類です。HID デバイスの VendorID / ProductID / Product 名から自動判定して切り替え、メニューから手動固定もできます。
- Cornix LP は Vial の `.vil` JSON 読み込みと、専用 Raw HID（Usage Page `0xFF60` / Usage `0x61`）による実機キーマップ取得・マトリクスポーリングに対応します。標準キーボード監視用 `IOHIDManager`（Usage Page `0x01` / Usage `0x06`）とは完全に別インスタンスです。Raw HID は**非排他**（`kIOHIDOptionsTypeNone`）で開き、Headmouse / CornixShow 等と共有します。他クライアントの応答が混線しても、要求したコマンドのヘッダ・値 ID・オフセット・長さを照合して自分の応答だけを採用します。オープンが排他使用中（`kIOReturnExclusiveAccess` / `0xE00002C5`）で失敗しても、バックオフ・オーバーレイ表示時・メニュー操作で再試行し、相手が解放した後に自動接続します。
- Karabiner-Elements が物理キーボードを排他使用し、さらに Headmouse が Cornix の Raw HID を排他使用している旧環境でも、Cornix LP の BLE キーボードが BTLEServer に渡した入力レポート数（IORegistry の集計カウンタ）から入力元を判定し、Cornix LP / Magic Keyboard を自動で切り替えます。キーの内容は読み取りません。Headmouse の非排他版と同時起動した環境では、共有 Raw HID から Vial の全レイヤー・キーマップと行列を取得し、`MO` / `LT` 長押し中のレイヤー表示も行います。Vial がロック中（`fe 05` の `unlocked=0`）の場合は行列・キーマップを取得できない旨を状態表示し、自動アンロックはしません（Headmouse の解除案内に従って解除後に再確認して再開します）。
- `~/.config/karabiner/karabiner.json` を読み取り専用で監視し、選択中プロファイルの `simple_modifications` / デバイス別設定 / `complex_modifications` / `set_variable` と `variable_if` / `variable_unless` を反映します。

## 必要環境

- macOS 26.0（Tahoe）以降（Liquid Glass API のため。`Package.swift` の platform は `.macOS(.v26)`）
- Xcode / Swift 6.2 以降のツールチェーン（Swift 6 モード、SwiftUI + AppKit + IOKit HID + Carbon）
- Apple Developer アカウントは不要（ローカル利用は ad-hoc 署名のみ。配布用の Developer ID 署名・公証は未対応）

## ビルドと実行

作業ディレクトリは `keyboard-overlay/` です。

### Swift Package として直接ビルド・テスト

```bash
cd keyboard-overlay
swift build
swift test
```

### メニューバーアプリとして実行（開発用）

```bash
swift run KeyOverlay
```

`.app` バンドルなしで起動した場合も、`AppDelegate` が `NSApp.setActivationPolicy(.accessory)` を呼んで Dock アイコンを非表示にします。

### `.app` バンドルを生成

```bash
cd keyboard-overlay
./scripts/build-app.sh
open dist/KeyOverlay.app
```

`scripts/build-app.sh` は以下を行います。

1. SwiftPM で `release` ビルド（`CONFIGURATION=debug ./scripts/build-app.sh` で変更可能）
2. `dist/KeyOverlay.app` を組み立て、実行ファイルと `KeyOverlay_KeyOverlayCore.bundle`（同梱プリセット JSON）を配置
3. `scripts/Info.plist` を `Contents/Info.plist` にコピー
4. ネストしたリソースバンドルとアプリ本体を `codesign --force --sign -` で ad-hoc 署名し、`codesign --verify --deep --strict` で検証

主な環境変数: `CONFIGURATION`（既定 `release`）、`DIST_DIR`（既定 `dist`）、`VERSION`、`BUILD_NUMBER`、`KEYOVERLAY_DISABLE_SWIFTPM_SANDBOX=1`（SwiftPM の内部サンドボックスが使えない環境向け）。

### Info.plist / アプリ構成

`scripts/Info.plist` の主な設定:

| キー | 値 | 理由 |
| --- | --- | --- |
| `LSUIElement` | `true` | メニューバー常駐アプリ（Dock アイコン非表示） |
| `CFBundleIdentifier` | `com.yukurust.KeyOverlay` | バンドル識別子 |
| `CFBundleExecutable` | `KeyOverlay` | 実行ファイル名 |
| `LSMinimumSystemVersion` | `26.0` | Liquid Glass API の要求 |
| `CFBundleShortVersionString` / `CFBundleVersion` | `1.0.0` / `1` | バージョン（スクリプトの `VERSION` / `BUILD_NUMBER` で上書き可） |
| `NSHighResolutionCapable` | `true` | Retina 描画 |

非 App Sandbox で動作します（Karabiner 設定監視・グローバル HID 監視・Vial Raw HID のため）。entitlements は付与していません。

### 開発用プレビュー

実 HID・権限・永続設定を使わずに描画だけを確認できます（隔離された `UserDefaults` を使用）。

```bash
KEYOVERLAY_PREVIEW=magic  swift run KeyOverlay
KEYOVERLAY_PREVIEW=cornix swift run KeyOverlay
# または --preview magic / --preview cornix
```

## 初回起動と権限付与（入力監視 / Input Monitoring）

1. 初回起動時に `IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)` で入力監視の状態を確認します。未許可なら「入力監視の許可が必要です」という案内ウィンドウを表示します。
2. 案内ウィンドウの「許可をリクエスト」を押す、または「システム設定を開く」を押して **システム設定 > プライバシーとセキュリティ > 入力監視** を開きます。
3. 一覧で **KeyOverlay** を ON にします（表示されない場合は「+」で `/Applications/KeyOverlay.app` などを追加）。
4. KeyOverlay を一度終了して再起動します。メニューにも「入力監視をリクエスト」「システム設定を開く（入力監視）」「権限の案内を表示…」があります。
5. 許可後に反応しない場合は、メニューまたは権限案内の「入力監視を再開始」を押します。メニューの `HID:` 行と権限案内の `HID 診断:` 行に、`IOHIDManagerOpen` の結果（例: `0xE00002C5`）、監視/排他デバイス数、値/キーコールバック数、Raw HID の排他クライアント（例: `pid 15763, Headmouse`）、Cornix BLE レポート数、入力元判定、最終入力（メモリ内のみ）が表示されます。メニューの `Vial 診断:` 行には Raw HID の open 成功/試行数、Vial unlock 状態、keymap 取得成功/試行回数・層数・最終取得時刻、行列 poll 回数・最終 poll/変化時刻・現在セル数、他クライアント応答の無視件数、失敗理由が表示されます。

補足:

- ad-hoc 署名はビルドごとにコード署名が変わるため、再ビルドした `.app` を差し替えると macOS が入力監視の許可を無効化することがあります。その場合は入力監視の一覧から KeyOverlay を OFF → ON し直すか、再追加して再起動してください。
- グローバルショートカット（Carbon `RegisterEventHotKey`）と Karabiner 設定のファイル監視には Accessibility 権限は不要です。

## 使い方（メニューバー）

メニューバー（`MenuBarExtra`、SF Symbol `keyboard`）から以下を操作できます。

- **表示位置を調整（ドラッグで移動）**: ON の間だけ `panel.ignoresMouseEvents = false` になり、ドラッグで移動可能。OFF に戻した時点で座標を保存します。
- **画面下部中央へリセット**: 位置の保存を消してメインディスプレイの下部中央へ戻します。
- **レイアウト**: `自動判定` / `Magic Keyboard (JIS)` / `Cornix LP (48)` を切り替え。自動判定は打鍵元デバイスに追従します。
- **手動レイヤー**: Cornix LP のレイヤーを手動選択（前/次/直接選択）。Raw HID 監視 OFF 時や BLE で Raw HID が開けない場合のフォールバックになります。
- **Cornix HID 監視**: Raw HID 用 `IOHIDManager`（`0xFF60/0x61`）の ON/OFF。OFF にすると即座に `IOHIDDevice` / `IOHIDManager` を閉じて OS ハンドルを解放し、手動レイヤーモードへ移行します。
- **Raw HID を再接続（Vial 再取得）**: 排他使用中などで開けなかった Raw HID を即時再試行します。接続中は Vial のロック状態を再確認し、解除済みなら実機キーマップを取得し直します。自動再試行は起動時・オーバーレイ表示時にも行われます（排他解除後は最大数秒のバックオフで接続）。
- **F13〜F19 を Layer 1〜7 に割当**: Raw HID が利用できない環境で、標準 HID の F13〜F19 押下中を Layer 1〜7 として扱うフォールバック（既定 ON）。
- **Vial キーマップを読み込む…**: `.vil`（JSON）ファイルを読み取り専用で参照して Cornix LP のレイヤー定義に適用し、パスを保存します。「内蔵 Vial レイヤーに戻す」で同梱プリセットに戻します。
- **Karabiner 設定を再読み込み**: `karabiner.json` を手動で再パースします（自動監視も動作します）。
- **フェードアウト時間**: 0.8 / 1.4（既定）/ 2.0 / 3.0 秒から選択。
- **権限と入力監視について… / 終了**

### グローバルショートカット

| ショートカット | 動作 |
| --- | --- |
| `⌃⌥⌘H` | Cornix HID 監視 ON / OFF |
| `⌃⌥⌘,` | 前の手動レイヤー |
| `⌃⌥⌘.` | 次の手動レイヤー |

## ファイル構成

```
keyboard-overlay/
├── Package.swift                        # Swift Package（macOS 26+、KeyOverlayCore ライブラリ + KeyOverlay 実行ファイル）
├── README.md
├── scripts/
│   ├── build-app.sh                     # .app バンドル生成・ad-hoc 署名スクリプト
│   └── Info.plist                       # LSUIElement=true を含む Info.plist テンプレート
├── Sources/
│   ├── KeyOverlay/
│   │   └── KeyOverlayApp.swift          # @main SwiftUI App、MenuBarExtra
│   ├── KeyOverlayHIDDiagnose/
│   │   └── main.swift                   # 実機 HID 診断 CLI（標準 HID 件数・IOReturn、Raw HID open/Vial unlock/keymap 例/行列セル変化）
│   └── KeyOverlayCore/
│       ├── Models/                      # レイアウト・状態・設定・HID 型
│       │   ├── HIDTypes.swift           # HIDDeviceInfo, KeyboardHIDEvent, MatrixPosition, RawMatrixSnapshot
│       │   ├── KeyLayout.swift          # JSON スキーマ、KeyDefinition、KeyLayoutPreset、LayoutPresetStore、LayoutGeometry
│       │   ├── KeyPresentation.swift    # キー表示モデル、LayerBadge、LayerStatus、OverlaySnapshot
│       │   └── OverlaySettings.swift    # LayoutSelection、FadeDelayOption、SettingsStore / UserDefaults キー
│       ├── InputHID/                    # HID 監視・Raw HID 制御
│       │   ├── HIDPermission.swift      # IOHIDCheckAccess / IOHIDRequestAccess とテスト用スタブ
│       │   ├── KeyboardHIDMonitor.swift # 標準キーボード用 IOHIDManager（0x01/0x06）、排他デバイス除外・個別デバイス監視・診断
│       │   ├── RawHIDTransport.swift    # Raw HID トランスポート抽象 / 応答照合 / 診断件数 + MockRawHIDTransport
│       │   ├── IOKitRawHIDTransport.swift # 専用 IOHIDManager（0xFF60/0x61）、非排他共有・応答フィルタ・明示的クローズ
│       │   ├── VialRawHIDService.swift  # open バックオフ再試行・Vial unlock 監視・キーマップ取得・表示中のみのマトリクスポーリング・診断
│       │   └── CornixKeyboardReportCounter.swift # Cornix BLE キーボードの集計レポート数読取・Raw HID 排他クライアント診断
│       ├── Resolvers/                   # 変換・パーサー・状態解決
│       │   ├── JISKeyTable.swift        # macOS JIS ラベル表（通常/Shift）、HID Usage ↔ Karabiner key_code、F13-F19 表
│       │   ├── QMKKeycode.swift         # QMK/Vial キーコード解釈、MO/LT/MT/ラッパー、JIS ラベル化
│       │   ├── VialProtocol.swift       # VIA/Vial 32 バイトレポートのエンコード/デコード
│       │   ├── VialKeymapParser.swift   # .vil JSON パーサー、VialKeymap モデル
│       │   ├── VialLayerResolver.swift  # KC_TRNS フォールバック、MO/LT からのアクティブレイヤー解決
│       │   ├── CornixLayerState.swift   # Raw HID / F13-F19 / 手動レイヤーモードの統合状態
│       │   ├── CornixKeyboardSourceClassifier.swift # 仮想キーボード背後の入力元を Cornix BLE レポート差分で判定
│       │   ├── DeviceLayoutMatcher.swift # VendorID/ProductID/Product 名からレイアウト判定
│       │   ├── KarabinerModels.swift    # Karabiner 設定モデル、条件、アクション、バッジ判定
│       │   ├── KarabinerParser.swift    # karabiner.json 読み取り専用パーサー
│       │   ├── KarabinerResolver.swift  # simple → complex → variable 状態機械、JIS ラベル解決
│       │   ├── OverlayFadeController.swift # 表示/フェードアウト/ポーリング可否の状態管理
│       │   └── PanelPositionStore.swift # 初期位置・画面クランプ・座標永続化
│       ├── UI/                          # NSPanel と Liquid Glass 描画
│       │   ├── OverlayPanel.swift       # borderless/nonactivating 透明 NSPanel、ドラッグ制御、位置永続化
│       │   ├── OverlayView.swift        # GlassEffectContainer、KeyCapView、JISEnterShape、フェードアニメーション
│       │   └── PermissionGuideView.swift # 権限案内ウィンドウ（HID 診断・再開始ボタン付き）
│       ├── App/                         # メニューバー・統合・永続化
│       │   ├── AppDelegate.swift        # 起動/終了処理、パネルとホットキーの組み立て
│       │   ├── AppEnvironment.swift     # プロセス共有 AppModel、プレビューモード
│       │   ├── AppModel.swift           # HID・Vial・Karabiner・表示・レイヤー・設定の統合
│       │   ├── MenuBarView.swift        # メニューバー UI
│       │   ├── GlobalHotKey.swift       # Carbon グローバルショートカット
│       │   ├── KarabinerConfigWatcher.swift # DispatchSourceFileSystemObject による設定監視
│       │   └── Permissions.swift        # システム設定（入力監視）起動
│       └── Resources/Presets/
│           ├── magic_keyboard_jis.json  # 全81キー + 形状・座標
│           └── cornix_lp_48.json        # 全48キー（片手4行x6列） + 10 レイヤー + 8x7 マトリクス定義（列6はエンコーダ）
└── Tests/KeyOverlayTests/
    ├── JISTests.swift                   # JIS 通常/Shift 表、HID Usage 対応
    ├── PresetTests.swift                # 81/48 キー完全性、物理座標、逆L Return、スタッガード/回転、ガラス間隔
    ├── VialTests.swift                  # .vil パーサー、TRNS フォールバック、MO/LT、Raw プロトコル、unlock 状態・応答照合
    ├── KarabinerTests.swift             # パーサー、simple/complex、variable、バッジ有無、状態機械
    ├── DeviceLayerTests.swift           # デバイス判定、自動/手動レイヤーモード、F13-F19
    ├── FadePositionTests.swift          # フェード、位置保存・復元・リセット・クランプ
    ├── RawHIDServiceTests.swift         # キーマップ取得、表示中のみのポーリング、OFF 時即時クローズ、排他再試行、Vial ロック、応答混線
    ├── KeyboardMonitorDiagnosticsTests.swift # IOReturn 説明、診断サマリー、モック監視
    ├── CornixSourceClassifierTests.swift # BLE レポート差分による入力元判定、再接続、カウンタ欠落
    ├── AppModelTests.swift              # HID コールバックから AppModel 全体の統合動作
    └── TestSupport.swift
```

## レイアウト JSON スキーマ

`Sources/KeyOverlayCore/Resources/Presets/*.json` は実行時に読み込まれるデータ駆動定義です。各キーは次のフィールドを持ちます。

```json
{
  "schemaVersion": 1,
  "presetId": "cornix_lp_48",
  "name": "Cornix LP (48 keys)",
  "description": "...",
  "matrix": { "rows": 8, "cols": 7 },
  "keys": [
    {
      "id": "L00",
      "matrix": [0, 0],
      "x": 0.5, "y": 0.375, "w": 1.0, "h": 1.0,
      "r": 0.0, "rx": 0.0, "ry": 0.0,
      "shape": "rect",
      "defaultCode": "KC_ESC"
    }
  ],
  "layers": [
    { "name": "Base", "keys": { "L00": "KC_ESC", "...": "..." } }
  ]
}
```

- `matrix`: 任意（`[row, col]`）。Vial のマトリクス位置と対応付けます。
- `x/y/w/h`: 1u を 1 とするキーセル座標とサイズ。
- `r`: 回転角（度）。`rx/ry`: セル左上からの回転ピボット（u）。0,0 の場合はキー中心。
- `shape`: `rect` または `jis_enter`。`jis_enter` は JIS 逆L字 Return を単一の閉じた `Shape` として描画します。
- `defaultCode`: Magic Keyboard では Karabiner key_code（例 `international3`）、Cornix LP では QMK/Vial キーコード（例 `LT(1, KC_SPC)`）。
- `layers`: Cornix LP 用の同梱 Vial キーマップ（全48キー必須、`KC_TRNS` は下位レイヤーへフォールバック）。実機から Vial キーマップを取得できない間のフォールバックとして、実機の 10 層・8x7 キーマップ（列6のエンコーダセルは除外）を収録しています。

### 同梱プリセット

1. **`magic_keyboard_jis.json`** — 14.5u × 6.0u、全81キー。Esc + F1〜F12 + Touch ID、`1`〜`0` / `-` / `^` / `¥`(`international3`) / `⌫`、`@` / `[` / `]`、逆L字 Return、`Z`〜`/` と右 Shift 左隣のろ(`international1`)、左 Shift、`fn` / `⌃` / `⌥` / `⌘` / `英数` / 3u スペース / `かな` / 右 `⌘` / 右 `⌥`、逆T字矢印（`↑` `↓` は高さ 0.5u）。省略なし。
2. **`cornix_lp_48.json`** — 左右分割・全48キー（片側 4行×6列 = 24キー、左右計 48キー）。最下段は片手 6 キー（外側 3 キー + 親指 3 キー）で、左 `[3,0..2]` / 右 `[7,0..2]` の 6 キーを追加。コミュニティ公開の Cornix LP KLE 座標（列スタッガード `0.375, 0.375, 0.125, 0.00, 0.125, 0.25`、下段外側の y `3.375/3.375/3.125`、親指の回転 `LT0/RT2 = 0°`・`LT1 = +8°`・`LT2 = +16°`・`RT1 = -8°`・`RT0 = -16°` と回転中心）を展開し、左右ミラー対称を厳密に再現。キャンバスは 18.5u × 4.688u（48pt 単位で 900 × 237pt）を自動計算します。8x7 の Vial マトリクス（列6はエンコーダでキーに含めない）と 10 レイヤー（Base / Layer 1〜9、実機 Vial キーマップのフォールバック）を全48キー分同梱。

## キー解決パイプライン

### Magic Keyboard（標準 HID）

1. 専用 `IOHIDManager`（Usage Page `0x01` / Usage `0x06`）がキーボードの Keyboard/Keypad usage（Page `0x07`）を受信。
2. HID usage を Karabiner key_code に変換（`JISKeyTable.keyCodeByHIDUsage`）。
3. 選択中プロファイルの `simple_modifications`（デバイス別優先）→ `complex_modifications`（`variable_if` / `variable_unless` とデバイス条件を含む）を適用。
4. JIS ラベル表で最終文字へ変換。物理 Shift 押下中は JIS シフト記号へリアルタイム切替。

### Cornix LP（Vial + Karabiner）

1. **入力元の判定**: Karabiner の仮想キーボードは物理キーボードの素性を失うため、Cornix LP の BLE キーボード `IOHIDUserDevice` が BTLEServer から受け取った HID 入力レポートの集計数（`IOHIDResourceDeviceUserClient` の `IOHIDUserDeviceDebugState.HandleReportCount`）を、Karabiner 仮想キーボードのイベント時に読み取ります。カウンタが増えていれば Cornix LP、増えていなければ Magic Keyboard と判定します。このカウンタは Karabiner の排他使用中・Headmouse の Raw HID 排他使用中でも更新されるため、両アプリと同時起動できます。Raw HID が開ける場合は、マトリクスで裏付け・レイヤー解決も行います。
2. **Raw HID 共有と再試行**: 専用 `IOHIDManager`（`0xFF60/0x61`）を `kIOHIDOptionsTypeNone` で開き、Headmouse / CornixShow 等と同じ Raw HID を共有します。`IOHIDManagerOpen` が `kIOReturnExclusiveAccess` 等で失敗した場合は、詳細（IOReturn と排他クライアント）を状態に残しつつ 0.5 秒〜最大 5 秒の指数バックオフで再試行します。オーバーレイ表示開始やメニューの「Raw HID を再接続（Vial 再取得）」でも即時再試行します。接続後は Vial `fe 05` で unlock 状態を確認します。
3. **Vial ロック**: `fe 05` が `unlocked=0` を返した場合は、行列・キーマップが取得できない旨と解除コンボ（既定 `A + S`）を状態表示し、自動アンロック（`fe 06` / `fe 07`）は行いません。約 1 秒ごとに `fe 05` で再確認し、Headmouse の案内に従って解除されたらキーマップ取得と行列監視を再開します。ロック中は行列が要求のエコーで全ゼロに見えるため、行列ポーリングを停止します。
4. **キーマップ取得**: 解除済みなら `0x11` でレイヤー数を取得し、`0x12`（28 バイトずつ）で全レイヤー・全行列キーコードを実機から取得してオーバーレイに反映します。失敗時は同梱プリセット / 読み込んだ `.vil` を維持し、メニューの状態と `Vial 診断:` に理由を表示してバックオフ再取得します。
5. **応答の選別**: 同じ Raw HID に他クライアントの要求応答が混線するため、トランスポートは待機中の要求種別（`fe 05` の unlock 状態、`0x11` レイヤー数、`0x12` のオフセット・長さ、`0x02 0x03` マトリクスのヘッダと長さ）に一致しない入力レポートを無視します。タイムアウト時に他クライアントの応答で成功扱いにはしません。マトリクスは `[0x02, 0x03, ...]` ヘッダの応答を最新状態として採用します。
6. **レイヤー解決**: Raw HID 接続中は 8x7 スイッチマトリクスを取得。押下中は `KC_TRNS` を下位レイヤーへフォールバックしつつ、`MO(layer)` / `LT(layer, kc)` のホールドからアクティブレイヤーを求める。
7. 押下位置の QMK/Vial キーコードを JIS ラベル相当の Karabiner key_code に解決。
8. Karabiner（対象デバイスのルールとアクティブな `variable_if` レイヤー）を適用。
9. 最終 JIS ラベルを描画。

Raw HID が使えない場合（旧 Headmouse が排他使用中、監視 OFF、BLE で `0xFF60` を開けない等）は、Cornix BLE レポート数の差分で入力元を判定し、標準 HID の出力から押下キーを逆引きして表示します（内蔵プリセットの Vial レイヤー。必要に応じてメニューから `.vil` を読み込み）。旧 Headmouse が排他を手放した後や非排他版に差し替えた後は、Raw HID の自動再試行により Vial 実機取得とレイヤー連動へ自動で移行します。Raw HID が使えない間は F13〜F19 フォールバックまたは手動レイヤーも併用できます。

### 長押しレイヤー表示

- Vial の `LT(layer, kc)` / `MO(layer)`: 待機中はタップ時のメインラベル（`MO` は `MO`）に加えて `L1` / `L2` バッジを下部に表示。押下中はキーボード全体を対象レイヤーの配置へ即時切替し、起点キーをオレンジ系 tint と拡大でハイライト。
- 単なる Mod-Tap（`MT(...)` / `LCTL_T(...)` / `LSFT_T(...)` 等）はバッジなしでタップ文字のみ表示。
- Karabiner の `to` / `to_if_held_down` の `set_variable`（値が 0 以外）もバッジ対象。`to_if_alone` の `set_variable` はバッジにしません。変数名に `layer` を含む場合は `L2` のように表示します。

## Cornix LP の運用と `vial.rocks` 競合回避

- キーマップは同梱プリセット、`.vil` ファイル読み込み、Raw HID 接続時の実機取得の順で利用できます。実機から取得したキーマップはそのセッションの表示に反映されます。`.vil` は読み取り専用で、保存するのはパスのみです。
- **Headmouse との共存（非排他共有）**: KeyOverlay は Raw HID（`0xFF60/0x61`）を非排他で開きます。非排他版の Headmouse や CornixShow が同じ Raw HID を同時に開いても、各アプリの要求応答は混線を選別して処理されます。Vial の unlock 確認（`fe 05`）・ロック中の表示・解除後の再開は KeyOverlay 側でも行います（自動アンロックは Headmouse が担当）。
- **旧排他版 Headmouse からの移行**: 旧 Headmouse が `kIOHIDOptionsTypeSeizeDevice` で排他使用している間は `Raw HID を開けませんでした ... / 排他クライアント: pid ..., Headmouse` とメニューに表示され、KeyOverlay は BLE レポート数による入力元判定・内蔵プリセット / `.vil` / F13〜F19 / 手動レイヤーで動作を継続します。旧 Headmouse の終了後や非排他版への差し替え後は、バックオフ再試行またはオーバーレイ表示・メニュー操作で自動的に Raw HID 接続へ移行し、実機キーマップとレイヤー表示が有効になります。
- **標準 HID 監視と Raw HID 監視は別々の `IOHIDManager` インスタンス**です。メニューの「Cornix HID 監視」または `⌃⌥⌘H` で Raw HID 側だけを手動 ON/OFF できます。
- **`vial.rocks`（WebHID）を使う前**に Cornix HID 監視を OFF にしてください。OFF にすると即座に Raw HID 側の `IOHIDManager` / `IOHIDDevice` をクローズして OS ハンドルを解放し、手動レイヤーモードへ移行するため、WebHID と競合しません。`vial.rocks` を閉じたあとに ON に戻すと Raw HID 監視を再開します。
- ポーリングは**オーバーレイ表示中（打鍵中）のみ**行い、フェードアウトが完了して非表示になると停止します（BLE のバッテリー消費を抑制）。ただし接続直後の Vial unlock 確認・キーマップ取得と、ロック中の約 1 秒ごとの unlock 再確認は表示状態に関係なく行います。
- メニューの `Vial 診断:` 行で、Raw HID の open 成功/試行回数、Vial unlock 状態（未確認 / 解除済み / ロック中+解除コンボ）、keymap 取得成功/試行回数・層数・最終取得時刻、行列 poll 回数・最終 poll/変化時刻・現在セル数、応答一致/受信/無視/timeout 件数、keymap/unlock/poll の失敗理由を確認できます。`Raw HID を再接続（Vial 再取得）` で即時再試行・再取得できます。
- BLE 接続制約などで `0xFF60` の Raw HID が開けない場合は、メニューの「F13〜F19 を Layer 1〜7 に割当」（既定 ON）で F13〜F19 押下中を Layer 1〜7 として扱えます（Raw HID 未接続かつ監視 ON のとき有効）。さらに手動レイヤー選択と `⌃⌥⌘,` / `⌃⌥⌘.` で任意のレイヤーを表示できます。

## Karabiner-Elements 連携

- `~/.config/karabiner/karabiner.json` を `DispatchSourceFileSystemObject` で監視（設定ディレクトリの write / rename / delete / extend / attrib / link をデバウンス付きで検知）し、更新時に選択中プロファイル（`"selected": true`）を自動再パースします。ファイルは読み取り専用で、一切書き換えません。読み込み失敗時は直前の設定を維持してメニューにエラーを表示します。
- 対応: `simple_modifications`、`devices` のデバイス別 `simple_modifications` / `complex_modifications`、`complex_modifications` の `type: "basic"` かつ `from.key_code` のマニピュレータ、`to` / `to_if_alone` / `to_if_held_down` / `to_after_key_up`、`set_variable`（`key_up_value` 含む）、`from.modifiers`（`mandatory` / `optional`、`any`）、`conditions` の `variable_if` / `variable_unless` / `device_if` / `device_unless`（`vendor_id`, `product_id`, `is_built_in_keyboard`, `is_keyboard`, `product`, `location_id`）。
- `to_if_held_down` の `set_variable` はタイムアウト待ちなしで押下時に即時反映し、オーバーレイのレイヤー表示を即座に切り替えます。解除時は `key_up_value` と `to_after_key_up` を適用します。

## 設定の永続化

`UserDefaults`（bundle id `com.yukurust.KeyOverlay`、未バンドル実行時は標準ドメイン）に以下を保存します。

- `keyoverlay.layoutSelection` — レイアウト選択（既定 `automatic`）
- `keyoverlay.fadeOutDelay` — フェードアウト秒（既定 1.4）
- `keyoverlay.position.x` / `keyoverlay.position.y` / `keyoverlay.position.screenID` / `keyoverlay.position.hasStored` — ロック解除時に保存した位置
- `keyoverlay.cornixHIDMonitoringEnabled` — Cornix Raw HID 監視（既定 true）
- `keyoverlay.fallbackFnLayerEnabled` — F13〜F19 フォールバック（既定 true）
- `keyoverlay.manualLayerIndex` — 手動レイヤー
- `keyoverlay.vialKeymapPath` — 読み込み済み `.vil` のパス

## プライバシー

- 打鍵履歴・入力文字列・キーログをディスクに保存しません。押下状態はメモリ内の一時的な集合と表示状態のみです。
- 診断 CLI（`KeyOverlayHIDDiagnose`）は標準キーボード監視ではデバイス数・コールバック数・`IOReturn`・集計レポート数だけを扱い、押したキーの usage や文字は出力しません。Raw HID/Vial の確認用に、Vial unlock 状態・取得したキーマップの層数とキーコード例（例: `[0,0]=KC_ESC`）・行列の押下セル位置（例: `positions=[0,0]`）・診断カウンタを出力しますが、入力内容をディスクへ保存しません。アプリのメニュー/権限案内の「最終入力」は直前の 1 キーのみをメモリ内に表示し、ディスクには保存しません。
- Karabiner 設定と `.vil` ファイルは読み取り専用で参照します。Karabiner 設定の書き換えや Vial 実機への書き込みは行いません。
- ネットワーク通信・テレメトリはありません。

## トラブルシューティング（実機でオーバーレイが表示されない場合）

### Karabiner-Elements が物理キーボードを排他使用している場合（macOS 26/27 で確認）

Karabiner-Elements が起動していると、内蔵 Magic Keyboard や Cornix LP を排他使用し、実際のキー入力は **Karabiner の仮想キーボード**（例: `Karabiner DriverKit VirtualHIDKeyboard 1.8.0`）から出力されます。この環境でキーボードの Usage Page `0x01` / Usage `0x06` を `IOHIDManager` でマッチすると、`IOHIDManagerOpen` は排他デバイスが含まれるため `kIOReturnExclusiveAccess`（`0xE00002C5`）を返します。

- 旧実装はこの戻り値で `IOHIDManager` を即座に閉じて監視を諦めていたため、入力監視が許可済みでもイベントが 1 件も届きませんでした。
- 現実装は `kIOReturnExclusiveAccess` を致命扱いせず、**アクセス可能なデバイス（Karabiner の仮想キーボード等）を個別に `IOHIDDeviceOpen` して `IOHIDDeviceRegisterInputValueCallback` で監視**し、排他デバイスは診断に記録してスキップします。
- Karabiner の仮想キーボードは元の物理キーボード（Magic / Cornix LP）を識別できないため、`DeviceLayoutMatcher` は仮想キーボードをどちらのレイアウトとも判定しません。自動判定では仮想キーボードの各イベント時に Cornix BLE キーボードの `HandleReportCount` を読み、増加していれば Cornix LP、変化がなければ Magic Keyboard として切り替えます。Cornix BLE のカウンタが読めない環境では、従来どおり Raw HID マトリクスでの検出を試み、それも不可ならメニューで「Cornix LP (48)」を手動固定してください。
- メニューの診断行: `Raw HID ...`（IOReturn と排他クライアント名）、`Cornix BLE レポート: 475 件（service ..., 差分 +2）`、`入力元判定: Cornix LP（BLE レポート数差分）/ Magic Keyboard（Cornix レポート差分なし）/ 未判定`、`最終入力: ... / 押下 / Q (usage 0x14)` を表示します。打鍵しても何も出ない場合は、これらと `HID:` 行の `open 0x...`・デバイス数・値/キー件数を確認してください。
- メニューの `HID:` 行が次のようになっていれば正常です。
  `入力監視中 / デバイス 1/3 台 / 排他 2 台 / open 0xE00002C5（他プロセスが排他使用中） / 経路 個別デバイス / 値 36 / キー 20 ... / 監視: Karabiner DriverKit VirtualHIDKeyboard 1.8.0`
- 値/キーの件数が押下に連動して増えない場合は、`入力監視を再開始` を押すか、アプリを再起動してください。入力監視が未許可の場合はシステム設定で許可後に再起動します。

### Raw HID が開けない・レイヤー切替や Vial キーマップが反映されない場合

- **`0xE00002C5（他プロセスが排他使用中）` と排他クライアント名が表示される**: 旧 Headmouse や他アプリが `0xFF60/0x61` を排他使用しています。KeyOverlay は失敗を表示しつつバックオフ（0.5 秒〜最大 5 秒）で自動再試行し、オーバーレイ表示やメニューの `Raw HID を再接続（Vial 再取得）` でも即時再試行します。排他クライアントが終了または非排他化されると、自動で接続して Vial 実機キーマップ取得と行列監視へ移行します。メニューの `Vial 診断:` の `open成功`/`試行` と `再試行待ち` で再試行状況を確認できます。
- **`Vial ロック中` と表示される**: Vial が `fe 05` に `unlocked=0` を返しています。ロック中は行列要求がエコーで全ゼロになるため、KeyOverlay は行列ポーリングとキーマップ取得を止めています（自動アンロックはしません）。表示された解除コンボ（通常 `A + S`）を押し続けて解除してください（Headmouse も解除を案内します）。約 1 秒ごとに `fe 05` で再確認し、解除後に自動で keymap 取得・行列監視を再開します。
- **`キーマップ取得失敗` と表示される**: 接続はできているが `0x11` / `0x12` の取得がタイムアウトまたは不正応答でした。同梱プリセットまたは読み込んだ `.vil` を維持し、バックオフ再取得とメニューからの再取得を行います。`Vial 診断:` の `keymap失敗理由`、`応答一致/受信/無視/timeout` を確認してください。
- **他クライアントと同時使用時の混線**: Headmouse（非排他版）や CornixShow が同じ Raw HID に `[0x02,0x03,...]` や `[0xFE,0x05/0x06/0x07,...]` を送っても、KeyOverlay は待機中の要求種別に一致する応答だけを採用し、他コマンドの応答は読み飛ばします。`0x12` はオフセットと長さ、`0x11` はヘッダ、`fe 05` は unlock 状態の形、行列は `[0x02,0x03]` ヘッダと 8x7 長を照合します。タイムアウト時に他クライアントの応答を成功として誤確定しません。
- **行列が反応しない**: `Vial 診断:` の `行列poll` 回数が増えているか（オーバーレイ表示中のみ増えます。フェードアウト中は停止）、`最終poll` 時刻が更新されているか、`現在 Nセル` が押下に連動するかを確認してください。非表示中はポーリングしない仕様です。

### 診断 CLI

同じ `IOKitKeyboardMonitor` と `IOKitRawHIDTransport` / `VialRawHIDService` を使って、標準 HID のデバイス列挙・`IOHIDManagerOpen` の戻り値・値/キーコールバック数に加え、Raw HID のオープン結果、Vial unlock 状態、レイヤー数とキーコード例、行列の押下セル変化、応答選別カウンタを確認できます（入力内容は保存しません）。

```bash
cd keyboard-overlay
swift run KeyOverlayHIDDiagnose 30
```

実行中にキーボードを数回押すと、`経路 個別デバイス` / `経路 マネージャ`、`値`/`キー` の増加、監視対象デバイス名と排他デバイス名を確認できます。`EVENTS_RECEIVED:` が増えれば OS からアプリまで HID イベントが届いています。`SOURCE:` は各イベントを Cornix LP / Magic Keyboard のどちらと判定したか、`CORNIX_REPORT_COUNT:` は Cornix BLE キーボードの集計レポート数が増えたタイミング（Magic 打鍵では増えません）を示します。

Raw HID/Vial の出力例:

```text
RAW_HID_STATUS: Raw HID を開けませんでした (0xE00002C5（他プロセスが排他使用中） / 排他クライアント: pid 123, Headmouse)...
RAW_HID_STATUS: Raw HID 監視を開始しました (0xFF60/0x61)
RAW_HID_CONNECTION: connected=1 device=Cornix
VIAL_KEYMAP_FETCHED: layers=10 rows=8 cols=7 source=Raw HID（Vial 実機から取得）
VIAL_KEYMAP_SAMPLE: [0,0]=KC_ESC [0,1]=KC_Q [1,0]=KC_TAB [3,3]=KC_LSFT [7,5]=LT(1, KC_SPC)
VIAL_MATRIX_UPDATE: cells=1 positions=[0,0]
VIAL_MATRIX_UPDATE: cells=0 positions=[]
RAW_HID_FINAL_STATUS: Raw HID 接続済み（Vial キーマップ取得済み）
VIAL_UNLOCK_STATE: unlocked
VIAL_KEYMAP_FETCH_COUNT: 1 (attempts=1, layers=10)
VIAL_MATRIX_POLL_COUNT: 40 pressed=0
VIAL_DIAGNOSTICS: Raw HID open成功 1/試行 1 / Vial 解除済み / keymap成功 1回/試行 1回（10層） / 最終keymap 23:00:00 / 行列poll 40回（最終poll 23:00:05） / 最終変化 23:00:03・現在 0セル / 応答一致 90/受信 253・無視 76・timeout 0
RAW_HID_STATS: start=1 openOK=1 lastOpen=0x00000000 requests=91 incoming=253 matched=90 ignored=76 timeout=0 busy=0
```

`RAW_HID_STATUS` に排他エラーが出ても、排他クライアントが終了すれば `RAW_HID_STATUS: Raw HID 監視を開始しました` に続いて自動再接続します。`VIAL_UNLOCK_STATE: locked` の場合は解除コンボを押してから再実行してください。`VIAL_MATRIX_UPDATE` は押下セルの変化（`positions=[row,col;...]`）を示し、待機中は `VIAL_MATRIX_POLL_COUNT` が増えて `pressed=0` のまま `VIAL_DIAGNOSTICS` の最終 poll 時刻が更新されます。

### 署名変更後の許可

ad-hoc 署名はビルドごとに CDHash が変わるため、`.app` を差し替えた直後は入力監視が未許可に戻ることがあります。権限案内またはシステム設定で許可し直し、再起動または「入力監視を再開始」を実行してください。

## 既知の制限

- **署名**: ad-hoc 署名のみで、Developer ID 署名・公証（notarization）は行っていません。別マシンへ配布すると Gatekeeper の警告が出ます。再ビルドのたびに署名が変わるため、入力監視の許可を付け直す必要がある場合があります。
- **非 App Sandbox 前提**: `karabiner.json` 監視・グローバル HID 監視・Raw HID のためサンドボックス化していません。
- **Raw HID が開けない環境**: macOS の BLE 接続制約やファームウェアの違いで Usage Page `0xFF60` / Usage `0x61` が開けないことがあります。その場合は F13〜F19 フォールバック（監視 ON かつ Raw HID 未接続時）または手動レイヤー切替（監視 OFF 時も有効）を使ってください。Cornix LP のマトリクスは 8x7 固定、Vial プロトコルは 32 バイトレポート前提です。
- **Karabiner が物理デバイスを排他使用中のデバイス判定**: 内蔵 Magic Keyboard / Cornix LP の物理イベントは Karabiner の仮想キーボード経由になるため、HID デバイス名からは元の物理キーボードを区別できません。自動判定は Cornix BLE キーボードの `HandleReportCount` 差分で行います（BLE 接続された Cornix LP が必要）。カウンタが読めない場合は Raw HID マトリクス検出にフォールバックし、それも不可ならメニューで「Cornix LP (48)」を手動固定してください。`vial.rocks` 使用中は Cornix HID 監視を OFF にする運用のため、自動判定は BLE レポートカウンタで継続し、Raw HID レイヤー連動は手動レイヤーに切り替わります。
- **Headmouse が Raw HID を排他使用中（旧版）**: 旧 Headmouse は Raw HID を seize して開くため、KeyOverlay の Raw HID オープンは `0xE00002C5` になり、実機からのキーマップ取得・Raw マトリクスレイヤー解決はできません。その間、KeyOverlay は自動再試行を続けつつ、入力元判定は BLE キーボードレポート数で継続し、レイヤーは同梱 Vial 定義 / 読み込んだ `.vil` / F13〜F19 / 手動選択を使用します。旧 Headmouse の終了または非排他版への差し替え後は自動で接続します。
- **Vial ロック中**: Vial ファームウェアのロック中は VIA コマンドが無効なため、行列・キーマップは取得できません。KeyOverlay は自動アンロックせず、ロック中と解除コンボを表示して約 1 秒ごとに再確認します。Headmouse の解除案内に従って解除すると自動再開します。
- **Karabiner による排他デバイス**: 物理キーボードは `0xE00002C5` で開けないためスキップされます。これは異常ではなく Karabiner 運用時の想定動作です。仮想キーボードが存在しない環境で排他デバイスしかない場合は、メニューの `HID:` 診断に「排他 N 台」と表示されます。
- **`vial.rocks` 併用時**: Raw HID ハンドルを開いたままだと WebHID と競合します。`vial.rocks` 使用中は必ず「Cornix HID 監視」を OFF にし、終了後に ON へ戻してください。OFF 中は実機のレイヤー連動は行われず、手動レイヤー表示になります。
- **Karabiner の未対応範囲**: `from.simultaneous`、`frontmost_application_if` / `frontmost_application_unless` などの未対応条件を含むマニピュレータは誤適用を避けるため一致しません。`type` が `basic` 以外のもの、`to_delayed_action`、`to_if_alone` / `to_if_held_down` の遅延タイミング評価、`fn_function_keys` のラベル反映は未対応です（`fn_function_keys` はパース・保持のみ）。`devices` の全デバイス向け（identifiers 空）エントリは無視されます。
- **Vial `.vil` の表現差**: `layout` / `layers` / `keymap` の 2D/3D・フラット配列と数値キーコードに対応しますが、一般的な基本キーコード・`MO` / `LT` / `MT` / モディファイアラッパー以外の特殊な QMK キーコードは生の値や文字列のまま表示されます。
- **Apple 内蔵キーボードの Fn**: `fn` キーは表示用に同梱していますが、Apple の標準 HID ドライバ環境では Fn 単独が Page `0x07` の usage として通知されない場合があり、その場合は押下ハイライトされません。Touch ID キーも表示専用です。
- **レイアウト JSON の追加**: スキーマとローダーはデータ駆動ですが、同梱読み込みは `LayoutPresetID`（`magic_keyboard_jis` / `cornix_lp_48`）に対応します。`LayoutPresetID.cornixLP42` の case 名と `LayoutSelection.cornixLP42` の保存 raw 値 `cornix_lp_42` は既存設定との互換のため残しています。キーを変更する場合は `Sources/KeyOverlayCore/Resources/Presets/` の JSON を編集して再ビルドしてください（任意の外部 JSON をメニューからインポートする UI はありません）。
- **フェードアウトメニュー**: メニューは 4 つの既定値を提供します。`AppModel.setFadeOutDelay` 自体は 0.1 秒以上の任意値を受け付けます。
- **画面表示の実機確認**: Karabiner 排他環境（macOS 27 / Karabiner DriverKit VirtualHIDKeyboard）で、`IOHIDManagerOpen=0xE00002C5` の下で個別デバイス監視・打鍵表示・1.4 秒フェードアウトを確認しました。Liquid Glass の見た目・複数ディスプレイ間のドラッグは環境により目視確認が必要です。

## テスト

```bash
cd keyboard-overlay
swift test
```

`Tests/KeyOverlayTests/` の 10 テストクラス・93 テスト（`TestSupport.swift` を含む 11 ファイル）で、JIS 変換表、両プリセットの全キー網羅と物理座標、`.vil` パーサー、Vial の TRNS フォールバック / MO / LT、Raw HID プロトコル、unlock 状態デコードと応答ヘッダ・値 ID・オフセット・長さの照合、Karabiner パーサーと変数状態機械、デバイス判定とレイヤーモード、フェードと位置永続化、Raw HID サービスの表示中のみポーリング / OFF 時即時クローズ / 排他失敗のバックオフ再試行 / Vial ロック中の取得停止と解除後再開 / 他クライアント応答混線の無視とタイムアウト非誤確定、HID 診断サマリー、BLE レポート差分による仮想キーボード背後の入力元判定（Headmouse 排他時を含む）、取得した Vial キーマップと Raw 行列によるレイヤー表示切替を含む AppModel 全体の統合動作を検証します。
