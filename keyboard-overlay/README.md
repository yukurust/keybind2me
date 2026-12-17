# KeyOverlay

<p align="center">
  <img src="docs/screenshots/app-icon.png" width="128" alt="KeyOverlay app icon">
</p>

macOS 26（Tahoe）以降向けの、メニューバー常駐型キーボードオーバーレイアプリです。物理キーボードの打鍵に連動して、選択中のレイアウトのキーを画面下部に **Liquid Glass のキー単体オーバーレイ**として表示します。

**インストール直後から、入力監視（Input Monitoring）の許可だけで使えます。** Cornix LP・Vial・Karabiner-Elements は必要な人だけが有効にするオプションです。Xcode は不要で、GitHub Releases のアプリをダウンロードして起動できます。

## スクリーンショット

| 標準 JIS レイアウト（既定・ダーク） | 標準 JIS レイアウト（ライト） |
| --- | --- |
| ![Standard JIS overlay dark](docs/screenshots/overlay-standard-jis.png) | ![Standard JIS overlay light](docs/screenshots/overlay-standard-jis-light.png) |

| 標準 US レイアウト | カスタム JSON レイアウト |
| --- | --- |
| ![Standard US overlay](docs/screenshots/overlay-standard-us.png) | ![Custom JSON overlay](docs/screenshots/overlay-custom-json.png) |

| 設定ウィンドウ（一般・ダーク） | 設定ウィンドウ（入力・連携・ライト） |
| --- | --- |
| ![Settings general dark](docs/screenshots/settings-general-dark.png) | ![Settings integrations light](docs/screenshots/settings-integrations-light.png) |

| このアプリについて | 初回の権限案内 |
| --- | --- |
| ![Settings about dark](docs/screenshots/settings-about-dark.png) | ![Permission guide dark](docs/screenshots/permission-guide-dark.png) |

既存の Cornix LP（48キー）プリセットと Vial レイヤー表示も利用できます（Vial Raw HID 連携を ON にした場合）。

![Cornix LP overlay](docs/screenshots/overlay-cornix-lp.png)

## 特徴

- **Liquid Glass のキー単体オーバーレイ** — 枠線・背景・影のない透明な `NSPanel` に、キーごとの `Shape` で `.glassEffect` を描画。押下キーと長押しレイヤーの起点キーはブランドに合わせたモノクロ／紫の tint とわずかなスケール変化でハイライトします。
- **入力監視だけで動作** — Vial / Karabiner / Cornix がなくても、標準 JIS・標準 US キーボードを表示できます。MacBook 内蔵・外付けを問わず標準 HID キーボードに反応し、Shift などの修飾キーで JIS / US のシフト記号を切り替えます。
- **柔軟なレイアウト選択** — 標準 JIS（既定・81キー）、標準 US（76キー）、Magic Keyboard (JIS)（81キー）、Cornix LP (48キー)、カスタム JSON、自動判定。
- **カスタムバインディング JSON** — 任意の物理配置・キーラベル・バインディング・レイヤーを JSON で定義して読み込み・リセットできます（[スキーマ](#カスタムバインディング-json-スキーマ)）。
- **オプションの Vial Raw HID 連携（既定 OFF）** — ON にすると Cornix LP の実機キーマップ自動取得、Vial unlock 監視、Raw HID マトリクスによるレイヤー解決、Cornix BLE レポート数による入力元判定が有効になります。OFF の間は Raw HID デバイスを開かず、Vial リクエストも送信しません。
- **オプションの Karabiner-Elements 連携（既定 OFF）** — ON にすると `~/.config/karabiner/karabiner.json` を読み取り専用で監視し、simple_modifications / complex_modifications / 変数レイヤーを表示へ反映します。OFF の間はファイルを監視・読み込みしません。
- **オーバーレイ設定** — フェードアウト時間（既定 1.4 秒）、表示位置のドラッグ調整と保存、画面下部中央へのリセット、手動レイヤー切替、F13〜F19 のレイヤーフォールバック、HID デバイス別レイアウト。
- **プライバシー重視** — キー入力の内容をディスクに保存せず、ネットワーク送信も行いません。
- **白黒基調の UI** — アイコンとブランドアクセントにレインボーグラデーションを使い、メニューバー・権限案内・設定ウィンドウはライト／ダーク両対応のモノクロ基調です。

## 必要要件

- **macOS 26.0（Tahoe）以降**（Liquid Glass API のため。macOS 15 以前では動作しません）
- **入力監視（Input Monitoring）権限** — 標準キーボード入力の監視に必要です。
- **Xcode は不要**（GitHub Releases のビルド済みアプリを利用する場合）
- 以下は**任意**です。なくても起動・表示できます。
  - Cornix LP / Vial Raw HID 連携
  - Karabiner-Elements 連携
  - カスタムバインディング JSON

## ダウンロードして使う（GitHub Releases）

1. このリポジトリの **Releases** ページから、最新の `KeyOverlay-<version>.zip` または `KeyOverlay-<version>.dmg` をダウンロードします。
2. zip を展開するか dmg を開き、`KeyOverlay.app` を `/Applications` などに配置します。
3. `KeyOverlay.app` を起動します。ad-hoc 署名・未公証のため、初回に Gatekeeper の警告が出る場合があります。Finder で `KeyOverlay.app` を右クリック →「開く」を選ぶか、システム設定の「プライバシーとセキュリティ」から起動を許可してください。
4. 「入力監視の許可が必要です」と表示されたら、案内に従って **システム設定 > プライバシーとセキュリティ > 入力監視** を開き、**KeyOverlay** を ON にします。一覧にない場合は「+」でアプリを追加してください。
5. 許可後に KeyOverlay を一度終了して再起動します（またはメニュー／設定の「入力監視を再開始」）。
6. キーボードを押すと画面下部中央にオーバーレイが表示されます。メニューバーアイコンから「設定…」を開き、レイアウトやオプションを変更できます。

> **署名について**: このアプリは Apple Developer ID 署名・公証（notarization）を行っていません。ad-hoc 署名のため、アプリを再ビルドして差し替えると macOS が入力監視の許可を無効にすることがあります。その場合はシステム設定で KeyOverlay を OFF → ON し直すか、削除して再追加し、アプリを再起動してください。

> **既存ユーザー向けの変更**: 一般ユーザー向けの既定として、**Vial Raw HID 連携**と **Karabiner-Elements 連携**は既定 OFF になりました。以前と同じ動作にしたい場合は、設定の「入力・連携」またはメニューでそれぞれのトグルを ON にしてください。旧来の Vial HID 監視設定は新しい既定 OFF に合わせて自動移行されません。既存の Cornix LP プリセット・`.vil` ファイル・手動レイヤー・F13〜F19 フォールバックは引き続き利用できます。

## 初回起動と権限の流れ

1. 初回起動時に `IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)` で入力監視の状態を確認します。未許可の場合は「入力監視の許可が必要です」という簡潔な案内ウィンドウを表示します。
2. 「許可をリクエスト」を押すか、「システム設定を開く」から **システム設定 > プライバシーとセキュリティ > 入力監視** を開きます。
3. 一覧で **KeyOverlay** を ON にします（表示されない場合は「+」でアプリを追加）。
4. KeyOverlay を一度終了して再起動します。許可後に反応しない場合は、メニューまたは設定の「入力監視を再開始」を押してください。

入力監視以外の権限（アクセシビリティ、画面収録など）は不要です。グローバルショートカット（Carbon `RegisterEventHotKey`）とオプションの Karabiner 設定監視にも追加権限は必要ありません。

## 使い方

メニューバーアイコン（テンプレート画像）をクリックすると、以下を操作できます。同じ項目の多くは「設定…」（⌘,）ウィンドウからも変更できます。

- **設定…** — 「一般」「表示」「入力・連携」「このアプリについて」の 4 タブ。
- **表示位置を調整（ドラッグで移動）** — ON の間だけオーバーレイをドラッグ移動できます。OFF に戻した時点で座標を保存します。通常はクリックスルーでフォーカスを奪いません。
- **画面下部中央へリセット** — 保存済みの位置を消してメインディスプレイの下部中央へ戻します。
- **レイアウト** — 自動判定 / 標準キーボード (JIS) / 標準キーボード (US) / Magic Keyboard (JIS) / Cornix LP (48) / カスタム JSON。
- **手動レイヤー** — 現在のレイアウトのレイヤーを選択（前／次／直接）。
- **フェードアウト時間** — 0.8 / 1.4（既定）/ 2.0 / 3.0 秒。
- **F13〜F19 を Layer 1〜7 に割当** — レイヤーキーや Raw HID が使えない場合のフォールバック（既定 ON）。
- **Vial Raw HID 連携** — OFF では Raw HID を開かず、標準キーボード入力のみを使用。ON のときだけ「Raw HID を再接続」「Vial キーマップ (.vil) を読み込む」「内蔵 Vial レイヤーに戻す」と Vial 診断を表示します。
- **Karabiner-Elements 連携** — OFF では `karabiner.json` を監視・読み込みせず、標準 HID キーコードから標準 JIS / US ラベルを表示。ON のときだけ「Karabiner 設定を再読み込み」と状態を表示します。
- **カスタムバインディング JSON を読み込む… / 標準 JIS に戻す** — 任意のカスタムレイアウトを読み込み・解除します。
- **状態と診断** — 権限、HID、Vial、Karabiner、入力元、最終入力、ショートカットの状態を確認できます。
- **権限と入力監視について… / 終了**

### グローバルショートカット

| ショートカット | 動作 |
| --- | --- |
| `⌃⌥⌘H` | Vial Raw HID 連携（旧 Cornix HID 監視）の ON / OFF |
| `⌃⌥⌘,` | 前の手動レイヤー |
| `⌃⌥⌘.` | 次の手動レイヤー |

## レイアウト一覧

| レイアウト | キー数 | 説明 |
| --- | --- | --- |
| 標準キーボード (JIS) | 81 | **既定**。一般的な JIS 配列。Vial / Karabiner なしで動作 |
| 標準キーボード (US) | 76 | 一般的な US ANSI 配列。Vial / Karabiner なしで動作 |
| Magic Keyboard (JIS) | 81 | MacBook 内蔵 Magic Keyboard (JIS)。既存プリセット |
| Cornix LP (48) | 48 | 左右分割・48キー。10 レイヤーの Vial キーマップを同梱 |
| カスタム JSON | 任意 | ユーザーが定義した物理配置・ラベル・バインディング・レイヤー |
| 自動判定 | — | 接続・打鍵した HID デバイスに合わせて Magic Keyboard / Cornix LP を切替 |

標準 JIS / US と Magic Keyboard (JIS) は、同じ標準 HID キーコードから **JIS** または **US** の印字テーブルでラベルを生成します。Shift などの修飾キーを押している間はシフト側の legend に切り替わります。

## オプションと設定一覧

設定は `UserDefaults`（bundle id `com.yukurust.KeyOverlay`、未バンドル実行時は標準ドメイン）に保存されます。

| 設定 | 既定 | 説明 | 永続化キー |
| --- | --- | --- | --- |
| レイアウト | `standard_jis` | 表示するレイアウト | `keyoverlay.layoutSelection` |
| フェードアウト時間 | `1.4` 秒 | 最後のキーを離してから非表示になるまで | `keyoverlay.fadeOutDelay` |
| F13〜F19 レイヤーフォールバック | ON | F13〜F19 押下中を Layer 1〜7 として扱う | `keyoverlay.fallbackFnLayerEnabled` |
| 手動レイヤー | `0` | 手動選択中のレイヤー | `keyoverlay.manualLayerIndex` |
| Vial Raw HID 連携 | **OFF** | Cornix LP の Raw HID 監視・Vial 取得・BLE 入力元判定 | `keyoverlay.vialRawHIDEnabled` |
| Karabiner-Elements 連携 | **OFF** | `karabiner.json` 監視・リマップ・変数レイヤー | `keyoverlay.karabinerIntegrationEnabled` |
| Vial キーマップ（.vil） | なし | 読み込んだ `.vil` のパス（読み取り専用参照） | `keyoverlay.vialKeymapPath` |
| カスタムバインディング JSON | なし | 読み込んだカスタム JSON のパス | `keyoverlay.customLayoutPath` |
| 表示位置 | 保存なし | 位置調整を OFF にした際の座標と画面 ID | `keyoverlay.position.x` / `.y` / `.screenID` / `.hasStored` |

不正な保存値（未知のレイアウト ID、負のレイヤー番号、0 以下のフェード時間、読めないカスタム JSON など）はクラッシュせず、標準 JIS・0 レイヤー・既定の 1.4 秒などへフォールバックします。

## カスタムバインディング JSON スキーマ

設定の「入力・連携」→「カスタムバインディング JSON」、またはメニューの「カスタムバインディング JSON を読み込む…」から任意の JSON ファイルを読み込めます。ファイルは読み取り専用で参照し、保存するのはパスのみです。読み込みに失敗した場合は現在のレイアウトを維持し、診断情報にエラーを表示します。

同梱サンプル: [`Sources/KeyOverlayCore/Resources/Examples/custom_keyboard_example.json`](Sources/KeyOverlayCore/Resources/Examples/custom_keyboard_example.json)

### トップレベル

```json
{
  "schemaVersion": 1,
  "presetId": "custom",
  "name": "My Keyboard",
  "description": "任意の説明",
  "labelStyle": "jis",
  "keys": [],
  "layers": []
}
```

| フィールド | 必須 | 説明 |
| --- | --- | --- |
| `schemaVersion` | 必須 | `1` のみ対応 |
| `presetId` | 必須 | `"custom"` を指定（読み込み時に `custom` へ正規化されます） |
| `name` | 必須 | 設定画面・メニューに表示する名前 |
| `description` | 必須 | 説明文（空でも可） |
| `labelStyle` | 任意 | `"jis"`（既定）または `"us"`。標準 HID キーコードの印字テーブルを選びます |
| `matrix` | 任意 | `{ "rows": 8, "cols": 7 }` のようなスイッチマトリクス定義。指定する場合はキーの `matrix` が範囲内である必要があります |
| `keys` | 必須 | 物理配置の定義（1 個以上）。`id` は一意 |
| `layers` | 任意 | レイヤー定義の配列。省略時は 1 レイヤー（各キーの `defaultCode`） |

### キー定義（`keys[]`）

```json
{
  "id": "k00",
  "matrix": [0, 0],
  "x": 0, "y": 0, "w": 1, "h": 1,
  "r": 0, "rx": 0, "ry": 0,
  "shape": "rect",
  "defaultCode": "escape",
  "hidUsage": 104
}
```

- `id`（必須）: キーを一意に識別する文字列。
- `matrix`（任意）: `[row, col]`。Vial / マトリクス連携用。
- `x` / `y` / `w` / `h`（必須）: 1u を 1 とする位置とサイズ。`w` / `h` は正の数。
- `r`（任意、既定 0）: 回転角（度）。
- `rx` / `ry`（任意、既定 0）: キー左上からの回転ピボット（u）。両方 0 の場合は中心。
- `shape`（任意、既定 `"rect"`）: `"rect"` または `"jis_enter"`（逆L字 Return を単一の閉じた図形として描画）。
- `defaultCode`（必須）: ベースレイヤーのバインディング。標準 HID / Karabiner key_code（例 `escape`, `a`, `hyphen`, `left_shift`）、QMK / Vial キーコード（例 `KC_ESC`, `KC_2`, `MO(1)`, `LT(1, KC_SPC)`, `LSFT(KC_2)`）、または任意の表示文字列（例 `"Copy"`）を指定できます。
- `hidUsage`（任意）: このキーを押したときに発生する物理 USB HID Keyboard/Keypad usage（`0x04`〜、例: F13 = `0x68` = `104`）。`defaultCode` が `MO(1)` のような物理 HID 出力を持たないアクションの場合に、実キーからレイヤーを発動させるために指定します。省略時は `defaultCode` から HID usage を推定します。

### レイヤー（`layers[]`）

```json
{
  "name": "Macro",
  "keys": {
    "k00": "escape",
    "k01": "Copy",
    "k02": "Paste",
    "k20": "KC_TRNS",
    "k23": "KC_LEFT"
  }
}
```

- レイヤーは配列順に Layer 0, 1, ... となります。
- `keys` は `キーID: バインディング` のマップです。**すべてのキーを書く必要はありません**。省略したキーは下位レイヤー（最終的には `defaultCode`）へフォールバックします。
- `KC_TRNS`（または `_______` / `TRANSPARENT` など）は透明キーとして下位レイヤーへフォールバックします。`KC_NO` は無効キー（`—` 表示）です。
- `MO(n)` / `LT(n, KC_X)` は長押しレイヤーキーとして `L<n>` バッジを表示し、押下中は対象レイヤーを表示します。物理キーから自動発動させるには、そのキーに `hidUsage` を指定してください。
- 物理キーからのレイヤー発動がない場合でも、設定／メニューの「手動レイヤー」または F13〜F19 フォールバック（既定 ON）でレイヤーを切り替えられます。
- バインディングが既知のキーコードでない文字列（例 `"Copy"`, `"Select All"`）は、そのままラベルとして表示されます。これにより Vial / Karabiner 以外の任意のバインディングを表現できます。
- Karabiner-Elements 連携を ON にしている場合、標準 HID / QMK キーコードから解決した出力に Karabiner のリマップと変数レイヤーがさらに重なって表示されます。

### 最小例

```json
{
  "schemaVersion": 1,
  "presetId": "custom",
  "name": "2キーパッド",
  "description": "例",
  "labelStyle": "us",
  "keys": [
    { "id": "a", "x": 0, "y": 0, "w": 1, "h": 1, "defaultCode": "hyphen" },
    { "id": "b", "x": 1, "y": 0, "w": 1, "h": 1, "defaultCode": "a" }
  ],
  "layers": [
    { "name": "Base", "keys": { "a": "hyphen", "b": "a" } },
    { "name": "Alt", "keys": { "b": "Copy" } }
  ]
}
```

## オプション 1: Vial Raw HID 連携（既定 OFF）

**既定では OFF** です。OFF の間は Raw HID 用の `IOHIDManager` を生成・オープンせず、`0xFF60/0x61` への Vial リクエストも送信せず、Cornix BLE レポートカウンタも読み取りません。入力監視の権限だけで動作します。

**ON にすると、レイアウトが標準キーボード (JIS / US) のままなら自動的に「自動判定」へ切り替わります。** Cornix LP の自動判定は「自動判定」レイアウトでのみ動作するため、Vial Raw HID 連携を ON にしたときに標準レイアウトのままだと Cornix LP が 48 キーレイアウトへ切り替わらないためです。既に Vial が ON の状態で設定やメニューから明示的に標準キーボードを選び直した場合は、その選択を維持しつつ「自動判定に切り替える」案内を表示します。Cornix LP / Magic Keyboard / カスタム JSON を手動選択している場合は、その選択を変更しません。

ON にすると、既存の Cornix LP / Vial 連携が有効になります。

- **Raw HID 共有** — 専用の `IOHIDManager`（Usage Page `0xFF60` / Usage `0x61`）を非排他（`kIOHIDOptionsTypeNone`）で開き、Headmouse / CornixShow などと同じインターフェースを共有します。`IOHIDManagerOpen` が `kIOReturnExclusiveAccess` 等で失敗した場合は、詳細（IOReturn と排他クライアント）を状態に残しつつ 0.5 秒〜最大 5 秒の指数バックオフで再試行します。オーバーレイ表示時やメニューの「Raw HID を再接続（Vial 再取得）」でも即時再試行します。
- **Vial unlock 監視** — 接続後に Vial の `fe 05` で unlock 状態を確認します。ロック中（`unlocked=0`）は行列・キーマップが取得できない旨と解除コンボ（既定 `A + S`）を状態表示し、自動アンロック（`fe 06` / `fe 07`）は行いません。約 1 秒ごとに再確認し、解除後にキーマップ取得・行列監視を再開します。
- **実機キーマップ自動取得** — 解除済みなら `0x11` でレイヤー数を取得し、`0x12` で全レイヤー・全行列のキーコードを取得して表示へ反映します。失敗時は同梱プリセット / 読み込んだ `.vil` を維持し、バックオフ再取得します。
- **Raw HID マトリクス** — 8x7 スイッチマトリクスを取得し、`MO(layer)` / `LT(layer, kc)` の長押しでアクティブレイヤーと起点キーを解決します。列 6 はロータリーエンコーダ用としてキーには含めません。
- **Cornix BLE 入力元判定** — Karabiner の仮想キーボード背後にある物理キーボードを、Cornix LP の BLE キーボード `IOHIDUserDevice` の集計レポート数（`HandleReportCount`）の差分で判定します。キーの内容は読み取りません。BLE カウンタが読めない環境では Raw HID マトリクスで検出し、それも不可ならメニューで手動固定できます。
- **応答の選別** — 他クライアントの Raw HID 応答が混線しても、待機中の要求種別（`fe 05`、`0x11`、`0x12` のオフセット・長さ、`0x02 0x03` マトリクスのヘッダと長さ）に一致する応答だけを採用します。
- **`.vil` 読み込み** — 設定またはメニューの「Vial キーマップ (.vil) を読み込む…」で Vial エクスポート JSON を Cornix LP のレイヤー定義に適用します（読み取り専用、保存するのはパスのみ）。「内蔵 Vial レイヤーに戻す」で同梱プリセットに戻ります。
- **ポーリング制御** — 行列ポーリングはオーバーレイ表示中（打鍵中）のみ行い、フェードアウト完了後に停止します。unlock 確認とキーマップ取得は表示状態に関係なく行います。

> `vial.rocks`（WebHID）などを併用する場合は、Vial Raw HID 連携を一時的に OFF にしてください。OFF にすると Raw HID のハンドルを即座に解放します。

## オプション 2: Karabiner-Elements 連携（既定 OFF）

**既定では OFF** です。OFF の間は `~/.config/karabiner/karabiner.json` を監視・読み込みせず、物理キーの標準 HID キーコードから標準 JIS / US ラベルを表示します。

ON にすると、`~/.config/karabiner/karabiner.json` を `DispatchSourceFileSystemObject` で読み取り専用監視し、更新時に選択中プロファイル（`"selected": true`）を自動再パースします。ファイルは一切書き換えません。読み込み失敗時は直前の設定を維持し、診断情報にエラーを表示します。

対応範囲:

- `simple_modifications`（プロファイル／デバイス別）
- `complex_modifications` の `type: "basic"` かつ `from.key_code` のマニピュレータ
- `to` / `to_if_alone` / `to_if_held_down` / `to_after_key_up`
- `set_variable`（`key_up_value` を含む）と `variable_if` / `variable_unless`
- `device_if` / `device_unless`（`vendor_id`, `product_id`, `is_built_in_keyboard`, `is_keyboard`, `product`, `location_id`）
- `from.modifiers`（`mandatory` / `optional` / `any`）

未対応・注意点:

- `from.simultaneous`、`frontmost_application_if/unless` などの未対応条件を含むマニピュレータは誤適用を避けるため一致しません。
- `type` が `basic` 以外のもの、`to_delayed_action`、`to_if_alone` / `to_if_held_down` の遅延タイミング評価、`fn_function_keys` のラベル反映は未対応です（`fn_function_keys` はパース・保持のみ）。
- `devices` の全デバイス向け（identifiers 空）エントリは無視されます。
- メニューの「Karabiner 設定を再読み込み」で手動再パースもできます。

## プライバシー

- **打鍵履歴・入力文字列・キーログをディスクに保存しません。** 押下状態はメモリ内の一時的な集合と表示状態のみです。
- **ネットワーク通信・テレメトリはありません。**
- Karabiner 設定と `.vil` / カスタム JSON は読み取り専用で参照します。Karabiner 設定の書き換えや Vial 実機へのキーマップ書き込みは行いません。
- Vial Raw HID 連携を ON にした場合、実機から取得したキーマップはセッション中の表示にのみ使用します（ディスクへは保存しません）。
- 診断表示・診断 CLI（開発者向け）はデバイス数・コールバック数・`IOReturn`・集計レポート数などを扱います。CLI を明示的に実行した場合に限り、Vial 確認用のキーマップ例や押下セル位置を出力しますが、入力内容をディスクへ保存しません。

## 開発者向け

### 必要なもの

- macOS 26.0 以降
- Swift 6.2 以降のツールチェーン（Xcode / Command Line Tools）
- SwiftPM。Apple Developer アカウントは不要です（ローカル利用は ad-hoc 署名のみ）。

### ビルドとテスト

```bash
cd keyboard-overlay
swift build
swift test
```

サンドボックスや CI 環境で SwiftPM の内部サンドボックスが使えない場合は `--disable-sandbox` を付けます。

```bash
swift build --disable-sandbox
swift test --disable-sandbox
```

### 開発用プレビュー（実 HID・権限なしで描画確認）

`KEYOVERLAY_PREVIEW` で隔離された `UserDefaults` とモック HID を使い、オーバーレイだけを表示できます。

```bash
KEYOVERLAY_PREVIEW=standard swift run KeyOverlay   # 標準 JIS（省略時は standard）
KEYOVERLAY_PREVIEW=us       swift run KeyOverlay   # 標準 US
KEYOVERLAY_PREVIEW=magic    swift run KeyOverlay   # Magic Keyboard (JIS)
KEYOVERLAY_PREVIEW=cornix   swift run KeyOverlay   # Cornix LP (48)（手動レイヤー）
KEYOVERLAY_PREVIEW=custom   swift run KeyOverlay   # 同梱のカスタム JSON サンプル
```

`--preview standard` のような引数でも指定できます。

### `.app` バンドルと GitHub Releases 用成果物

```bash
cd keyboard-overlay
./scripts/build-app.sh
open dist/KeyOverlay.app
```

`scripts/build-app.sh` は以下を行います。

1. SwiftPM で release ビルド（`CONFIGURATION=debug` で変更可能）
2. `dist/KeyOverlay.app` を組み立て、実行ファイル・`KeyOverlay_KeyOverlayCore.bundle`（プリセット、サンプル、ブランディング画像）・`AppIcon.icns`・`Info.plist` を配置
3. ネストしたリソースバンドルとアプリ本体を `codesign --force --sign -` で ad-hoc 署名し、`codesign --verify --deep --strict` で検証
4. `dist/KeyOverlay-<version>.zip` を作成し、展開後のアプリの署名・Info.plist・アイコンを再検証
5. `dist/KeyOverlay-<version>.dmg` を作成し、`hdiutil verify` で検証（`MAKE_DMG=0` で省略可能）

主な環境変数:

| 変数 | 既定 | 説明 |
| --- | --- | --- |
| `CONFIGURATION` | `release` | SwiftPM ビルド構成 |
| `DIST_DIR` | `<repo>/dist` | 出力先ディレクトリ |
| `VERSION` | `scripts/Info.plist` の値 | `CFBundleShortVersionString` と成果物名を上書き |
| `BUILD_NUMBER` | `scripts/Info.plist` の値 | `CFBundleVersion` を上書き |
| `MAKE_DMG` | `1` | `0` で dmg 作成を省略 |
| `VERIFY_APP` | `1` | `0` で追加検証を省略 |
| `KEYOVERLAY_DISABLE_SWIFTPM_SANDBOX` | `0` | `1` で SwiftPM に `--disable-sandbox` を渡す |

**GitHub Releases の作成手順（例）**:

```bash
git tag v1.0.0
git push origin v1.0.0
gh release create v1.0.0 \
  keyboard-overlay/dist/KeyOverlay-1.0.0.zip \
  keyboard-overlay/dist/KeyOverlay-1.0.0.dmg \
  --title "KeyOverlay 1.0.0" \
  --notes "初回公開リリース。標準キーボード JIS/US に対応し、Vial / Karabiner 連携は既定 OFF のオプションに変更しました。"
```

リリース本文には、macOS 26 以降が必要であること、ad-hoc 署名・未公証のため初回に Gatekeeper の警告と入力監視の許可が必要であることを記載してください。バージョンを上げる場合は `scripts/Info.plist` の `CFBundleShortVersionString` / `CFBundleVersion` を更新するか、`VERSION` / `BUILD_NUMBER` を指定してビルドします。

### アイコンとブランディング

- アプリアイコン: `Resources/AppIcon.icns`、元データ `Resources/AppIcon-1024.png`、SVG ソース [`Resources/IconSources/KeyOverlayIcon.svg`](Resources/IconSources/KeyOverlayIcon.svg)
- メニューバー用テンプレート画像: [`Resources/IconSources/MenuBarIconTemplate.svg`](Resources/IconSources/MenuBarIconTemplate.svg) から生成した PNG（`Sources/KeyOverlayCore/Resources/Branding/`）
- 再生成: `./scripts/make-icon.sh`（`rsvg-convert`、`sips`、`iconutil` を使用）
- `scripts/Info.plist` の `CFBundleIconFile` / `CFBundleIconName` は `AppIcon` を指定しています。

### QA 用の環境変数

| 変数 | 説明 |
| --- | --- |
| `KEYOVERLAY_OPEN_SETTINGS=general\|appearance\|integrations\|about` | 起動時に設定ウィンドウを指定タブで開く（`--settings` 引数も可） |
| `KEYOVERLAY_APPEARANCE=light\|dark` | ライト／ダーク外観を強制（スクリーンショット確認用） |
| `KEYOVERLAY_DISABLE_PERMISSION_ALERT=1` | 初回の権限案内ウィンドウを抑止 |
| `KEYOVERLAY_SCREENSHOT_DIR=/path/to/dir` | `swift test --filter testExportScreenshotsWhenRequested` でオフスクリーン描画のスクリーンショットを書き出す |

### 診断 CLI（開発者向け）

同じ `IOKitKeyboardMonitor` / `IOKitRawHIDTransport` / `VialRawHIDService` を使って、標準 HID のデバイス列挙、`IOHIDManagerOpen` の戻り値、値／キーコールバック数、Raw HID のオープン結果、Vial unlock 状態、レイヤー数とキーコード例、行列の押下セル変化、応答選別カウンタを確認できます（入力内容は保存しません）。

```bash
cd keyboard-overlay
swift run KeyOverlayHIDDiagnose 30
```

診断 CLI は Raw HID / Vial を直接確認する開発者向けツールです。一般ユーザーは設定／メニューの「状態と診断」で状態を確認できます。

## ファイル構成

```
keyboard-overlay/
├── Package.swift                        # Swift Package（macOS 26+、KeyOverlayCore + KeyOverlay + KeyOverlayHIDDiagnose）
├── README.md
├── docs/screenshots/                    # README 用スクリーンショット
├── Resources/
│   ├── AppIcon.icns                     # アプリアイコン（全サイズ）
│   ├── AppIcon-1024.png
│   └── IconSources/                     # SVG ソース（アプリアイコン / メニューバーテンプレート）
├── scripts/
│   ├── build-app.sh                     # .app / zip / dmg 生成・ad-hoc 署名・検証
│   ├── make-icon.sh                     # SVG から icns / PNG を再生成
│   └── Info.plist                       # Info.plist テンプレート（LSUIElement / AppIcon）
├── Sources/
│   ├── KeyOverlay/
│   │   └── KeyOverlayApp.swift          # @main SwiftUI App、MenuBarExtra（テンプレートアイコン）
│   ├── KeyOverlayHIDDiagnose/
│   │   └── main.swift                   # 実機 HID / Vial 診断 CLI
│   └── KeyOverlayCore/
│       ├── Models/
│       │   ├── HIDTypes.swift           # HIDDeviceInfo, KeyboardHIDEvent, MatrixPosition
│       │   ├── KeyLayout.swift          # JSON スキーマ、KeyDefinition、KeyLayoutPreset、LayoutGeometry
│       │   ├── KeyPresentation.swift    # キー表示モデル、LayerBadge、LayerStatus
│       │   └── OverlaySettings.swift    # LayoutSelection、FadeDelayOption、SettingsStore
│       ├── InputHID/                    # 標準 HID / Raw HID / Vial
│       │   ├── HIDPermission.swift      # 入力監視 TCC 確認・リクエスト
│       │   ├── KeyboardHIDMonitor.swift # 標準キーボード用 IOHIDManager（0x01/0x06）
│       │   ├── RawHIDTransport.swift     # Raw HID トランスポート抽象 / モック
│       │   ├── IOKitRawHIDTransport.swift # Raw HID 用 IOHIDManager（0xFF60/0x61）
│       │   ├── VialRawHIDService.swift  # 再試行・unlock 監視・キーマップ取得・行列ポーリング（Vial オプション）
│       │   └── CornixKeyboardReportCounter.swift # Cornix BLE レポート数・排他クライアント診断
│       ├── Resolvers/                   # 変換・パーサー・状態解決
│       │   ├── JISKeyTable.swift        # JIS ラベル表、HID Usage ↔ key_code（USKeyTable も同梱）
│       │   ├── QMKKeycode.swift         # QMK/Vial キーコード解釈 + generic binding 解釈
│       │   ├── GenericLayoutResolver.swift # 標準・カスタムレイアウトのラベル / レイヤー解決
│       │   ├── VialProtocol.swift       # VIA/Vial 32 バイトレポート
│       │   ├── VialKeymapParser.swift   # .vil JSON パーサー
│       │   ├── VialLayerResolver.swift  # KC_TRNS フォールバック、MO/LT レイヤー解決
│       │   ├── CornixLayerState.swift   # Raw HID / F13-F19 / 手動レイヤーモード
│       │   ├── CornixKeyboardSourceClassifier.swift # BLE レポート差分による入力元判定
│       │   ├── DeviceLayoutMatcher.swift # デバイス判定
│       │   ├── KarabinerModels.swift
│       │   ├── KarabinerParser.swift
│       │   ├── KarabinerResolver.swift
│       │   ├── OverlayFadeController.swift
│       │   └── PanelPositionStore.swift
│       ├── UI/
│       │   ├── BrandAssets.swift        # アイコン・テンプレート画像の読み込み
│       │   ├── BrandTheme.swift         # 白黒テーマ、ブランドグラデーション、ボタン／カード
│       │   ├── OverlayPanel.swift       # borderless 透明 NSPanel、位置制御
│       │   ├── OverlayView.swift        # GlassEffectContainer、キー描画
│       │   ├── PermissionGuideView.swift # 権限案内ウィンドウ
│       │   └── SettingsView.swift       # Amical 風設定ウィンドウ（一般 / 表示 / 入力・連携 / このアプリについて）
│       ├── App/
│       │   ├── AppDelegate.swift
│       │   ├── AppEnvironment.swift     # プレビュー / QA 用起動オプション
│       │   ├── AppModel.swift           # 統合モデル（オプション既定 OFF・カスタム JSON・レイアウト・レイヤー）
│       │   ├── MenuBarView.swift        # メニューバー
│       │   ├── GlobalHotKey.swift
│       │   ├── KarabinerConfigWatcher.swift
│       │   └── Permissions.swift
│       └── Resources/
│           ├── Presets/                 # standard_jis.json / standard_us.json / magic_keyboard_jis.json / cornix_lp_48.json
│           ├── Examples/                # custom_keyboard_example.json
│           └── Branding/                # AppIcon-1024.png / MenuBarIconTemplate*.png
└── Tests/KeyOverlayTests/
    ├── JISTests.swift                   # JIS / US ラベル、HID usage 対応
    ├── PresetTests.swift                # 同梱プリセットの完全性、座標、スキーマ検証
    ├── VialTests.swift                  # .vil パーサー、レイヤー解決、Vial プロトコル
    ├── KarabinerTests.swift             # Karabiner パーサー、リマップ、変数状態機械
    ├── DeviceLayerTests.swift           # デバイス判定、手動レイヤー、F13-F19
    ├── FadePositionTests.swift          # フェード、位置保存・復元
    ├── RawHIDServiceTests.swift         # キーマップ取得、ポーリング、排他再試行、ロック
    ├── KeyboardMonitorDiagnosticsTests.swift
    ├── CornixSourceClassifierTests.swift
    ├── AppModelTests.swift              # 統合動作（Vial / Karabiner / レイヤー / 再試行）
    ├── ReleaseDefaultsTests.swift       # 既定 OFF、Vial / Karabiner ON/OFF、標準 JIS/US、カスタム JSON、設定永続化・フォールバック
    ├── BrandingRenderTests.swift        # アイコン検証、白黒テーマのオフスクリーン描画、ビルド済み app 起動確認
    └── TestSupport.swift
```

## テスト

```bash
cd keyboard-overlay
swift test
```

テストは以下を検証します。

- 標準 JIS / US / Magic / Cornix の各プリセット、座標、JIS・US ラベル、QMK キーコード解釈
- `.vil` パーサー、Vial レイヤー解決（`KC_TRNS` フォールバック、`MO` / `LT`）、Vial プロトコルと応答照合
- Karabiner パーサー、simple / complex リマップ、変数レイヤー、状態機械
- **既定の一般ユーザー向け動作**: Vial Raw HID 連携 OFF では Raw HID をオープン・停止・リクエスト・カウンタ読取しないこと、Karabiner 連携 OFF では設定ファイルを読み込み・監視しないこと、標準 JIS/US レイアウトで Shift ラベルと押下表示が動くこと
- Vial / Karabiner を ON にした場合の既存機能（トグル・Vial 取得・Karabiner 解決・OFF で即時クローズ／停止）
- カスタム JSON の読み込み、レイヤー、`hidUsage` による長押しレイヤー、任意ラベル、部分レイヤーのフォールバック、不正 JSON 時の維持・リセット
- 設定の `UserDefaults` 永続化と、不正値・存在しないカスタム JSON からのフォールバック
- 新アイコンの黒スクエア・レインボーリング・キーボードグリフ、テンプレートのメニューバー画像、設定／権限案内／オーバーレイのオフスクリーン描画（ライト／ダーク）
- `dist/KeyOverlay.app` が存在する場合の Info.plist・アイコン・codesign 済みバンドルの起動確認（未ビルド時はスキップ）

カバレッジ確認やスクリーンショット再生成は、ビルド済みアプリと以下のテストで行えます。

```bash
./scripts/build-app.sh
swift test                                               # 全テスト + built app smoke test
KEYOVERLAY_SCREENSHOT_DIR="$HOME/Downloads/KeyOverlay-screenshots" \
  swift test --filter testExportScreenshotsWhenRequested  # オフスクリーン版スクリーンショット
```

## 既知の制限

- **署名・公証**: ad-hoc 署名のみで、Developer ID 署名・公証は行っていません。別マシンへ配布すると Gatekeeper の警告が出ます。再ビルドのたびに署名が変わるため、入力監視の許可を付け直す必要がある場合があります。
- **macOS 26 以降専用**: Liquid Glass API のため、macOS 15 以前では動作しません。
- **非 App Sandbox 前提**: グローバル HID 監視とオプションの Raw HID / Karabiner 設定監視のためサンドボックス化していません。entitlements は付与していません。
- **Vial Raw HID が開けない環境**: BLE 接続制約やファームウェアの違いで Usage Page `0xFF60` / Usage `0x61` が開けないことがあります。その場合は F13〜F19 フォールバック（Vial ON かつ Raw HID 未接続時）または手動レイヤー切替を使ってください。Cornix LP のマトリクスは 8x7 固定、Vial プロトコルは 32 バイトレポート前提です。
- **Vial ロック中**: Vial ファームウェアのロック中は VIA コマンドが無効なため、行列・キーマップは取得できません。KeyOverlay は自動アンロックせず、ロック中と解除コンボを表示して約 1 秒ごとに再確認します。解除後に自動再開します。
- **Karabiner が物理デバイスを排他使用中の自動判定**: 物理イベントは Karabiner の仮想キーボード経由になるため、HID デバイス名から元の物理キーボードを区別できません。Vial Raw HID 連携 ON の場合は Cornix BLE キーボードの `HandleReportCount` 差分（または Raw HID マトリクス）で判定します。判定できない環境ではメニューでレイアウトを手動固定してください。
- **Karabiner の未対応範囲**: `from.simultaneous`、`frontmost_application_if/unless` などの未対応条件を含むマニピュレータは一致しません。`type` が `basic` 以外、`to_delayed_action`、遅延タイミング評価、`fn_function_keys` のラベル反映は未対応です。`devices` の全デバイス向け（identifiers 空）は無視されます。
- **古い Headmouse / `vial.rocks` との併用**: 旧排他版 Headmouse が Raw HID を排他使用している間は Vial の Raw HID 接続ができません。排他クライアント名が診断に表示され、Vial オプションを ON にしていればバックオフ再試行します。`vial.rocks`（WebHID）使用中は Vial Raw HID 連携を OFF にしてください。
- **Vial `.vil` の表現差**: `layout` / `layers` / `keymap` の 2D/3D・フラット配列と数値キーコードに対応しますが、一般的な基本キーコード・`MO` / `LT` / `MT` / モディファイアラッパー以外の特殊な QMK キーコードは生の値や文字列のまま表示される場合があります。
- **Apple 内蔵キーボードの Fn / Touch ID**: `fn` キーと Touch ID は表示専用です。Apple の標準 HID ドライバ環境では Fn 単独が Page `0x07` の usage として通知されない場合があり、その場合は押下ハイライトされません。
- **カスタム JSON の制限**: 物理配置・ラベル・バインディング・レイヤーを定義できますが、Karabiner のような条件分岐（アプリ別など）や Vial の完全な QMK キーコード群はサポートしません。レイヤーの自動発動には `hidUsage` + `MO`/`LT`、手動レイヤー、または F13〜F19 フォールバックを使用します。
- **既存ユーザーの設定移行**: Vial / Karabiner の新しいオプションは既定 OFF のため、旧バージョンから更新した場合は必要に応じて ON にしてください。
