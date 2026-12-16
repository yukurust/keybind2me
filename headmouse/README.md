# headmouse

頭の向き（yaw / pitch）で macOS のカーソルを画面上の絶対位置に動かす、メニューバー常駐の小さなアプリです。Web カメラと MediaPipe FaceLandmarker で頭の向きを推定し、キャリブレーションした角度の範囲をメインディスプレイの座標に線形に対応づけます。メニューバーに常駐しつつ、通常の macOS アプリ（Dock アイコン・アプリメニュー・標準的なメインウィンドウ）として動作し、配布用のスタンドアロンな `Headmouse.app` も `scripts/build_app.sh` でビルドできます。

- 動かすのはカーソルだけです。クリック、ドラッグ、スクロール、ドウェルは実装していません（クリックは別のキーボード側で行う前提です）。マウスボタンのイベントは合成しません。
- 近くのボタンやリンクには、Accessibility API で見えた押せる要素の中心へカーソルを寄せるマグネット吸着があります。吸着もカーソルの移動だけで、要素の押下は行いません。詳細は [マグネット吸着](#マグネット吸着) です。
- キーを押している間だけカーソルをゆっくり動かす微調整モード（fine mode）があります。既定ホットキーは `⌃⌥⌘F` で、離すと通常の絶対位置の座標へすぐ戻ります。詳細は [微調整モード（fine mode）](#微調整モードfine-mode) です。
- Cornix LP の右手スペース（`LT(2, Spc)`）を押している間も、Layer 2 と同時に fine mode になります。headmouse が Cornix の Vial Raw HID のスイッチマトリクスを直接監視するので、Cornix 側のキー割り当てを増やさずに済みます。詳細は [Cornix LP の右手スペースで fine mode](#cornix-lp-の右手スペースで-fine-mode) です。
- 部屋の明るさが足りないときは、照度センサー（ALS）で自動的に一時停止（dark pause）し、明るくなると自動で再開します。カメラは使わず、IORegistry の `CurrentLux` を読みます。詳細は [照度センサーによる自動停止（dark pause）](#照度センサーによる自動停止dark-pause) です。
- トラックパッドやマウスなど別の入力ソースからポインティング入力（移動・クリック・ドラッグ・スクロール・ピンチなどのジェスチャ）があると、その瞬間から一定時間だけカーソル制御を一時停止する input guard があります。既定は 2000ms で、最後の入力から `timeout_ms` 経過すると再開し、頭の向きは再アンカーされるのでカーソルはジャンプしません（キーボード入力は対象外）。詳細は [他の入力による一時停止（input guard）](#他の入力による一時停止input-guard) です。
- macOS 標準の「設定」風のメインウィンドウ（サイドバー＋詳細ペイン）に、現在の状態をやさしい日本語でまとめ、大きなトグルスイッチやプライマリボタンで操作できるようにしています。メニューバーのアイコンは SF Symbol のテンプレート画像です。詳細は [メインウィンドウ（GUI）と権限](#メインウィンドウguiと権限) です。
- 他のプロジェクトからは独立していて、EyeTrax には依存しません。
- v1 の対象はメインディスプレイ 1 枚です（[既知の制約](#既知の制約)）。

## 必要なもの

- macOS（Apple Silicon で開発。macOS 27 で動作を確認）
- Python 3.12 と [uv](https://docs.astral.sh/uv/)
- Web カメラ（既定は index 0）
- 照度センサー（Apple Silicon Mac の `AppleSPUVD6286`。ない機種では警告を出して照度ガードだけ無効になります）

配布用の `Headmouse.app` を使う場合、受取側に Python や uv は不要です（ビルドする側にのみ必要です）。

## 実行

```sh
cd headmouse
uv run headmouse
```

起動すると Headmouse のメインウィンドウが開き、メニューバーに状態アイコンが常駐します。ウィンドウを閉じてもアプリは終了せず、メニューバー常駐とカーソル制御はそのまま続きます。メニューの `Open Headmouse`、アプリメニューの `設定…`、Dock アイコンのクリックでいつでも開き直せます。すでに起動中のときに `headmouse` をもう一度実行すると、新しいインスタンスは作らず既存インスタンスのウィンドウを前面に出します（別インスタンスを並行したい場合は `--socket` を分けるか `--no-menubar` / `--dry-run` を使います）。

開発時の `uv run headmouse` は、初回にモデル `face_landmarker.task`（約 3.7 MB）を Google の配布 URL から `~/.cache/headmouse/` にダウンロードします。2 回目以降はそのファイルを使います。配布用の `Headmouse.app` にはモデルを同梱しているため、オフラインでも初回起動から動作します。

起動時に 5 点キャリブレーションは行いません。

- `~/.config/headmouse/config.json` に保存済みの `calibration` があれば自動で読み込み、メニューバーのアイコンが動作中の表示になり、すぐにカーソル制御が始まります（メニュー表示は `Calibration: saved`）。
- 保存済みのキャリブレーションがないときは、既定の角度範囲（yaw ±0.35 rad＝約 ±20°、pitch ±0.21 rad＝約 ±12°）を使い、最初に約 0.5 秒安定して検出した顔の向きをニュートラル（画面中央）として採用します（メニュー表示は `Calibration: default`）。音声プロンプトや 5 点フローは出しません。
- 画面中央を見た状態で `⌃⌥⌘C` を押すと、中央 1 点だけで中立と既定の角度範囲の両方を決めて保存する簡易キャリブレーション（Simple calibration）を約 1.2 秒で実行できます。5 点キャリブレーションで測った角度幅を保ったまま中立だけを直したいときは `⌃⌥⌘R`（Recenter）を使います。

終了はメニューの Quit、ウィンドウの `終了`、アプリメニューの `Headmouse を終了`（`⌘Q`）、またはターミナルでの Ctrl-C です。終了時にカーソルは動かしません。

### 主なオプション

```sh
uv run headmouse                              # 保存済み設定（なければ既定範囲＋最初の安定姿勢）で起動
uv run headmouse --simple-calibrate           # 起動時に中央 1 点だけの簡易キャリブレーションを実行
uv run headmouse --auto-recenter              # 起動後に顔が安定したら 1.5 秒の center 案内を出してニュートラルを採取
uv run headmouse --calibrate                  # 起動時に 5 点キャリブレーション（中央・左・右・上・下）を実行
uv run headmouse trigger simple-calibrate     # すでに起動中の headmouse で簡易キャリブレーションを実行
uv run headmouse --dry-run                    # カーソルを動かさず yaw/pitch と対応先をログに出す
uv run headmouse --no-magnet                  # マグネット吸着をオフにして起動する
uv run headmouse --no-cornix                  # Cornix LP の Raw HID 監視（右手スペース fine mode）をオフにして起動する
uv run headmouse --no-ambient-light           # 照度センサーによる dark pause をオフにして起動する
uv run headmouse --no-input-guard             # トラックパッド・マウス入力による一時停止（input guard）をオフにして起動する
uv run headmouse trigger fine-on              # 起動中の headmouse で微調整モードをオンにする（fine-off / toggle-fine も可）
uv run headmouse cornix-watch                 # カメラ・カーソル制御なしで Cornix のキーマトリクスだけを監視する
uv run headmouse cornix-learn                 # 次に押した Cornix のキーを cornix.fine_keys に保存する
uv run headmouse light-watch                  # カメラ・カーソル制御なしで照度センサーの値だけを周期表示する
uv run headmouse --gain 1.5 --curve 1.3       # 設定ファイルの値を一時的に上書きする
uv run headmouse --no-menubar                 # メニューバーなしでターミナルだけで動かす（Ctrl-C で終了）
uv run headmouse --help
```

| オプション | 対応する設定 | 内容 |
| --- | --- | --- |
| `--config PATH` | | 設定ファイルの場所（既定 `~/.config/headmouse/config.json`） |
| `--socket PATH` | | `headmouse trigger` 用の制御ソケット（既定 `~/.cache/headmouse/control.sock`） |
| `--camera N` | `camera_index` | カメラの番号 |
| `--gain G` / `--gain-x` / `--gain-y` | `gain_x` / `gain_y` | ゲイン（既定 0.75）。`--gain 1.0` で従来の感度に戻す。`--gain` は両軸、個別指定が優先 |
| `--curve C` | `curve` | 応答カーブ |
| `--min-cutoff F` / `--beta B` | `one_euro` | One Euro フィルタ（既定 0.4 / 3.0） |
| `--simple-calibrate` | | 起動時に中央 1 点の簡易キャリブレーションを行う |
| `--calibrate` | | 起動時に 5 点キャリブレーションを行う |
| `--auto-recenter` | | 起動後に顔が安定したら 1.5 秒の `center` キューを出し、ニュートラルを自動採取する（既定オフ） |
| `--use-saved-calibration` | | 後方互換のエイリアス（既定動作と同じ） |
| `--dry-run` | | カーソルを動かさずログだけ出す |
| `--no-cornix` | `cornix.enabled` | Cornix LP の Raw HID 監視（右手スペース fine mode）をオフにして起動する |
| `--no-ambient-light` | `ambient_light.enabled` | 照度センサーによる dark pause をオフにして起動する（メニューは `Light: off`） |
| `--no-input-guard` | `input_guard.enabled` | トラックパッド・マウス入力による一時停止をオフにして起動する（メニューは `Guard: off`） |
| `--no-menubar` | | メニューバーを出さずに動かす |
| `--log-interval S` | | `--dry-run` / `-v` のログ間隔（既定 0.2 秒） |
| `-v` | | 動作中も yaw/pitch のログを出す |

コマンドラインの値は設定ファイルより優先され、メニューの Reload config をしても保たれます。`--no-menubar` と `--dry-run` ではメインウィンドウもメニューバーも作成しません（ヘッドレス環境・テスト向け）。

## メインウィンドウ（GUI）と権限

起動すると、通常の macOS アプリ（activation policy Regular）として Dock アイコン・アプリメニュー・メインウィンドウが表示されます。ウィンドウを閉じてもアプリは終了せず、メニューバー常駐とカーソル制御はそのまま続きます。メインウィンドウは macOS 標準の「設定」風の **サイドバー＋詳細ペイン** 構成で、初めて開く方にも分かりやすい日本語の表示と、大きなカプセル型トグルスイッチを使います。AppKit の標準コントロール（`NSSearchField` / `NSButton` / `NSStackView` / `NSBox` / `NSScrollView` など）、システムフォント、SF Symbols、システムカラー、`NSVisualEffectView` のマテリアルを使い、ライト / ダーク外観に対応します。

メインウィンドウは固定サイズ（幅 900 × 高さ 660 程度、画面の表示領域に収まるよう制限）で中央に開きます。`FullSizeContentView` の標準タイトルバーを使い、左サイドバーの半透明マテリアルの上に赤・黄・緑のトラフィックライトが重なります。右の詳細ペインだけが `NSScrollView` でスクロールします。固定サイズのため、AeroSpace などのタイル型ウィンドウマネージャでも画面いっぱいに引き伸ばされず、コンパクトなまま表示されます。

### 画面構成

- **サイドバー**（幅 232）:
  - 見出し「設定」、検索フィールド（`NSSearchField`。新しい日本語ラベルや説明にもヒットし、入力に合わせてカテゴリを絞り込んで該当ページへ移動します。右側の `⌘K` はショートカット表示）、アイコン付きのカテゴリ行。
- カテゴリ: `ホーム` / `動き` / `位置合わせ` / `ショートカット` / `準備` / `このアプリについて`。選択中の行はアクセントカラーの角丸ハイライトになります。
  - 下部に `メニューバーに戻る` リンク（ウィンドウを閉じてメニューバー常駐に戻る）。
- **詳細ペイン**（ページ上部に大きなページタイトルとグレーの説明、角丸カード内にタイトル＋説明＋右側の値 / トグル / ボタンの行、行間はインセット区切り線）:
  - `ホーム`: 大きなアプリアイコン＋「Headmouse」＋やさしい一文説明。現在の状態を自然な日本語の大きなステータス（`動いています` / `一時停止中です` / `画面が暗いため休んでいます` / `顔が見つかりません` / `位置合わせ中です` など）と色付き SF Symbol で表示します。主要な `一時停止` / `再開` は SF Symbol 付きの青いプライマリボタンです。
  - `ホーム` の「使い始める準備」カード: カメラやアクセシビリティの許可が足りないときは、チェックリストと `設定を開く` ボタンで案内し、許可がそろうと自動で「準備ができました」に変わります。
  - `ホーム` の「よく使う設定」: 大きなトグルスイッチで `ボタンに吸着` と `マウス・トラックパッド操作で一時停止` を切り替えられます。
  - `動き`: `ボタンに吸着`（近くのボタンやリンクにカーソルを合わせやすくします）、`マウス・トラックパッド操作で一時停止`（別の操作をしたとき、2 秒間カーソルを止めます）、`微調整モード`（キーを押している間、ゆっくり動かします）の実行時トグル。既存のメニューや `headmouse trigger` と連動します（実行中のみの切り替えで、設定ファイルには保存しません）。`マウス・トラックパッド操作で一時停止` の説明には除外中の機器名が補足されます。下の `入力ガードの除外機器` セクションには除外中の機器（名前・VendorID / ProductID・`削除` ボタン）が一覧表示され、`機器を追加…` から接続中の HID 機器を選ぶか、名前・VendorID・ProductID を手動入力して追加できます（変更は `config.json` にアトミック保存され、`Reload config` なしで即時反映）。
  - `位置合わせ`: 現在の状態を「位置合わせは完了しています」「まだ位置合わせをしていません」など自然な日本語で表示し、`かんたん位置合わせ`（画面中央を約 1.2 秒見るだけ）、`中央に戻す`（座り直したときなど・約 1 秒）、`5 点位置合わせ`（中央と四隅・約 22 秒）を、アイコン・説明・所要時間付きの行と `開始` ボタンで実行できます。
  - `ショートカット`: コマンドごとに好きなキーを割り当てられるページです。主要 7 コマンド（`一時停止 / 再開`・`簡易位置合わせ`・`リセンター`・`5点位置合わせ`・`マグネット吸着の切替`・`入力ガードの切替`・`微調整モード（押している間）`）を、アイコン・日本語の説明・キーキャップ風バッジ・`変更` ボタン付きの行で表示します。`変更` を押すと録音シートが開き、「キーを押してください」と表示したまま押されたキーをリアルタイムに表示します。修飾キー単独では確定せず、キーが揃ったら保存して一覧へ即反映します（Esc でキャンセル、Delete / Backspace で未割り当て、`初期値に戻す` でこのコマンドの既定キーに復元）。ほかのコマンドと重複するキーを押した場合は警告と `置き換える` ボタンを表示し、置き換えると相手側は自動で未割り当てになります。オン / オフを個別に切り替えるコマンドは `詳しいコマンド（上級者向け）` の折りたたみにまとめてあり、すべてこのページから設定できます。ページ下部の `すべて初期値に戻す` で全コマンドを既定の状態へ戻せます。詳細は [キーボードショートカットの設定](#キーボードショートカットの設定) を参照してください。
  - `準備`: 番号・チェックアイコン付きのチェックリストで、カメラ / アクセシビリティ / 入力監視（任意）の許可状態を `許可済み` / `未設定` / `未許可` バッジと `システム設定を開く` ボタンで案内します。入力監視は Cornix キーボードのキーで微調整モードを使う場合に必要（任意）と明示しています。
  - `このアプリについて`: 大きなアプリアイコン、アプリ名、バージョン、やさしい説明、モデル・ライセンス情報、GitHub プロジェクトを開くボタン、プライバシーについての説明。上級者向けの操作は `詳しい設定（上級者向け）`（設定を再読み込み / 設定ファイルを開く / Headmouse を終了）にまとめ、生の状態詳細は折りたたみ式の `詳しい情報`（位置合わせ / 明るさ / Cornix キーボード / 微調整モード / 他の操作で一時停止 / ボタンに吸着 / カメラ・顔）に移動しています。
- **トグルスイッチ**: 幅 52 × 高さ 30 のカプセル型トラックに白い丸ノブ（26px）を載せた共通コントロールで、ON は Headmouse ブルー、OFF はグレー、切り替えは約 0.18 秒のスライドアニメーションで動きます。ホバー / 押下のフィードバック、非アクティブウィンドウでも ON / OFF が分かる配色、VoiceOver のラベル・値（チェックボックスロール）・プレスアクションに対応しています。
- 状態・権限の値は既存のメニュー状態行と同じ実データから 0.25 秒ごとに更新し、ホットキーの変更や許可状態にも連動します。マグネット吸着・入力ガード・fine mode のスイッチを切り替えると、コントローラの既存の実行時トグルが呼ばれます。入力ガードはメニューの `Input guard` と `headmouse trigger guard-on` / `guard-off` / `toggle-guard` からも切り替えられます。

### 権限と初回起動

`Headmouse.app` をダブルクリックして起動した場合、許可の主体は `Headmouse` アプリです。`uv run headmouse` やターミナルから起動した場合は、実行元のターミナルアプリに許可が必要です。

- カメラ: 頭の向きの推定に必要です。初回起動時に確認が表示され、許可後は自動でカメラを開き直します（ビルドしたアプリでは Info.plist の `NSCameraUsageDescription` に日本語の説明を入れています）。
- アクセシビリティ: カーソル移動、グローバルホットキー、マグネット吸着、input guard に必要です。
- 入力監視: Cornix LP の Raw HID 監視と、環境によってはグローバルイベントの監視に必要です。

ad-hoc 署名でビルドし直すと署名が変わるため、macOS の TCC（プライバシー許可）がリセットされ、再度許可を求められることがあります。Developer ID 署名と公証を行った配布版では許可が安定します。

### メニューバー・Cornix ロックパネル

- メニューバーのアイコンは文字ではなく、SF Symbol のテンプレート画像です。状態に応じてアイコンが変わり（`cursorarrow.rays` / `pause.circle` / `viewfinder` / `person.crop.circle.badge.questionmark` / `exclamationmark.triangle`）、状態の詳細はメニューの状態行とメインウィンドウに表示されます。
- アプリメニューには `Headmouse について`（標準の About パネル）、`設定…`（`⌘,`）、Hide、Quit があり、Dock メニューからもウィンドウを開けます。
- Cornix のロック解除パネルは `NSVisualEffectView` の HUD マテリアル、角丸、SF Symbol、システムフォントで表示し、0.3 秒のフェードイン / アウト、フォーカスを奪わない、クリック透過という従来の挙動を維持しています。
- ヘッドレス / テスト時は GUI を生成せずに同じ状態モデル（`ui_model.py`）を検証できます。メインウィンドウの生成や更新に失敗してもログに残してメニューバー常駐で動作を継続します。

## 3 種類のキャリブレーションとリセンター

状況に応じて、中央 1 点だけの 2 種類（Simple calibration / Recenter）と 5 点の Full calibration を使い分けられます。

| 機能 | 既定ホットキー / メニュー / CLI | 見るところ・時間 | 更新される値 | 使いどころ |
| --- | --- | --- | --- | --- |
| Simple calibration | `⌃⌥⌘C` / `Simple calibration (center only)` / `trigger simple-calibrate` | 画面中央のみ（約 1.2 秒） | 中立（`yaw_center` / `pitch_center`）と角度範囲の両方（中心の周りに `±yaw_half_range` / `±pitch_half_range` を設定して保存） | 初回の基準づくりや、中央 1 点だけで中立と角度範囲をまとめて決め直したいとき |
| Recenter | `⌃⌥⌘R` / `Recenter — look at center` / `trigger recenter` | 画面中央のみ（約 1.0 秒） | 中立（`yaw_center` / `pitch_center`）のみ更新して保存。左右・上下の角度幅は保持 | 5 点キャリブレーションで測った非対称な可動域などを保ったまま、座り直しやカメラのずれだけを直したいとき |
| Full calibration | `Full calibration` / `--calibrate` / `trigger calibrate` | 中央・左・右・上・下の 5 点（計 約 22 秒） | 中立と 4 端すべての実測角度を保存（非対称な可動域に対応） | 左右・上下で首の回りやすさが違うときや、画面サイズに合わせて 4 端の角度自体を測り直したいとき |

### 簡易キャリブレーション（Simple calibration: center only）

画面中央を見るだけで中立と角度範囲の両方を決める方法です。

1. 普段の姿勢で画面中央を見る
2. `⌃⌥⌘C` を押す（またはメニューバーの `Simple calibration (center only)`、`uv run headmouse trigger simple-calibrate` を実行する）
3. `Tink` の音と `center` の音声が鳴り、メニューバーのアイコンが計測中の表示（`viewfinder`）になって、状態行が `Simple calibrating: Look at the CENTER of the screen` になり計測が始まる
4. 約 1.2 秒そのまま中央を見続けると `Glass` の音が鳴って完了し、アイコンが動作中の表示に戻る

完了すると `yaw_center` / `pitch_center` が計測した中央値に更新され、その周りに `yaw_half_range`（既定 ±0.35 rad＝約 ±20°）と `pitch_half_range`（既定 ±0.21 rad＝約 ±12°）の対称な角度範囲が設定されて `~/.config/headmouse/config.json` に保存されます。メニューには `Calibration: last simple HH:MM:SS` と表示されます。

### 手動リセンター（Recenter: ドリフト時の手順）

5 点キャリブレーションで測った角度幅（または現在の角度幅）を壊さずに、椅子への座り直しやカメラ角度の変化による中央のずれだけを直したいときに使います。

1. 普段の姿勢で画面中央を見る
2. `⌃⌥⌘R` を押す（またはメニューバーの `Recenter — look at center` を選ぶ）
3. `Tink` の音から約 1 秒その向きを保つと `Glass` の音が鳴り、`yaw_center` / `pitch_center` だけが更新・保存される

メニューには `Calibration: last recenter HH:MM:SS` と表示されます。

### 起動時の自動リセンター（`--auto-recenter`）

`--auto-recenter` を付けて起動すると、顔が約 0.5 秒安定して検出された時点で `center` の音声とステータス表示を出し、1.5 秒間サンプリングしてニュートラルを採取・保存します。既定ではオフで、普段は `⌃⌥⌘C` または `⌃⌥⌘R` を手動で呼び出す想定です。

なお、顔ロストからの復帰時や大きく頭を動かしたときには自動リセンターを行いません。動作中に基準が勝手に動くと絶対位置の対応がずれるため、ニュートラルの自動採取は起動時の初期検出または `--auto-recenter` に限っています。

### 5 点キャリブレーション（Full calibration）

既定の角度範囲と `--gain` の調整だけでは画面の端まで届きにくいときや、左右・上下で首の可動域が非対称なため 4 端の角度そのものを測り直したいときに使います。`uv run headmouse --calibrate` で起動するか、メニューバーの `Full calibration` から実行できます。

1. 画面中央を見る（音声は `center`）
2. 左端を見る（`left`）
3. 右端を見る（`right`）
4. 上端を見る（`up`）
5. 下端を見る（`down`）

各ステップの音声のあと、3 秒のあいだに頭をその向きに動かします。`Tink` の音がしたら、1.5 秒その向きを保ちます。保っているあいだの yaw / pitch の中央値が採用されます。5 つが終わると `Glass` の音が鳴り、値が設定ファイルに保存されてカーソル制御が始まります。

- 左端・右端・上端・下端は「頭を向けて、その端を見る」動作です。目だけで見ず、頭ごと向けてください。
- 顔が検出できず保持中のサンプルが少なかったステップは、自動で繰り返します。
- 頭の動きが小さすぎるなど範囲として使えない結果になったときは、`again` と言って最初からやり直します。
- 音声が不要なら設定の `voice_prompts` を `false` にします（効果音は残ります）。
- キャリブレーション中およびリセンター中はポーズ操作を無視します。

## 角度の定義

単位はすべてラジアンです（0.35 rad は約 20°）。ユーザーが画面に向かって座った視点で定義します。

| 角度 | 正の向き |
| --- | --- |
| yaw | 右を向くと正（左を向くと負） |
| pitch | 上を向くと正（下を向くと負） |
| roll | 頭を右の肩に傾けると正（マッピングには使いません） |

FaceLandmarker が返す 4x4 の `facial_transformation_matrix` から、鼻の向き（顔モデルの +z 軸）と頭の上方向（+y 軸）を取り出して計算します。yaw / pitch は鼻の向きだけから出すので、roll の影響を受けません。

符号は静止画の顔写真で、行列から得た yaw と、ランドマーク（鼻先と両目尻の位置関係）から読み取った向きが一致することと、画像内で顔を動かしたときの並進の符号（x は画像右、y は上、z は手前向き）で確認しました。実カメラでの確認はオーナー側の手順です。`--dry-run` で右を向いたとき yaw が正になることを確かめてください。

## マッピング

キャリブレーションで得た 6 つの値から、各軸を次のように -1..1 に正規化します（`d` は中立からの差）。

```
u = d * gain / (max - center)   (d >= 0 のとき)
u = d * gain / (center - min)   (d <  0 のとき)
```

- 左右と上下で可動域が違ってもよいように、min / max は別々に保存し、中立の両側でスケールを変えます。
- `gain` が 1 より大きいと、少ない頭の動きで端まで届きます（速い）。1 より小さいと遅くなります。実効範囲は「キャリブレーションの範囲 / gain」です。既定は 0.75 で、ジッターを抑えるため控えめにしています。既定の角度範囲の端（±0.35 / ±0.21 rad）まで向いても画面の端には届かず、中心から端までの 75% の位置まで動きます。端まで届かせたいときは `--gain 1.0`（または設定の `gain_x` / `gain_y` を 1.0）にします。
- `curve` は `sign(u) * |u|**curve` で変換します。1 より大きいと中央付近が繊細になり、端に近いほど大きく動きます。0 から 1 の間では逆に中央が敏感になります。中央と端の位置は変わりません。
- 変換後の値を画面の位置（左上が (0,0)）に対応づけ、画面の端でクランプします。pitch は上向きが正なので、画面の y には反転して使います。
- 座標は Quartz のグローバル座標（ポイント）です。最後に動かせる点は `幅 - 1`、`高さ - 1` です。

## マグネット吸着

頭の向きだけでは、ボタンやリンクのような小さい操作対象の上にカーソルを止めにくいことがあります。マグネット吸着は、頭の向きから計算した生の目標位置の近くにある押せる UI 要素を macOS の Accessibility API で探し、カーソルをその要素の中心へ寄せます。クリック、ドウェル、`AXPress` の実行はしません。

探索は `AXUIElementCreateSystemWide()` と `AXUIElementCopyElementAtPosition` です。生の目標位置の周囲を、半径 `magnet.radius_px`（既定 10px）の中で格子状にヒットテストします。対象は `AXPress`、`AXPick`、`AXConfirm`、`AXShowMenu` のいずれかを持つボタン、リンク、チェックボックス、ラジオボタン、ポップアップボタン、メニュー項目、タブなどです。ウィンドウ、グループ、静的テキスト、画像、および幅が 8px 未満か 600px を超えるもの、高さが 8px 未満か 300px を超えるものは候補にしません。画面との重なりが幅・高さとも 4px に満たない要素も除きます。ラベルやアイコンに当たったときは、親の押せる要素まで遡ります。

規則は次のとおりです。

- 生の目標位置が候補の矩形から `magnet.radius_px`（既定 10px）以内にあるとき、吸着先（要素の中心。矩形と画面の外に出るときは内側に収めた点）を求めます。カーソルは生の目標位置と吸着先の線形補間 `final = raw + (target - raw) * magnet.strength` の位置へ動きます。`magnet.strength` の既定は 0.5 で、半分だけ寄ります。1.0 で従来どおり完全に中心へスナップし、0.0 で吸着しません（0.0〜1.0 以外の値は設定エラーになります）。
- 一度吸着すると、生の目標位置が矩形から `magnet.radius_px * magnet.release_factor`（既定 1.15 倍、11.5px）より離れるか、次の問い合わせで要素が見つからなくなるまで、その要素に留まります。留まっている間も出力は `magnet.strength` で補間されます。
- `magnet.require_slow` が true（既定）のとき、速さが分かるサンプルで、生の目標位置の速さが `magnet.max_speed_px_per_s`（既定 40px/秒）以下のときだけ、新しい吸着を始めます。速く通り過ぎるときは吸い付きません。すでに吸着している要素は、離れる距離を超えるまで維持します。速さがまだ無い最初の 1 サンプルでは、新しい吸着を始めません。
- 問い合わせは `magnet.poll_ms`（既定 100ms）ごとに別スレッドで行い、その間は直前の候補を使います。30fps の追跡ループは待ちません。問い合わせが失敗したときも直前の候補を使い、例外でプロセスは落ちません。
- ポーズ中、キャリブレーション中、顔が検出できないあいだは吸着しません。対象が消えたら吸着をやめます。
- fine mode 中は新しい吸着を始めません。fine mode に入るときはそれまでの吸着も解除し、解除後は通常どおり吸着できるようになります。
- アクセシビリティ許可がないとき（`AXIsProcessTrusted` が false）は吸着だけを止め、ログとメニューに警告を出します。カーソル移動とホットキーは、マグネット吸着を止めても、これまでと同じ条件で動きます。

メニューバーの `Magnet snap`（既定 `⌃⌥⌘M`、`hotkeys.bindings.toggle-magnet`）で、実行中にオンとオフを切り替えられます。状態行は `Magnet: on (N nearby)`、吸着中は `Magnet: on, snapped (N nearby)`、オフは `Magnet: off`、許可がないときは `⚠️ Magnet: on (no Accessibility permission)` です。`Reload config` で `magnet` と `hotkeys.bindings.toggle-magnet`（旧 `hotkeys.magnet_toggle`）を読み直します。起動時からオフにするには `uv run headmouse --no-magnet` を使います。起動中は `uv run headmouse trigger magnet-on`、`magnet-off`、`toggle-magnet` でも切り替えられます。fine mode 中かどうかは別の状態行 `Fine: on` / `Fine: off` に表示されます。

```json
"magnet": {
  "enabled": true,
  "strength": 0.5,
  "radius_px": 10,
  "release_factor": 1.15,
  "poll_ms": 100,
  "require_slow": true,
  "max_speed_px_per_s": 40
}
```

ボタンやリンクが Accessibility の要素として出ているアプリで働きます。システム設定、Finder、Safari の多くのコントロール、Chrome のようにページ内のボタンやリンクを AX で出すブラウザがこれに当たります。操作対象を AX 要素にしないものは候補になりません。Electron 製アプリの一部、Unity、ゲーム、キャンバスに描いた UI はここに入ります。そのときは吸着せず、頭の向きの位置のまま動きます。

試し方は [オーナーに試してほしい項目](#オーナーに試してほしい項目) の 8 です。

## 微調整モード（fine mode）

Cornix LP のキーを押している間だけ、カーソルをゆっくり細かく動かすモードです。押しっぱなしにしている間は頭の向きに対するカーソルの移動量が `fine_mode.gain` 倍に縮み、離すと即座に通常の絶対位置マッピングの座標へ戻ります。アニメーションやイージングはありません。既存の `hotkeys.bindings.fine-mode`（旧 `hotkeys.fine_mode`、既定 `⌃⌥⌘F`）に加えて、Cornix LP の右手スペース（`LT(2, Spc)`）を押している間も fine mode になります（[Cornix LP の右手スペースで fine mode](#cornix-lp-の右手スペースで-fine-mode)）。どちらか一方でも押されている間は fine mode で、両方押された場合は両方離れるまで維持します。

1. キーを押した瞬間のカーソル位置 `anchor_cursor` と、その時点のクランプ前の連続的な実画面座標 `anchor_target`（平滑化後の正規化座標から計算した `unbounded_target`）を記録します。
2. 押している間は `cursor = anchor_cursor + (unbounded_target - anchor_target) * fine_mode.gain` を計算し、最後だけ画面の内側にクランプして出力します。`unbounded_target` は `Mapper.normalized()` が返すクランプされていない画面比率から `origin.x + nx * (width - 1)` のように求めた連続座標です。通常モードの `raw_target` は画面端でクランプされますが、fine mode はクランプ前の座標を使うため、キャリブレーション範囲を超えて頭を振っても画面の端まで届き、途中で止まる「見えない壁」はありません。`fine_mode.gain` の既定は 0.4 で、0 に近いほど遅く細かくなります（0 以下は設定エラー）。
3. キーを離すと、その時点の通常の絶対位置マッピング座標（クランプ済みの平滑化後 `raw_target`）へ、1 フレームでそのまま移動します。押していた間に動かした分は引きずりません。

ホットキーは `hotkeys.bindings.fine-mode`（旧 `hotkeys.fine_mode`、既定 `⌃⌥⌘F`）で、GUI の `ショートカット` ページまたは `Reload config` で反映できます。`"F20"` のような単一ファンクションキー（`F13`〜`F20` など）も指定できます。キーリピートは無視し、押下状態はホットキー側とコントローラ側の両方で管理します。ポーズ中、キャリブレーション中（Simple calibration / Recenter / Full calibration）、顔が検出できないあいだは fine mode を解除して状態を残しません。再開や顔の復帰後に続けたいときは、もう一度キーを押してください。

fine mode 中はマグネットの新しい吸着をしません。入るときは既存の吸着も解除されるので、カーソルが余計に引っ張られません。解除後は通常どおりマグネット吸着が働きます。

```json
"fine_mode": {
  "enabled": true,
  "gain": 0.4
},
"hotkeys": {
  "bindings": {
    "fine-mode": "⌃⌥⌘F"
  }
}
```

メニューバーの状態行に `Fine: on` / `Fine: off` が出ます。起動中は `uv run headmouse trigger fine-on`、`fine-off`、`toggle-fine` でも切り替えられます（`fine-on` はキーを押し続けている状態に相当し、`fine-off` で解除します）。

Cornix LP からの設定例:

- Vial / QMK: 既定の `⌃⌥⌘F` を送るなら `LCAG(KC_F)` を割り当てます。ZMK なら `&kp LC(LA(LG(F)))` です。
- 単一キー: `config.json` の `"hotkeys": {"bindings": {"fine-mode": "F20"}}` にして `Reload config` するか、GUI の `ショートカット` ページで `微調整モード（押している間）` に `F20` を割り当て、Cornix 側の好きなキーに `KC_F20`（ZMK なら `&kp F20`）を割り当てます。押している間だけ fine mode になり、離すと通常の絶対位置へ戻ります。
- mbp5 環境では `F18` / `F19` は SunshineIMERemap と競合するため、fine mode やほかのホットキーに `F18` / `F19` は使わず、`F13`〜`F17` や `F20` を使ってください。

## Cornix LP の右手スペースで fine mode

Cornix LP は右手のスペースに `Spc` とレイヤー切り替えの `LT(2, Spc)` を割り当てています。ここに長押し用の別コマンドを足すとレイヤー切り替えと両立しにくいため、headmouse 側で Cornix の物理キー入力を監視し、右手スペースを押している間を fine mode として扱います。Cornix 側のキー割り当ては変更不要です。右手スペースを押すと、Cornix の Layer 2 と headmouse の fine mode が同時に有効になります。

### 仕組み

- Cornix LP は Vial ファームウェアで、BLE 接続の Raw HID インターフェース（Vendor `0xE118`、Product `0x0001`、UsagePage `0xFF60`、Usage `0x61`）を公開しています。
- Vial はロック状態（`vial_unlocked=0`）のあいだ VIA の `02 03`（`SWITCH_MATRIX_STATE`）を無効にし、要求をそのままエコー返すため行列は全ゼロに見えます。headmouse はデバイスを開いたとき（初回・再接続とも）と稼働中も約1秒ごとに Vial の `fe 05`（unlock status）を確認し、ロック中なら `fe 06`（unlock start）を送って約100ms間隔で `fe 07`（unlock poll）を送り、`unlocked=1` になるまで待ちます。ロック中は `02 03` の行列を読まず、キーは未押下扱い（fine mode も開始しません）です。解除を確認すると通常の `02 03` 行列ポーリングへ移ります。再接続してまたロックなら同じフローをやり直します。
- `fe 05` の応答バイト `[2..]` はアンロックコンボの `(row, col)` ペア（`0xff, 0xff` 終端）です。Cornix の既定コンボ `row 1 col 1` / `row 1 col 2` は Vial layout 上の A / S なので、画面や CLI の案内には `A + S` と表示します。
- headmouse は IOKit HID の `IOHIDManagerOpen` / `IOHIDDeviceSetReport` を `kIOHIDOptionsTypeNone`（非排他）で使い、このデバイスを開きます。hidapi の `open_path`（macOS では `kIOHIDOptionsTypeSeizeDevice` で排他オープン）は使いません。そのため KeyOverlay や CornixShow など、ほかのアプリが同じ Raw HID を開いていても同時に利用できます。IOKit の run loop と入力レポートコールバックは専用のバックグラウンドスレッドで動き、メインスレッドや追跡ループをブロックしません。
- バックグラウンドのデーモンスレッドから `cornix.poll_ms`（既定 25ms）ごとに 32 バイトの出力レポート `[0x02, 0x03, 0, ...]`（VIA: `GET_KEYBOARD_VALUE` / `SWITCH_MATRIX_STATE`）を送り、入力レポート `[0x02, 0x03, <matrix state bytes>...]` を読みます。ポーリングは前回のポーリング開始時刻から `poll_ms` 後に次を実行する固定周期で、読み取りに時間がかかった分だけ待ち時間を詰めます（処理が `poll_ms` を超えたら間隔を空けずに次を実行）。30fps の追跡ループは待ちません。
- 応答の先頭が `0x02, 0x03` のときだけ受理します。`matrix state` は行ごとのビットマスク（各バイトの bit が列）で、行・列のインデックスは Vial の layout 順です。Cornix は 8 行 × 6 列で、右手スペースは既定で `row 7 col 5` です。
- リクエスト送信前に 1ms のタイムアウトで読める入力レポートをすべて読み捨て（ドレイン）、送信後は最初のマトリクス応答を待ってから、追加で読める応答もすべて読んで**最新のマトリクス状態**を採用します。CornixShow や KeyOverlay など別クライアントの応答が混ざっても古い状態を採用しにくくなります。応答待ちのタイムアウトは 120ms で、ドレインにも 0 ではなく 1ms の正のタイムアウトを使います（無限ブロックしません）。
- 非排他で共有しているあいだ、別クライアントの Vial アンロック状態や VIA の `0x11`（レイヤー数）/ `0x12`（キーマップ取得）/ `0x01`（プロトコルバージョン）/ `0xfe` 系コマンドの応答が混ざることがあります。headmouse は行列応答の `0x02, 0x03` ヘッダを厳密に判定し、Vial の `fe 05` / `fe 07` 応答を待つあいだは他コマンドの応答を読み飛ばしてからドレインします。
- Cornix 監視スレッドが、押下を最初に観測したポーリング時刻（`time.monotonic()`）を記録し、そこからの経過時間で `cornix.hold_ms`（既定 40ms）を判定します。追跡ループ（30fps）は監視側が返す `fine_due`（fine mode を開始すべき状態）を次のフレームでそのまま読むだけで、コントローラ側で押下開始時刻を数え直しません。そのため、押下から fine mode 開始までの遅延はおおむね 40〜100ms、典型 70ms 前後になります（`poll_ms` 25ms の観測待ち + `hold_ms` 40ms + 30fps の次フレーム待ち）。
- `cornix.fine_keys` に指定したセルのどれかが `cornix.hold_ms`（既定 40ms）以上連続して押されたら fine mode を開始します。短いスペースタップ（40ms 未満）では開始しません。
- 応答が1〜2回タイムアウトしても、トランスポートを閉じず保持タイマーも維持したまま次のポーリングですぐ再試行します（1秒間止まることはありません）。連続 3 回（実機では約 200〜300ms 程度）応答がない場合だけ未押下扱いにし、警告をログとメニューに出してトランスポートを閉じます。再接続は 0.1 秒から最大 1 秒の指数バックオフで行います。
- セルが離されたら fine mode を終了し、既存の fine mode と同じく即座に通常の絶対位置マッピング座標へ戻ります。アニメーションはありません。解放時は監視側の保持タイマーもクリアされます。
- 既存の `hotkeys.fine_mode`（既定 `⌃⌥⌘F`）による押下中 fine mode もそのまま残ります。ホットキーと Cornix のどちらか一方でも押されている間は fine mode で、両方押された場合は両方離れるまで維持します。
- ポーズ中、キャリブレーション中、顔が検出できない間、dark pause 中は既存どおり fine mode を解除して状態を残しません。監視側の保持タイマーもリセットされ、再開時に Cornix キーを押し続けていても、新しい押下として `hold_ms` を待ってから現在のカーソル位置を基準に fine mode を始めるので、勝手に絶対位置がずれることはありません。
- メニューバーの状態行 `Fine: on` / `Fine: off` に反映されます。Cornix の接続状態は `Cornix: on` / `Cornix: locked`（Vial ロック中）/ `Cornix: off` / `⚠️ Cornix: on (not connected)` などの行に表示されます。
- メニューバー常駐アプリ（`--no-menubar` 以外）では、Cornix がロック中または解除待ちのあいだ、画面中央付近にフォーカスを奪わない半透明の HUD パネル（`NSVisualEffectView`、システムフォント、SF Symbol）を約0.3秒でフェードイン表示します。メインは「Cornix のロックを解除してください」、サブはコンボに応じて「A と S を同時に押し続けてください」です。クリックは透過してマウス操作を邪魔せず、アプリのアクティベーションも奪いません。解除を確認するとフェードアウトして消え、Cornix が切断されたとき・監視を無効にしたとき・アプリ終了時も消えます。ロック中も通常のカーソル移動や他の機能はそのまま動きます。

### 確認方法（`cornix-watch`）

右手スペースのセルが実際に `row 7 col 5` か確認したいときや、別のキーを fine mode にしたいときは、カメラ・カーソル制御なしで Raw HID だけを監視するコマンドを使います。

```sh
cd headmouse
uv run headmouse cornix-watch
```

1. 起動すると `Watching Cornix LP raw HID ...` と `fine_keys: row 7 col 5` が表示されます。
2. Cornix LP が Vial でロックされている場合は `Cornix is locked (hold A + S to unlock)` と表示され、`cornix-watch` も自動で `fe 06` / `fe 07` のアンロック待ちに入ります。Cornix の A と S を同時に押し続けて解除すると `Cornix unlocked. Watching switch matrix.` と表示され、行列の表示に移ります。ロック中は行列を読みません。
3. Cornix LP の右手スペースを押します。押下は `down: row 7 col 5  (in cornix.fine_keys)`、解放は `up:   row 7 col 5`、現在押されているセルは `pressed: row 7 col 5` のように表示されます。
4. 右手スペースが `row 7 col 5` 以外だった場合は、表示された `row` / `col` を `~/.config/headmouse/config.json` の `cornix.fine_keys` に書いて `Reload config`（または再起動）します。
5. `uv run headmouse cornix-learn` を使うと、次に押したセルを検出して `cornix.fine_keys` に保存できます（既存の値を残して追加するときは `--add`）。Ctrl-C で終了します。

### 設定

```json
"cornix": {
  "enabled": true,
  "poll_ms": 25,
  "hold_ms": 40,
  "fine_keys": [{ "row": 7, "col": 5 }]
}
```

- `enabled`: Cornix 監視を使うか。`false` または起動時の `--no-cornix` で無効になります。無効でも既存のホットキー fine mode はそのまま使えます。
- `poll_ms`: Raw HID をポーリングする間隔（ms、0 より大きい値）。前回のポーリング開始時刻からこの間隔で次を実行します。
- `hold_ms`: fine mode を開始するまでに必要な連続押下時間（ms、0 より大きい値）。短いスペースタップで誤発動させないために使います。
- `fine_keys`: fine mode の対象セルの配列（1 つ以上）。各要素は `{"row": 行番号, "col": 列番号}` で、複数セルを指定できます。行は 0〜29、列は 0〜7 の整数です。
- `Reload config` で `enabled` / `poll_ms` / `hold_ms` / `fine_keys` を反映できます。既存の `config.json` に `cornix` がない場合も、既定値（有効、25ms、40ms、`row 7 col 5`）で動きます。

### BLE 切断・権限なし・CornixShow 併用時の注意

- Cornix LP と BLE で接続されていない、デバイスが見つからない、`Input Monitoring` などの権限がない、write/read が例外になる、応答が壊れているといった場合は、クラッシュせず警告をログとメニューに一度だけ出し、Cornix 監視だけを再接続まで止めます。既存のカーソル制御、マグネット吸着、ホットキー fine mode はそのまま動きます。
- 応答が1〜2回タイムアウトしただけでは切断扱いにせず、トランスポートも保持タイマーも維持したまま次のポーリングで再試行するため、1回の取りこぼしが1秒のラグになることはありません。連続 3 回タイムアウトした場合だけ未押下扱いにして警告を出し、トランスポートを閉じて再接続します。再接続は 0.1 秒から始めて最大 1 秒の指数バックオフで試み、復旧すると警告が消えてログに復旧を出します。切断中にキーを押していても fine mode は解除されます。
- Vial ロックは接続エラーではないので警告（`⚠️`）は出さず、メニューを `Cornix: locked`、アプリではロック解除パネル、`cornix-watch` では `Cornix is locked (...)` と表示します。ロック中も接続は維持され、解除を確認すると自動で行列ポーリングに戻ります。切断や再接続後にロックされていた場合は、再度ロック状態を検出してアンロック待ちに入ります。
- CornixShow や KeyOverlay も同じ Raw HID の `SWITCH_MATRIX_STATE` や Vial コマンドを送っていることがあります。headmouse は IOKit で非排他（`kIOHIDOptionsTypeNone`）に開くため、これらのアプリと同時に起動して構いません。複数クライアントで同じコマンドを送っても行列応答は同内容なので、headmouse は送信前に古い応答をドレインし、送信後は先頭が `0x02, 0x03` の応答を待って追加応答もすべて読んで最新状態を採用し、他コマンドの応答は読み飛ばします。Vial のロック解除状態（`fe 05`）や自動アンロック（`fe 06` / `fe 07`）も同じ接続のまま動作します。なお、古い headmouse や hidapi の `open_path` のように `kIOHIDOptionsTypeSeizeDevice` で排他オープンするクライアントが同居している場合だけは開けないことがあり、その場合は `Cornix: on (not connected)` になるので、排他オープンしているアプリを終了してから `Reload config` または再起動してください。

## 照度センサーによる自動停止（dark pause）

部屋が暗すぎるときに、カーソル制御を自動で一時停止し、明るくなったら自動で再開します。明るさの取得には**照度センサー（ALS）だけ**を使い、カメラは一切使いません。センサー読み取りのためにカメラの許可は不要です。

### 仕組み

- macOS の IORegistry にある `AppleSPUVD6286` サービスの `CurrentLux` プロパティを、Python から IOKit / CoreFoundation を `ctypes` で呼んで読みます（`IOServiceMatching` → `IOServiceGetMatchingServices` → `IORegistryEntryCreateCFProperty` → `CFNumberGetValue`）。`ioreg` などの外部コマンドは毎回起動しません。値は次のように直接確認できます。

  ```sh
  ioreg -r -c AppleSPUVD6286 -d 1 -w 0 | grep CurrentLux
  ```

- 読み取りはバックグラウンドのデーモンスレッドで `ambient_light.poll_ms`（既定 2000ms）ごとに行い、最新の lux と利用可否をスレッドセーフに保持します。30fps の追跡ループは照度の読み取りを待ちません。
- 1 回の読み取り失敗は無視して直前の正常値を保持します。連続して失敗した場合（既定 2 回）はセンサー利用不可として扱い、警告をログに一度だけ出し、メニューに `⚠️ Light: unavailable (…)` を表示して、**照度ガードだけ**を無効にします。カーソル制御、マグネット吸着、fine mode、Cornix などはそのまま動きます。センサーが無い機種やサービスが見つからない場合も同じで、クラッシュせず通常どおり動作します。
- センサーが復旧すると警告が消え、照度による制御が再開します。

### 停止と再開の規則

- `lux < ambient_light.min_lux`（既定 **30 lux**）になると dark pause に入ります。状態は内部で `dark_paused` になり、メニューの状態行は `Paused: too dark (12 lux)`、メニューバーのアイコンは一時停止の表示、ウィンドウの状態は `暗いため一時停止` になります。
- dark pause 中はカーソルを一切動かしません。手動ポーズと同じように fine mode とマグネット吸着を解除して状態を残さず、顔検出も止めます。停止中に fine mode やマグネットの要求が来ても無視します。
- `lux >= ambient_light.resume_lux`（既定 **45 lux**）になると自動で再開します。`resume_lux` は `min_lux` より大きい値で、再開のほうを高くすることでヒステリシス（明るさが境界付近で揺れても停止・再開を繰り返さない）を持たせます。
- `min_lux` と `resume_lux` の間の値では、直前の状態を維持します。動作中ならそのまま、停止中なら停止したままです。ちょうど `min_lux` のときは停止しません（停止条件は `lux < min_lux`）。
- 再開時は手動ポーズ解除と同じく、その時点のカーソル位置を現在の頭の向きに対応づけ直してから（再アンカー）続きます。暗いあいだに頭の向きが変わっていてもカーソルはジャンプしません。その後の頭の動きに応じて、徐々に通常の絶対マッピングへ戻ります。
- 起動直後、最初の照度サンプルが取れるまでは通常どおり動作します（安全側での停止はしません）。最初のサンプルが `min_lux` 未満なら、その時点から dark pause に入ります。
- 手動ポーズ（`⌃⌥⌘H`）との関係:
  - 手動ポーズ中は照度に関係なくポーズのままです。手動ポーズを解除した時点で暗ければ dark pause が適用されます。
  - dark pause 中に `⌃⌥⌘H`（またはメニューの Pause）を押すと手動ポーズに切り替わります。暗いままでも手動ポーズを解除しない限り再開しません。もう一度解除して暗ければ dark pause に戻ります。
- 顔が検出できない場合の既存の挙動（保持 → `No face (waiting)` → 顔復帰時に再アンカー）と共存します。照度が回復しても顔が無ければカーソルは動かず、顔が戻ったときに通常の復帰処理になります。顔なしの最中に暗くなった場合も dark pause に入ります。
- キャリブレーション中（Simple calibration / Recenter / Full calibration）は dark pause で中断せず、完了後に照度に応じて適用します。

### メニュー表示と `trigger status`

メニューバーに照度の状態行 `Light: …` が出ます。

| 表示 | 意味 |
| --- | --- |
| `Light: 103 lux` | 現在の照度。動作中 |
| `Light: 12 lux (too dark)` | `min_lux` 未満。dark pause 中 |
| `Light: 35 lux (resumes at 45)` | dark pause 中で、`min_lux` 以上 `resume_lux` 未満のヒステリシス帯。再開待ち |
| `Light: starting…` | 起動直後で、まだ最初のサンプルが届いていない |
| `⚠️ Light: unavailable (sensor not found)` | センサー利用不可。照度ガードは無効で通常動作 |
| `Light: off` | `ambient_light.enabled` が false、または `--no-ambient-light` 起動 |

dark pause 中の状態行は `Paused: too dark (12 lux)` になります。`uv run headmouse trigger status` にも `Light: …` と `dark pause: on` / `dark pause: off` が含まれます。

### 設定

```json
"ambient_light": {
  "enabled": true,
  "min_lux": 30,
  "resume_lux": 45,
  "poll_ms": 2000
}
```

- `enabled`: 照度による dark pause を使うか。`false`（または起動時の `--no-ambient-light`）で無効になります。
- `min_lux`: これ未満で dark pause に入る照度（lux、0 以上、既定 30）。
- `resume_lux`: これ以上で dark pause から再開する照度（lux、`min_lux` 以上、既定 45）。`min_lux` より大きくするとヒステリシスになります。
- `poll_ms`: 照度センサーをポーリングする間隔（ms、0 より大きい値、既定 2000）。

`Reload config` で `enabled` / `min_lux` / `resume_lux` / `poll_ms` を反映できます。既存の `~/.config/headmouse/config.json` に `ambient_light` がない場合も、既定値（有効、30 / 45 / 2000ms）で動きます。

### 確認方法（`light-watch`）

カメラもカーソル制御も使わず、照度だけを周期表示するコマンドがあります。

```sh
cd headmouse
uv run headmouse light-watch
```

1. 起動すると `Watching ambient light sensor (IORegistry AppleSPUVD6286 CurrentLux, poll 2000 ms; dark below 30 lux, resume at 45 lux).` と表示され、`HH:MM:SS  103 lux` のように現在値が周期表示されます。
2. `min_lux` 未満のときは `(too dark: would dark-pause)`、`min_lux` 以上 `resume_lux` 未満のときは `(between min_lux and resume_lux: stays paused if dark)` が付きます。画面を手で覆う、部屋の照明を消すなどで値が変わるか確認できます。
3. センサーが読めないときは `⚠️  unavailable: …` と表示されます。Ctrl-C で終了します。`--poll-ms 500` で表示間隔を一時的に変えられます。

### 試し方（実際に dark pause を動かす）

1. まず `uv run headmouse light-watch` で現在の照度を確認します（例: 103 lux）。
2. `~/.config/headmouse/config.json` の `ambient_light` を一時的に、今の照度より高いしきい値にします。例えば次のように `min_lux` と `resume_lux` の両方を上げます（`min_lux` だけを既定の `resume_lux` 45 より大きくすると、`resume_lux >= min_lux` の検証エラーになるので両方設定してください）。

   ```json
   "ambient_light": {
     "enabled": true,
     "min_lux": 1000,
     "resume_lux": 1200,
     "poll_ms": 500
   }
   ```

3. `Reload config`（または再起動）すると、メニューが `Paused: too dark (103 lux)` と `Light: 103 lux (too dark)` になり、カーソルが動かなくなります。fine mode やマグネット吸着も解除されます。
4. 照度を上げるか、`min_lux` / `resume_lux` を現在の照度より低い値に戻して `Reload config` すると自動で再開し、カーソルがジャンプしないことを確認できます。
5. `uv run headmouse --no-ambient-light` で起動すると、照度に関係なく動作し、メニューは `Light: off` になります。

試したあとは `ambient_light` の値を既定（30 / 45 / 2000）に戻してください。

## 他の入力による一時停止（input guard）

トラックパッドやマウスなど、headmouse 以外の入力ソースからポインティング入力があると、その瞬間からカーソル制御を一時停止します。headmouse を止めずに手元のトラックパッドやマウスへ持ち替えても、頭の向きでカーソルが引き戻されないようにするための機能です。最後の入力から `input_guard.timeout_ms`（既定 **2000ms**）経過すると自動で再開します。無効化中にさらに入力があるとタイマーはリセットされ、最後の入力から数え直します。

### 対象になる入力・ならない入力

- 対象: マウス / トラックパッドの実移動（`mouseMoved` で `deltaX` / `deltaY` が 0 でないもの）、左・右・その他のクリック（down / up）、ドラッグ、スクロールホイール、ピンチ（magnify）・回転（rotate）・スワイプ・スマートマグニファイなどのトラックパッド系ジェスチャ。
- 対象外: **キーボード入力は監視しません**。Cornix LP の右手スペース長押し（fine mode）や `⌃⌥⌘H` などの headmouse ホットキーと干渉させないためです。
- headmouse 自身のカーソル移動は `CGWarpMouseCursorPosition` だけで行い、これはポインタイベントを出しません（macOS 27 で 30 回のワープに対してグローバルモニタのイベントが 0 件であることを確認済み）。さらに `mouseMoved` / `mouseDragged` は `deltaX == 0` かつ `deltaY == 0` のイベントを無視するので、自前のワープがイベント化されても input guard は発動しません。
- 監視は既存のグローバルホットキーと同じ macOS の NSEvent グローバルモニタで行います。キーボードのマスクは登録しません。

### 停止と再開の規則

- 入力が届くとその場でカーソルの書き込みを止め（halt）、次のフレームで状態が `input_guarded` になります。状態行は `Paused: other input`、メニューバーのアイコンは一時停止の表示、ウィンドウの状態は `他入力で一時停止` です。
- 無効化中はカーソルを移動しません。fine mode とマグネットの新規吸着は解除・停止します（既存の手動ポーズや dark pause と同じです）。カメラと顔追跡は継続するので、顔を見失った場合の既存の処理（0.5 秒後に `No face (waiting)`、顔復帰時の再アンカー）もそのまま働きます。
- 解除時は手動ポーズ解除や dark pause 復帰と同じく、その時点のカーソル位置を現在の頭の向きに対応づけ直してから（再アンカー / rebase）続けます。無効化中に頭の向きが変わっていてもカーソルはジャンプしません。その後の頭の動きに応じて、徐々に通常の絶対マッピングへ戻ります。
- 無効化中にさらに他入力があれば `timeout_ms` のタイマーをリセットします。ちょうど `timeout_ms` 経過したフレームで解除されます。
- 手動ポーズ（`⌃⌥⌘H`）との関係:
  - 手動ポーズ中に他入力があっても手動ポーズは解除されません（状態は `paused` のまま）。
  - input guard 中に手動ポーズを押すと手動ポーズ（`paused`）に切り替わります。手動ポーズを解除した時点で input guard のタイマーがまだ残っていれば、その期限まで `input_guarded` で待ってから再開します（ジャンプしません）。
- dark pause との関係:
  - input guard 中に暗くなった場合は dark pause が優先され、状態は `dark_paused` になります。照度が回復しても input guard のタイマーが残っていれば `input_guarded` に移り、期限が過ぎてから再開します。
  - dark pause 中に他入力があっても dark pause は解除されません。照度が回復した時点で input guard のタイマーが残っていれば、その期限まで待ってから再開します。
- 顔なしとの関係: 無効化中に顔を見失ったまま `timeout_ms` が過ぎた場合は、`No face (waiting)` を優先します。顔が戻ったときは保持していたカーソル位置から再アンカーして続けます。
- キャリブレーション（Simple calibration / Recenter / Full calibration）中は input guard で中断せず、計測を邪魔しません。計測完了後にタイマーが残っていればそこで適用されます。
- 終了（`Quit` / Ctrl-C）時はモニタを外します。

### メニュー表示と `trigger status`

メニューバーに input guard の状態行 `Guard: …` が出ます。

| 表示 | 意味 |
| --- | --- |
| `Guard: on (2s)` | 有効。通常時（タイマー待機中） |
| `Guard: active (2s)` | 他入力を検出して一時停止中（`Paused: other input`） |
| `Guard: off` | `input_guard.enabled` が false、または `--no-input-guard` 起動 |
| `⚠️ Guard: unavailable (…)` | モニタをインストールできなかった。input guard だけ無効で他機能は動作 |

`uv run headmouse trigger status` の出力にも `Guard: …` が含まれ、状態が input guard 中は先頭が `input_guarded` になります。

### 設定

```json
"input_guard": {
  "enabled": true,
  "timeout_ms": 2000,
  "excluded_devices": [
    { "name": "Cornix", "vendor_id": 57624, "product_id": 1 }
  ]
}
```

- `enabled`: input guard を使うか（既定 true）。`false` または起動時の `--no-input-guard` で無効になります。
- `timeout_ms`: 最後のポインティング入力からカーソル制御を再開するまでの時間（ms、0 より大きい値、既定 2000）。小数も指定できます。
- `excluded_devices`: 入力ガードの対象外にする HID 機器の配列（省略時は空リスト）。詳しくは下の [入力ガードの除外機器（`excluded_devices`）](#入力ガードの除外機器excluded_devices) を参照してください。

`Reload config` で `enabled` / `timeout_ms` / `excluded_devices` を反映できます（一時停止中に `enabled: false` にすると即座に解除されます）。メニューの `Input guard`、メインウィンドウのスイッチ、`headmouse trigger guard-on` / `guard-off` / `toggle-guard` で実行中に切り替えることもできます（設定ファイルには書き込まず、`Reload config` または再起動で設定ファイルの値に戻ります）。既存の `~/.config/headmouse/config.json` に `input_guard` がない場合も、既定値（有効、2000ms、除外なし）で動きます。起動時から無効にするには `--no-input-guard` を使い、稼働中は設定を `enabled: false` にして `Reload config` します。CLI には `--no-input-guard` だけがあり、timeout の一時上書きオプションはありません。

### 入力ガードの除外機器（`excluded_devices`）

Cornix LP のマウスクリック系キーのように、headmouse 以外の機器（HID デバイス）からのポインタイベントで input guard が発動してしまう場合、その機器を `input_guard.excluded_devices` に追加すると、その機器からのクリック・スクロール・移動・ドラッグ・ジェスチャを input guard の対象外にできます。ほかのデバイス（内蔵トラックパッド、マウス等）からの入力は従来どおりガードを発動します。

```json
"input_guard": {
  "enabled": true,
  "timeout_ms": 2000,
  "excluded_devices": [
    { "name": "Cornix", "vendor_id": 57624, "product_id": 1 },
    "Karabiner"
  ]
}
```

- 各エントリはオブジェクト `{ "name"?: 文字列, "vendor_id"?: 整数または文字列, "product_id"?: 整数または文字列 }`、または短縮文字列（`"Cornix"` のように名前だけを指定）です。
- **一致ルール**: 指定したフィールドすべてに一致した機器だけを除外します。`name` は **大文字小文字を区別しない部分一致**（例: `"corn"` は `"Cornix"` に一致）、`vendor_id` / `product_id` は数値の完全一致です。`name` だけ、`vendor_id` + `product_id` だけ、すべての組み合わせのいずれも使えます。空の条件（`{}` や `{"name": ""}`）は設定エラーです。
- `vendor_id` / `product_id` は 10 進整数（`57624`）、10 進文字列（`"57624"`）、または `0x` 付き 16 進文字列（`"0xE118"`）を受け付けます。範囲は 0〜65535 です。`0xE118` は 10 進で **57624** です。
- `name` は macOS の IOKit / HID が報告する **Product 名** と照合します（`hid.enumerate()` の `product_string` と同じ名前です）。Cornix LP の実機では Product 名 `Cornix`、VendorID `57624`（`0xE118`）、ProductID `1` です（`hid.enumerate(0xE118, 0x0001)` で確認）。確実に除外したい場合は `{ "name": "Cornix", "vendor_id": 57624, "product_id": 1 }` のように組み合わせてください。名前だけの `"Cornix"` でも一致します。
- **GUI から編集**: メインウィンドウの `動き` ページの `入力ガードの除外機器` セクションで、現在の除外機器を確認・`削除` できます。`機器を追加…`（または `追加…`）を押すと、接続中の HID 入力機器（`hid.enumerate()` から取得し、vendor/product/name でユニーク化、キーボード・マウス・コンシューマ系の Usage Page のみ）が一覧表示され、`追加` で除外できます。すでに同じ条件で除外されている機器は `追加済み` と表示されます。hidapi が USB ID を 0 / 0 としか報告しない内蔵機器は、Product 名だけの条件で追加されます。一覧にない機器は、名前（部分一致）・VendorID・ProductID を手動入力して `手動で追加` できます（`0xE118` などの 16 進表記も可）。追加・削除は `config.json` の `input_guard.excluded_devices` だけをアトミックに書き換え（ほかの設定や未知のフィールドは保持）、稼働中の input guard に **`Reload config` なしで即時反映** されます。追加・削除に失敗した場合はシートや画面にエラーを表示し、ファイルは上書きしません。
- **デバイスの特定方法**: ポインタイベントごとに、背後の HID イベント（`CGEventCopyIOHIDEvent` / `IOHIDEventGetSenderID`）から送信元の IORegistry エントリ ID を取得し、IORegistry の `Product` / `VendorID` / `ProductID`（必要なら親エントリも）を読み取ります。結果は送信元 ID ごとにキャッシュするので、イベントごとに IORegistry を走査しません。非公開 API が使えない環境・合成イベント・送信元が特定できないイベント（HID の裏付けがない場合）は「除外なし」として従来どおり動作し、クラッシュしません（初回だけログに警告を出します）。この場合も名前や ID の指定自体は設定として保存されます。
- 設定ファイルに不正な型・値（配列でない、ID が数値でない、範囲外、空の条件など）がある場合は、起動時に分かりやすい `ConfigError` になります。`Reload config` での不正はダイアログで知らせ、動作中の設定をそのまま使い続けます。

### 注意（権限・キーボード）

- キーボード入力は対象外です。タイピングや Cornix のキー操作だけでは input guard は発動しません。
- 除外機器の判定は macOS の非公開 API と IORegistry の HID 情報に依存します。イベントから送信元を特定できない場合は、安全側（除外しない）に倒れます。その場合は `name` / `vendor_id` / `product_id` の指定を見直すか、メニューや `headmouse trigger` で代用してください。
- NSEvent のグローバルモニタをインストールできない場合（権限不足、AppKit が利用できない等）は、クラッシュせず警告をログとメニューの `⚠️ Guard: unavailable (…)` に一度だけ出し、**input guard だけ**を無効にします。カーソル移動、ホットキー、マグネット吸着、Cornix、照度ガードはそのまま動きます。必要に応じてシステム設定 > プライバシーとセキュリティ > 入力監視 / アクセシビリティを確認し、許可を変えたあとはターミナルアプリを再起動してから headmouse を起動し直してください。
- トラックパッドのスクロール慣性が続いている間はスクロールイベントが届き続けるため、その間は一時停止が延長されます。

### 試し方

1. 通常どおり `uv run headmouse` を起動し、メニューに `Guard: on (2s)` が出ることを確認します。
2. 頭を動かしてカーソルが追従している状態で、トラックパッドを指で少し動かすか、マウスを少し動かします。その瞬間にメニューの状態行が `Paused: other input`、アイコンが一時停止の表示、Guard 行が `Guard: active (2s)` になることを確認します（ウィンドウの状態は `他入力で一時停止` です）。カーソルは頭の向きでは動かなくなります。
3. トラックパッドから手を離して 2 秒待つと、メニューが `Running` に戻り、カーソルがジャンプせず現在位置から頭の動きに追従し始めることを確認します。無効化中に何度かトラックパッドを触ると、最後に触った時点から 2 秒に延長されることも確認できます。
4. 頭だけを動かしている間（自前のカーソルワープ中）に `Paused: other input` が一度も出ないことを確認します。
5. `config.json` の `input_guard.timeout_ms` を `1000` に変えて `Reload config` すると、1 秒で再開するようになります。`--no-input-guard` で起動すると `Guard: off` になり、トラックパッドを操作しても一時停止しません。
6. 入力ガードの除外機器: メインウィンドウの `動き` ページを開き、`入力ガードの除外機器` に `Cornix`（VendorID 57624 / ProductID 1）が表示されていることを確認します。`機器を追加…` で接続中の HID 機器（Cornix など）を選んで追加・`追加済み` 表示・`削除`・手動入力（`0xE118` など）を試し、変更が `Reload config` なしで `config.json` に保存され即時反映されることを確認します。Cornix LP のマウスクリック系キーを押したときに `Paused: other input` にならず、内蔵トラックパッドやマウスの操作では従来どおり一時停止になることを確認してください。
6. 手動ポーズ中・dark pause 中・顔を隠している間・Recenter 中にトラックパッドを操作しても、それぞれの状態が優先され、意図せず解除・中断されないことを確認します。fine mode 中にトラックパッドを触ると fine mode が解除され、マグネット吸着も解除されます。

## 設定ファイル

`~/.config/headmouse/config.json`（初回起動時に既定値で作成されます）。メニューの Open config でテキストエディタで開き、Reload config で反映します。

```json
{
  "camera_index": 0,
  "gain_x": 0.75,
  "gain_y": 0.75,
  "curve": 1.0,
  "one_euro": { "min_cutoff": 0.4, "beta": 3.0 },
  "yaw_half_range": 0.35,
  "pitch_half_range": 0.21,
  "magnet": {
    "enabled": true,
    "strength": 0.5,
    "radius_px": 10,
    "release_factor": 1.15,
    "poll_ms": 100,
    "require_slow": true,
    "max_speed_px_per_s": 40
  },
  "cornix": {
    "enabled": true,
    "poll_ms": 25,
    "hold_ms": 40,
    "fine_keys": [{ "row": 7, "col": 5 }]
  },
  "ambient_light": {
    "enabled": true,
    "min_lux": 30,
    "resume_lux": 45,
    "poll_ms": 2000
  },
  "fine_mode": {
    "enabled": true,
    "gain": 0.4
  },
  "input_guard": {
    "enabled": true,
    "timeout_ms": 2000,
    "excluded_devices": []
  },
  "hotkeys": {
    "bindings": {
      "toggle-pause": "⌃⌥⌘H",
      "simple-calibrate": "⌃⌥⌘C",
      "recenter": "⌃⌥⌘R",
      "calibrate": "",
      "toggle-magnet": "⌃⌥⌘M",
      "toggle-guard": "",
      "fine-mode": "⌃⌥⌘F",
      "pause": "",
      "resume": "",
      "magnet-on": "",
      "magnet-off": "",
      "guard-on": "",
      "guard-off": "",
      "fine-on": "",
      "fine-off": "",
      "toggle-fine": ""
    }
  },
  "calibration": {
    "yaw_center": 0.0, "pitch_center": 0.0,
    "yaw_min": -0.35, "yaw_max": 0.35,
    "pitch_min": -0.21, "pitch_max": 0.21
  },
  "voice_prompts": true
}
```

| キー | 既定値 | 内容 |
| --- | --- | --- |
| `camera_index` | 0 | カメラの番号。変更の反映には再起動が必要です |
| `gain_x`, `gain_y` | 0.75 | 横と縦のゲイン（0 より大きい値）。既定はジッターを抑える控えめな値で、1.0 で従来の感度 |
| `curve` | 1.0 | 応答カーブの指数（0 より大きい値） |
| `one_euro.min_cutoff` | 0.4 | One Euro フィルタの静止時のカットオフ周波数（Hz）。小さいほど滑らかで遅れも増えます。既定 0.4 は低速時のジッターを抑えます |
| `one_euro.beta` | 3.0 | 速く動いたときにカットオフを上げる強さ。大きいほど動作中の遅れが減ります |
| `yaw_half_range`, `pitch_half_range` | 0.35, 0.21 | Simple calibration および未保存起動時に中心の周りに設定する角度の半幅（rad、0.03 以上） |
| `hotkeys.bindings` | 下記 | コマンド（アクション ID）ごとのショートカット。`""` は未割り当て。[キーボードショートカットの設定](#キーボードショートカットの設定) を参照 |
| `magnet.enabled` | true | マグネット吸着を使うか |
| `magnet.strength` | 0.5 | 吸着先へ寄せる強さ（0.0〜1.0）。`raw + (target - raw) * strength`。1.0 で完全スナップ、0.0 で吸着しない |
| `magnet.radius_px` | 10 | 新しい吸着を始める距離（px、0 より大きい値）。矩形からの距離です |
| `magnet.release_factor` | 1.15 | 吸着を維持する距離は `radius_px` のこの倍率（1.0 以上） |
| `magnet.poll_ms` | 100 | Accessibility へ問い合わせる間隔（ms、0 より大きい値） |
| `magnet.require_slow` | true | true のとき、遅い動きのときだけ新しい吸着を始める |
| `magnet.max_speed_px_per_s` | 40 | `require_slow` のときの上限速度（px/秒、0 より大きい値） |
| `cornix.enabled` | true | Cornix LP の Raw HID 監視（右手スペース fine mode）を使うか |
| `cornix.poll_ms` | 25 | Cornix のスイッチマトリクスをポーリングする間隔（ms、0 より大きい値） |
| `cornix.hold_ms` | 40 | fine mode を開始するまでの連続押下時間（ms、0 より大きい値） |
| `cornix.fine_keys` | `[{"row": 7, "col": 5}]` | fine mode の対象セルの配列（1 つ以上）。`{"row": 行, "col": 列}`、行 0〜29、列 0〜7 |
| `ambient_light.enabled` | true | 照度センサーによる dark pause を使うか |
| `ambient_light.min_lux` | 30 | これ未満の照度（lux、0 以上）で dark pause に入る |
| `ambient_light.resume_lux` | 45 | これ以上の照度（lux、`min_lux` 以上）で dark pause から再開する |
| `ambient_light.poll_ms` | 2000 | 照度センサーをポーリングする間隔（ms、0 より大きい値） |
| `fine_mode.enabled` | true | fine mode を使うか |
| `fine_mode.gain` | 0.4 | fine mode 中の移動量の倍率（0 より大きい値）。小さいほど遅く細かい |
| `input_guard.enabled` | true | トラックパッド・マウス入力による一時停止（input guard）を使うか |
| `input_guard.timeout_ms` | 2000 | 最後のポインティング入力から再開するまで待つ時間（ms、0 より大きい値） |
| `input_guard.excluded_devices` | `[]` | 入力ガードの対象外にする HID 機器の配列（名前の部分一致・VendorID・ProductID）。[入力ガードの除外機器（`excluded_devices`）](#入力ガードの除外機器excluded_devices) を参照 |
| `calibration.*` | 下記 | 中立と 4 端の角度（rad）。Simple calibration、Recenter、5 点キャリブレーションで保存されます |
| `voice_prompts` | true | キャリブレーションおよび `--auto-recenter` の音声案内 |

すでに `~/.config/headmouse/config.json` がある場合、そこに書かれた `magnet.radius_px` / `release_factor` / `max_speed_px_per_s` の古い値（16 / 1.25 / 60 など）が優先されます。新しい既定値を試すには、その項目を削除するか `10` / `1.15` / `40` に書き換えて（`magnet.strength` は未指定なら `0.5`）、`Reload config` または再起動してください。`ambient_light`、`fine_mode`、`input_guard`、`hotkeys`、`cornix` がない場合も、未指定のキーは既定値（`ambient_light`: `enabled: true`、`min_lux: 30`、`resume_lux: 45`、`poll_ms: 2000`、`fine_mode`: `enabled: true`、`gain: 0.4`、`input_guard`: `enabled: true`、`timeout_ms: 2000`、`excluded_devices: []`、`hotkeys`: 主要 5 コマンドが `⌃⌥⌘H` / `⌃⌥⌘C` / `⌃⌥⌘R` / `⌃⌥⌘M` / `⌃⌥⌘F` でほかは未割り当て、`cornix`: `enabled: true`、`poll_ms: 25`、`hold_ms: 40`、`fine_keys: [{"row": 7, "col": 5}]`）で動きます。

初回起動時に作成される `config.json` には `calibration` キーを含めません。Simple calibration、Recenter、5 点キャリブレーションのいずれかを一度保存すると `calibration` が書き込まれ、次回以降の起動で自動読み込みされます。`calibration` の `yaw_min` は左端、`yaw_max` は右端、`pitch_min` は下端、`pitch_max` は上端を向いたときの角度です。既定の角度半幅は yaw ±0.35 rad（約 ±20°）、pitch ±0.21 rad（約 ±12°）です。中立から各端まで 0.03 rad（約 1.7°）以上離れていない値は無効として扱います。

### キーボードショートカットの設定

メインウィンドウのサイドバーにある `ショートカット` ページ（SF Symbol `keyboard`）から、コマンドを好きなキーに自由に割り当てられます。`headmouse trigger` の既存アクション（`status` を除く）と、押している間だけ有効な `fine-mode` が対象です。

#### GUI での割り当て方

1. サイドバーの `ショートカット` を開きます。主要 7 コマンドが日本語の名前・説明・現在のキー（キーキャップ風バッジ、未割り当ては `未設定`）・`変更` ボタン付きで並びます。
2. `変更` を押すと録音シートが開き、「キーを押してください」と大きく表示されます。修飾キーを押している間は `⌃⌥` などのプレビューがリアルタイムに出ますが、修飾キーだけでは確定しません。
3. 修飾キーと通常キーの組み合わせ（例: `⌃⌥⌘C`、`⌃⇧R`）か、単独のファンクションキー（`F13`〜`F20` など）を押すと、その場で保存されて一覧へ即反映されます。保存した内容は稼働中の headmouse にすぐ反映され、再起動は不要です。
4. `Esc` でキャンセル、`Delete` / `Backspace`（またはシートの `未割り当てにする`）で未割り当てにできます。シートの `初期値に戻す` でそのコマンドだけ既定のキーに戻せます。
5. 別のコマンドと同じキーを押した場合は、その場で警告と `置き換える` ボタンを表示します。`置き換える` を押すとこちらのコマンドが優先され、相手側のコマンドは自動で未割り当てになります。
6. オン / オフを個別に切り替えるコマンド（`pause` / `resume` / `magnet-on` / `magnet-off` / `guard-on` / `guard-off` / `fine-on` / `fine-off` / `toggle-fine`）は `詳しいコマンド（上級者向け）` の折りたたみにまとめてあります。`表示` を押すと全コマンドが同じ操作で割り当てられます。
7. ページ下部の `すべて初期値に戻す` で、確認のあと全コマンドを既定の状態（主要 5 コマンドは既定キー、ほかは未割り当て）に戻せます。

録音シートでは、通常の文字キーを修飾キーなしで押した場合や使えないキーの場合は、シートを閉じずに理由を日本語で表示します。`Delete` は修飾キーなしのときだけ「未割り当て」になり、`⌃⌫` のように修飾キーを付ければ通常のキーとして割り当てられます。キーリピートは無視します。

#### 対応アクションと既定キー

アクション ID は `headmouse trigger` のコマンド名と同じです（`status` / `activate` はコマンドではないので割り当て対象外）。未指定のアクションは未割り当てで動きます。

| アクション ID | GUI の名前 | 既定キー | 動作 |
| --- | --- | --- | --- |
| `toggle-pause` | 一時停止 / 再開 | `⌃⌥⌘H` | 一時停止と再開を切り替え（ポーズ中・キャリブレーション中など既存の状態規則に従う） |
| `simple-calibrate` | 簡易位置合わせ | `⌃⌥⌘C` | 画面中央 1 点で中立と角度範囲を更新 |
| `recenter` | リセンター | `⌃⌥⌘R` | 角度幅は保ったまま中立だけ更新 |
| `calibrate` | 5点位置合わせ | 未割り当て | 5 点キャリブレーションを開始 |
| `toggle-magnet` | マグネット吸着の切替 | `⌃⌥⌘M` | マグネット吸着のオン / オフを切り替え |
| `magnet-on` | マグネット吸着をオン | 未割り当て | マグネット吸着をオンにする |
| `magnet-off` | マグネット吸着をオフ | 未割り当て | マグネット吸着をオフにする |
| `toggle-guard` | 入力ガードの切替 | 未割り当て | input guard のオン / オフを切り替え |
| `guard-on` | 入力ガードをオン | 未割り当て | input guard をオンにする |
| `guard-off` | 入力ガードをオフ | 未割り当て | input guard をオフにする |
| `fine-mode` | 微調整モード（押している間） | `⌃⌥⌘F` | 押下中だけ fine mode。離すと即解除（`fine-on` / `fine-off` とは別） |
| `fine-on` | 微調整モードをオン | 未割り当て | fine mode をオンにする（ワンショット） |
| `fine-off` | 微調整モードをオフ | 未割り当て | fine mode をオフにする（ワンショット） |
| `toggle-fine` | 微調整モードの切替 | 未割り当て | 押すたびに fine mode のオン / オフを切り替え |
| `pause` | 一時停止（コマンド） | 未割り当て | 一時停止する（トグルではなく一方向） |
| `resume` | 再開（コマンド） | 未割り当て | 一時停止を解除して再開する |

`fine-mode` は既存の fine ホットキーと同じく、押している間だけ有効でキーを離すと解除されます。キーリピートは無視し、Cornix LP の右手スペースによる fine mode と同時に押された場合は、どちらか一方でも押されている間 fine mode を維持します。ポーズ中・キャリブレーション中・顔が検出できないときは fine mode やマグネット吸着の要求は既存の状態遷移に合わせて解除・無視されます。

#### config.json の形式（新形式と後方互換）

新しい形式では `hotkeys.bindings` にアクション ID ごとのキーを書きます。`""`・`"none"`・`null` は未割り当てです。

```json
"hotkeys": {
  "bindings": {
    "toggle-pause": "⌃⌥⌘H",
    "simple-calibrate": "⌃⌥⌘C",
    "recenter": "F19",
    "calibrate": "",
    "fine-mode": "F20",
    "fine-on": "ctrl+shift+h"
  }
}
```

- キーの書式はこれまでと同じです。修飾キー＋通常キー: `"⌃⌥⌘C"`, `"ctrl+opt+cmd+c"`, `"ctrl+shift+r"`, `"cmd+alt+p"` など（修飾キーは `ctrl` / `opt`（`alt`） / `shift` / `cmd`（`gui`）または `⌃` `⌥` `⇧` `⌘`）。単独ファンクションキー: `"F13"`〜`"F20"`（および `"F1"`〜`"F12"`, `"eisu"`, `"kana"`）。個別の無効化: `"none"`, `""`, または `null`。
- `hotkeys.bindings` の代わりに `hotkeys` 直下へアクション ID を並べる書き方も読み込みます（ただし旧形式の `pause` は互換のため「一時停止 / 再開」トグルの意味のままなので、一方向の `pause` コマンドを割り当てたいときは `bindings` の中に書いてください）。
- 旧形式の `hotkeys.pause` / `recenter` / `simple_calibrate` / `magnet_toggle` / `fine_mode` も後方互換で読み込みます。旧形式のファイルに新しいアクションが無い場合は既定値（上の表の既定キー、それ以外は未割り当て）で動きます。同じアクションを `bindings` と旧キーの両方に書いた場合は `bindings` が優先されます。
- GUI で保存すると、設定ファイルの `hotkeys` だけを `{"bindings": {...}}` の新形式に書き換えます（旧キーは新形式へ移行されます）。`calibration` / `magnet` / `fine_mode` / `cornix` / `input_guard` / `ambient_light` などほかの設定や、未知のフィールドはそのまま残し、一時ファイルに書いてから `os.replace` するアトミックな保存で更新します。壊れた JSON・オブジェクトでないファイル・ほかの設定が不正なファイルは上書きせず、エラーを表示します。
- GUI からの保存はその場で稼働中の headmouse に反映され、`Reload config` でも読み直せます。テキストエディタで `config.json` を直接編集した場合は `Reload config` または再起動で反映されます。
- 手書きの設定に無効なキーや未知のキー/アクション ID があった場合でも、アプリはクラッシュせず、ログとメニューバーの `⚠️` 行（および `ショートカット` ページ上部の警告カード）に出して既定キーへフォールバックします。重複するキーをファイルに書いた場合は明示した項目が優先され、衝突した側は自動で無効化されます（GUI から保存する場合は保存前に置き換え確認を行い、相手側を未割り当てにしてから書き込みます）。

#### 注意（権限・キーの選び方）

- **通常の文字キーを単独で割り当てることはできません**（タイピングを乗っ取って誤爆するため）。`⌃` / `⌥` / `⇧` / `⌘` の修飾キーと組み合わせるか、`F13`〜`F20` などのファンクションキーの単独押しを使ってください。GUI で単独文字キーを押した場合は保存せず、理由を表示します。
- 同じキーを複数のコマンドに割り当てることはできません。GUI では警告のあと `置き換える` を押すと相手側が未割り当てになります。`config.json` を直接編集した場合の衝突は上記のとおり明示した項目を優先し、衝突した側を無効化します。
- グローバルショートカットの受け付けには NSEvent のグローバルモニタを使うため、**アクセシビリティ**（環境によっては**入力監視**）の権限が必要です。権限がない・モニタをインストールできない環境でもクラッシュせず、警告をログに出してメニューバーと `headmouse trigger` はそのまま使えます。権限を変更したあとはターミナルアプリ（`Headmouse.app` の場合はアプリ）を再起動してください。
- GUI の変更が反映されないときは、`ショートカット` ページに警告が出ていないか、`Reload config` を実行したか、他のアプリが同じキーを使っていないかを確認してください。`fine-mode` が効かない場合は `fine_mode.enabled` が true か、ポーズ中・キャリブレーション中・顔なしになっていないかも確認してください。

One Euro フィルタは画面に対する割合（0 から 1。1 が画面の幅または高さ 1 つ分）に対してかけます。`beta` はこの割合の速度に対してかけます。低速時のカーソルのがたつきを抑えるため、`min_cutoff` の既定値は 0.4、`beta` の既定値は 3.0 です。動きが重いと感じるときは `min_cutoff` を上げ、速く動かしたときの遅れが気になるときは `beta` を上げます。

設定ファイルに不正な値があると、起動時はエラーで終了します（ファイルは書き換えません）。Reload config での不正はダイアログで知らせ、動作中の設定をそのまま使い続けます。キャリブレーションの保存は `calibration` だけを書き換え、ほかの項目や未知のキーは保ちます。

## メニューバー・ホットキー・外部トリガー

| 項目 | 既定ホットキー | 動作 |
| --- | --- | --- |
| 状態表示 | | `Running` / `Paused` / `Paused: too dark (12 lux)` / `Paused: other input` / `No face (waiting)` / `Waiting for stable face…` / `Simple calibrating: …` / `Recentering: …` / `Calibrating n/5` / カメラの問題。fine mode 中は別の状態行が `Fine: on` になる |
| キャリブレーション状態 | | `Calibration: saved` / `Calibration: default` / `Calibration: last simple HH:MM:SS` / `Calibration: last recenter HH:MM:SS` |
| マグネット状態 | | `Magnet: on (N nearby)` / `Magnet: on, snapped (N nearby)` / `Magnet: off` / `⚠️ Magnet: on (no Accessibility permission)` |
| Cornix 状態 | | `Cornix: on` / `Cornix: on (fine key pressed)` / `Cornix: off` / `⚠️ Cornix: on (not connected)` など |
| fine mode 状態 | | `Fine: on`（ホットキーまたは Cornix のキーを押している間） / `Fine: off` |
| 照度状態 | | `Light: 103 lux` / `Light: 12 lux (too dark)` / `Light: 35 lux (resumes at 45)` / `Light: starting…` / `⚠️ Light: unavailable (sensor not found)` / `Light: off` |
| input guard 状態 | | `Guard: on (2s)` / `Guard: active (2s)` / `Guard: off` / `⚠️ Guard: unavailable (…)` |
| `Open Headmouse` | `⌘O`（メニューのみ） | メインウィンドウを開く / 前面に出す。アプリメニューの `設定…`、Dock アイコンのクリックでも開ける |
| `Pause` / `Resume` | `⌃⌥⌘H` | 一時停止と再開 |
| `Magnet snap` | `⌃⌥⌘M` | マグネット吸着のオン / オフ。状態行に on / off、吸着中、近くの候補数、許可の警告を出す |
| `Input guard` | | 入力ガード（他の入力による一時停止）のオン / オフ。ウィンドウのスイッチと同じ |
| `Simple calibration (center only)` | `⌃⌥⌘C` | 画面中央を見た状態で約 1.2 秒サンプリングし、中立と角度範囲（既定 ±0.35 / ±0.21 rad）を更新・保存 |
| `Recenter — look at center` | `⌃⌥⌘R` | 画面中央を見た状態で約 1 秒サンプリングし、角度幅を保ったまま中立だけを更新・保存 |
| `Full calibration` | | 5 点キャリブレーション（完了まで停止し、中立と 4 端の範囲を保存） |
| `Reload config` | | 設定ファイル、ホットキー、マグネット吸着、Cornix 監視、照度センサー（dark pause）、fine mode、input guard の再読み込み（`camera_index` を除く） |
| `Open config` | | 設定ファイルをテキストエディタで開く |
| `Quit` | | 終了 |

メニューバーのアイコンは文字ではなく SF Symbol のテンプレート画像で、状態に応じて `cursorarrow.rays`（動作中）、`pause.circle`（ポーズ。dark pause・input guard 中を含む）、`person.crop.circle.badge.questionmark`（顔なし）、`viewfinder`（Simple calibration・Recenter・5 点キャリブレーションの計測中）、`exclamationmark.triangle`（カメラの問題など）に変わります。状態の詳細はメニューの状態行とメインウィンドウに表示されます。

グローバルホットキーの受け付けには NSEvent のグローバルモニタを使うため、アクセシビリティ（または入力監視）の権限が必要です。メニューバーの各項目と下記の `headmouse trigger` コマンドは常時使えます。

### Cornix キーボードからのキー割り当て例

Cornix LP などの分割キーボードから任意の 1 キーで Simple calibration やポーズを呼び出すには、次の 2 通りの方法があります。

1. 既定ホットキー（`⌃⌥⌘C` / `⌃⌥⌘R` / `⌃⌥⌘H`）をそのまま送る
   - Vial / QMK（`vial.rocks`）: 割り当てたいレイヤーのキーを選び、`Quantum` タブの `LCAG(kc)`（Left Ctrl + Alt + GUI）とキーを組み合わせて設定します。
     - Simple calibration（`⌃⌥⌘C`）: `LCAG(KC_C)`
     - Recenter（`⌃⌥⌘R`）: `LCAG(KC_R)`
     - Pause / Resume（`⌃⌥⌘H`）: `LCAG(KC_H)`
     - Magnet snap（`⌃⌥⌘M`）: `LCAG(KC_M)`
     - fine mode（`⌃⌥⌘F`、押している間だけ）: `LCAG(KC_F)`
   - ZMK ファームウェア: Simple calibration は `&kp LC(LA(LG(C)))`、Recenter は `&kp LC(LA(LG(R)))`、Pause / Resume は `&kp LC(LA(LG(H)))`、Magnet snap は `&kp LC(LA(LG(M)))`、fine mode は `&kp LC(LA(LG(F)))` を割り当てます。
2. 未使用のファンクションキー（`F20` など）1 キーに置き換える
   - `~/.config/headmouse/config.json` で `"hotkeys"` を変更し、メニューの `Reload config` を実行します。
     ```json
     "hotkeys": {
       "bindings": {
         "toggle-pause": "F17",
         "recenter": "⌃⌥⌘R",
         "simple-calibrate": "⌃⌥⌘C",
         "toggle-magnet": "⌃⌥⌘M",
         "fine-mode": "F20"
       }
     }
     ```
     または、メインウィンドウの `ショートカット` ページで同じ割り当てを GUI から設定できます（すぐ反映・保存されます）。
   - Cornix 側のキーには修飾キーなしの `KC_F20`（ZMK なら `&kp F20`）を割り当てるだけで動作し、他アプリのショートカットとも干渉しません。fine mode は押している間だけ有効で、離すと通常の絶対位置へ戻ります。
   - mbp5 では `F18` / `F19` は SunshineIMERemap と競合するため、`F18` / `F19` は使わず `F13`〜`F17` や `F20` を使ってください。

### コマンドラインからの外部トリガー（`headmouse trigger`）

起動中の `headmouse` は `~/.cache/headmouse/control.sock`（パーミッション `0600`）でローカル制御コマンドを受け付けます。別ターミナル、シェルスクリプト、AeroSpace の `exec-and-forget` などから呼び出せます。

```sh
uv run headmouse trigger simple-calibrate   # 中央 1 点の簡易キャリブレーションを開始
uv run headmouse trigger recenter           # 中立のみ更新するリセンターを開始
uv run headmouse trigger calibrate          # 5 点キャリブレーションを開始
uv run headmouse trigger toggle-pause       # ポーズ／再開を切り替え（pause / resume も可）
uv run headmouse trigger toggle-magnet      # マグネット吸着のオン／オフ（magnet-on / magnet-off も可）
uv run headmouse trigger fine-on            # fine mode をオンにする（押し続けている状態に相当）
uv run headmouse trigger fine-off           # fine mode をオフにして通常の絶対位置へ戻す（toggle-fine も可）
uv run headmouse trigger guard-on           # input guard をオンにする（guard-off / toggle-guard も可）
uv run headmouse trigger status             # 現在の状態（キャリブレーション、Magnet、fine mode、照度、input guard、dark pause を含む）を表示
```

### ポーズと再開、顔が見えないとき

- ポーズ中はカーソルを一切動かしません。ポーズ要求を受けた時点でカーソルへの書き込みを止めるので、次のフレームを待たずに止まります。ポーズ中は顔検出も止めます。
- 照度が `ambient_light.min_lux` 未満になると、同じように dark pause に入ってカーソルを動かさず、fine mode とマグネット吸着を解除します。`resume_lux` 以上で再開し、手動ポーズ解除と同じ方法で現在のカーソル位置から続けます。手動ポーズ中は照度に関係なくポーズのままで、解除時に暗ければ dark pause が適用されます（[照度センサーによる自動停止（dark pause）](#照度センサーによる自動停止dark-pause)）。
- トラックパッドやマウスからポインティング入力があると、input guard に入ってカーソルを動かさず、fine mode とマグネット吸着を解除します。最後の入力から `input_guard.timeout_ms` 経過すると再開し、手動ポーズ解除と同じ方法で現在のカーソル位置から続けます。キーボード入力は対象外です（[他の入力による一時停止（input guard）](#他の入力による一時停止input-guard)）。
- 再開するときは、その時点のカーソルの位置から続けます。ジャンプしないよう、そのときの頭の向きを現在のカーソル位置に対応づけ、その差分を保ちます。差分は頭を動かすほど小さくなるので、何度か画面を端まで見渡せば、元の絶対位置のマッピングに戻ります。
- 顔が検出できないフレームではカーソルを動かさず、最後の位置で保持します。0.5 秒以上続くと内部的に一時停止の状態になり、顔が戻ると再開時と同じ方法で続きから動かします（顔復帰時に勝手にリセンターはしません）。
- 保存済みキャリブレーションがない初回起動時は最初の安定姿勢が取れるまで、またリセンター中や 5 点キャリブレーション中は完了するまでカーソルは動きません。完了後はそのときのニュートラルを基準にカーソルが動きます。

## 権限と症状

WezTerm など、`headmouse` を起動したターミナルアプリに対して許可します。初回の起動時に確認ダイアログが出るはずです。

| 権限 | 設定の場所 | 必要な理由 |
| --- | --- | --- |
| カメラ | システム設定 > プライバシーとセキュリティ > カメラ | 頭の向きの推定 |
| アクセシビリティ | システム設定 > プライバシーとセキュリティ > アクセシビリティ | カーソル移動、グローバルホットキー、マグネット吸着、input guard のグローバルモニタ（環境によっては入力監視の許可も必要） |
| 入力監視（Input Monitoring） | システム設定 > プライバシーとセキュリティ > 入力監視 | Cornix LP の Raw HID 監視（BLE 接続している場合のみ。不要なら `cornix.enabled` を false にする） |

照度センサー（ALS）の読み取りにはカメラや追加の許可は不要です。カメラは照度の取得に使いません。

許可を変えたあとは、ターミナルアプリを再起動してから `headmouse` を起動し直してください。

| 症状 | 原因と対処 |
| --- | --- |
| ログに `cannot open camera 0`、または `camera opened but delivers no frames` が出る。メニューバーのアイコンが警告表示になる | カメラの許可がない、別アプリが使用中、または `camera_index` が違います。許可を確認します。許可を出した直後は 2 秒ごとに開き直すので、そのまま待てば動き出します |
| `--dry-run` では yaw/pitch が出るが、通常起動ではカーソルが動かない | アクセシビリティの許可が必要です。起動時に警告のログが出ます |
| `⌃⌥⌘H` / `⌃⌥⌘R` / `⌃⌥⌘C` / `⌃⌥⌘M` / `⌃⌥⌘F`（または自分で割り当てたキー）が反応しない | アクセシビリティ（または入力監視）の許可を確認します。`ショートカット` ページの警告カード、またはメニューバーの `⚠️` 行に、無効なキーや重複の警告が出ていないか確認します。`Reload config` で設定ファイルを読み直し、それでもだめならメニューバーの各項目や `uv run headmouse trigger simple-calibrate` / `fine-on` で代用できます。通常の文字キーを修飾キーなしで割り当てることはできません（F13〜F20 か修飾キー付きの組み合わせを使ってください） |
| ボタンに近づいてもカーソルが寄らない。メニューが `⚠️ Magnet: on (no Accessibility permission)` | マグネット吸着にはアクセシビリティ許可が必要です。許可すると吸着が戻り、カーソル移動自体は許可の状態に従います。メニューの `Magnet snap` がオフ、ポーズ中、キャリブレーション中、顔なし、fine mode 中、速く通過しているときも寄りません。`magnet.strength` が小さいと寄る量も小さくなります |
| `⌃⌥⌘F`（または割り当てた `fine-mode` のキー）を押してもカーソルが遅くならない。`Fine: on` にならない | `config.json` の `fine_mode.enabled` が true か、`hotkeys.bindings.fine-mode`（旧 `hotkeys.fine_mode`）が無効・衝突していないかを `ショートカット` ページの警告や `Reload config` で確認します。ポーズ中、キャリブレーション中、顔なしのあいだは無効です。離したときに元の位置へ戻らないときは、押している間ずっと `Fine: on` が出ているか確認します |
| Cornix の右手スペースで `Fine: on` にならない。メニューが `Cornix: locked` になり、画面中央にロック解除のパネルが出る | Cornix LP が Vial でロックされています。Cornix の A と S を同時に押し続けてください。解除されるとパネルがフェードアウトして消え、メニューが `Cornix: on` に戻り、行列の監視が再開します。ロック中は警告ではないので `⚠️` は出ません。左手側のコンボが異なる場合は `cornix-watch` の表示で確認できます |
| Cornix の右手スペースで `Fine: on` にならない。メニューが `⚠️ Cornix: on (not connected)` になる | Cornix LP が BLE で接続されているか、`Input Monitoring` の許可があるか確認します。1回の応答取りこぼしは自動で再試行され、1〜2回のタイムアウトでは警告は出ません。警告が出るのは連続3回の応答なしや接続エラーなどの持続的な失敗のときです。`uv run headmouse cornix-watch` を実行して右手スペースのセルが `row 7 col 5` と表示されるか確認し、違う場合は `cornix.fine_keys` をその値に書き換えて `Reload config` を実行します。`cornix.enabled` が true で `hold_ms` 以上押していることも確認します。許可や接続を直したあとは `Reload config` または再起動します |
| `cornix-watch` に何も表示されない、`⚠️ Cornix unavailable: not connected` と出る | Cornix LP が BLE 接続されているか、ターミナルアプリに `Input Monitoring` の許可があるかを確認します。KeyOverlay や CornixShow など他のアプリとの同時利用は可能ですが、古い headmouse や hidapi の `open_path` のように排他（`kIOHIDOptionsTypeSeizeDevice`）で開いているアプリがあれば、そちらを終了してから再実行します |
| `cornix-watch` に `Cornix is locked (...)` と出て行列が表示されない | Vial ロック中の正常な表示です。Cornix の表示されたコンボ（既定は A + S）を同時に押し続けると解除され、`Cornix unlocked. Watching switch matrix.` のあと行列が表示されます |
| メニューが `Paused: too dark (12 lux)` になり、カーソルが動かない | 部屋が暗くて dark pause 中です。`uv run headmouse light-watch` で現在値を確認できます。明るくするか、`ambient_light.min_lux` / `resume_lux` を下げて `Reload config` します。一時的に切るには `--no-ambient-light` で起動するか `ambient_light.enabled` を false にします |
| メニューが `⚠️ Light: unavailable (sensor not found)` になる | この Mac に `AppleSPUVD6286` の照度センサーが見つからないか、読み取りに失敗しています。照度ガードだけが無効になり、カーソル制御は通常どおり動きます。`uv run headmouse light-watch` で状態を確認できます |
| メニューが `Paused: other input` になり、頭を動かしてもカーソルが動かない | トラックパッドやマウスの入力（移動・クリック・ドラッグ・スクロール・ジェスチャ）を検出して input guard が働いています。最後の入力から `input_guard.timeout_ms`（既定 2000ms）で自動的に再開します。止めたくなければ `input_guard.timeout_ms` を短くするか `enabled: false`、または `--no-input-guard` で起動します。頭を動かしているだけ（自前のワープ）では発動しません |
| メニューが `⚠️ Guard: unavailable (…)` になる | input guard のグローバルモニタをインストールできなかったか、途中で外れました。input guard だけが無効になり、カーソル制御やホットキーなどは通常どおり動きます。システム設定 > プライバシーとセキュリティ > 入力監視 / アクセシビリティの許可を確認し、`Reload config` または再起動します |
| 座り直したら中央の位置がずれた | 画面中央を見た状態で、範囲ごと合わせ直すなら `⌃⌥⌘C`（Simple calibration）、5 点の範囲を保ったまま中立だけ直すなら `⌃⌥⌘R`（Recenter）を押し、約 1 秒そのまま保ちます |
| 顔が検出されず `No face (waiting)` のまま | 明るさ、カメラの向き、顔がフレームに入っているかを確認します |
| 動きの向きが逆に感じる | 角度の定義とキャリブレーションの順番を確認します。実機で yaw の符号が想定と違う場合は報告してください |

`--dry-run` はカメラの許可だけで動きます（アクセシビリティは不要で、メニューバーも出しません）。`--dry-run --calibrate` で行ったキャリブレーションの結果は、通常の起動と同じく設定ファイルに保存されます。

## 安全策

- カーソルは `CGWarpMouseCursorPosition` でしか動かしません。クリック、ドラッグ、スクロールのイベントは作りません（ソースにその API が含まれないことをテストで確認しています）。マグネット吸着も同じで、見つけた要素に対して `AXPress` は実行しません。
- input guard はポインティング入力の監視だけを行い、キーボード入力やマウスボタンの合成はしません。headmouse 自身のカーソルワープはポインタイベントを出さないため、自分の移動で input guard は発動しません。監視できない場合は警告を一度出して input guard だけを無効にします。
- 移動先はメインディスプレイの内側にクランプします。
- ポーズ、dark pause（照度不足による自動停止）、リセンター・キャリブレーション中、終了時はカーソルへの書き込みを止めます。ループが例外で落ちたときも停止します。
- 例外などで落ちても、止まるのは `headmouse` のプロセスだけです。OS のカーソルはそのまま使えます。カメラも終了時に解放します。
- 画面外へは動かしません。

止まらなくなったときは、メニューの Quit、ターミナルの Ctrl-C、`pkill -f headmouse` のいずれかで終了できます。

## 既知の制約

- マルチモニタ非対応です。メインディスプレイ（メニューバーのある画面）だけを対象にします。画面サイズは `CGDisplayBounds(CGMainDisplayID())` から取ります。`NSScreen.main` はフォーカスのあるウィンドウの画面を指して別のディスプレイになることがあるため、メインディスプレイの定義には使っていません（1 枚だけなら同じ値です）。
- クリックはしません。クリックは別のキーボードなどで行ってください。
- 物理マウスやトラックパッドのポインティング入力は input guard が自動検出し、最後の入力から `input_guard.timeout_ms` のあいだカーソル制御を一時停止します。ただしキーボード入力は対象外なので、キーボード操作中に頭を動かすとカーソルは動きます。併用時はホットキーかメニューで手動ポーズも使えます（[他の入力による一時停止（input guard）](#他の入力による一時停止input-guard)）。
- `CGWarpMouseCursorPosition` はマウス移動のイベントを出さないため、アプリによってはカーソルが動いてもホバー表示が更新されないことがあります。
- 座標は頭の向きだけで決めるため、カメラの位置や座る位置、姿勢が変わると中央がずれます。ずれたときは画面中央を見て `⌃⌥⌘R`（またはメニューの `Recenter`）でニュートラルを合わせ直してください。可動域そのものを測り直すときは `--calibrate` またはメニューの `Full calibration` を使います。
- 暗い場所や逆光、顔の一部が隠れる状況では推定が不安定になります。
- 照度センサーの読み取りは `AppleSPUVD6286` の `CurrentLux` に依存します。このサービスがない Mac や、OS の変更でプロパティ名が変わった環境では `⚠️ Light: unavailable` になり、dark pause は無効になります（カーソル制御は通常どおり動きます）。
- マグネット吸着は、Accessibility が押せる要素として返すコントロールにだけ働きます。Electron 製アプリの一部、Unity、ゲーム、キャンバス上の UI には寄らないことがあります。寄らないときは頭の向きの位置のまま動きます。

## オーナーに試してほしい項目

実カメラでの動作は、次の手順で確認してください。

1. 初回起動（保存なし）: `~/.config/headmouse/config.json` がない（または `calibration` が未保存の）状態で `uv run headmouse` を起動し、5 点フローなしで顔が安定した時点から既定範囲（yaw ±20°、pitch ±12°）でカーソルが動くこと、メニューに `Calibration: default` と出ることを確認する。
2. 簡易キャリブレーション（Simple calibration）: 画面中央を見た状態で `⌃⌥⌘C`（またはメニューの `Simple calibration (center only)`、ウィンドウの `簡易キャリブレーション`、別ターミナルからの `uv run headmouse trigger simple-calibrate`）を実行し、`center` の音声と計測中の表示（`viewfinder`）のあと約 1.2 秒で `Glass` 音が鳴って中央と範囲が設定・保存され、メニューが `Calibration: last simple ...` になることを確認する。
3. 手動リセンター（Recenter）: 画面中央を見た状態で `⌃⌥⌘R`（またはメニューの `Recenter — look at center`）を押し、約 1 秒後に既存の角度幅を保ったまま中立だけが更新され、メニューが `Calibration: last recenter ...` に変わること、再起動すると保存済みの値（`Calibration: saved`）ですぐ動き出すことを確認する。
4. ショートカット設定と Cornix 連携: GUI の `ショートカット` ページで `簡易位置合わせ` を `F17`、`微調整モード（押している間）` を `F20` などに変更して（または `config.json` の `hotkeys.bindings` を変えて `Reload config` して）、Cornix 側に割り当てたキーから呼び出せることを確認する。GUI の録音シートで Esc キャンセル・Delete で未割り当て・重複時の置き換え警告と相手側の未割り当て化・`すべて初期値に戻す`・再起動なしの即時反映も確認する。単独の文字キーでは保存されず日本語の案内が出ることも確認する。mbp5 では `F18` / `F19` は SunshineIMERemap と競合するため使わない。
5. 5 点キャリブレーション: 左右・上下の可動域そのものを実測したい場合に `uv run headmouse --calibrate`（またはメニューの `Full calibration`）を実行し、5 点の音声案内に従って四隅まで届く範囲が保存されることを確認する。
6. 速度感・応答カーブ・平滑化: 既定では感度控えめ（`gain` 0.75）で平滑化強め（`min_cutoff` 0.4、`beta` 3.0）です。以前の感度に戻すなら `--gain 1.0`、さらに速くしたいなら `--gain 1.5`、中央を細かくしたいなら `--curve 1.5`、もっと滑らかにしたいなら `--min-cutoff 0.3`、速い動きの遅れを減らしたいなら `--beta 6` などを試し、気に入った値を設定ファイルに書く。
7. ポーズと顔なし・Quit: `⌃⌥⌘H` でポーズと再開ができること、カメラを手で覆って外したときに勝手にリセンターされず元の位置から続きで動くこと、Quit でカーソル制御とカメラが止まること、Cornix LP キーボードでのクリックが頭で動かしたカーソル位置で効くこと。
8. マグネット吸着: アクセシビリティを許可したうえで、システム設定や Finder のボタンに頭をごくゆっくり向けると、ボタンの矩形から半径 10px 以内に入ったときだけ半分（`magnet.strength` 0.5）だけ寄ること。同じボタンの上を速く通り過ぎると寄らないこと。一度寄ったあとは少し動かしても留まり、矩形から 11.5px より離すと外れること。`⌃⌥⌘H` のポーズ中、キャリブレーション中、顔を隠しているあいだは寄らないこと。`⌃⌥⌘M` またはメニューの `Magnet snap` でオフにすると寄らなくなること。`magnet.strength` を 1.0 にすると従来の完全スナップ、0.0 にすると吸着しなくなることを確認する。Chrome のボタンやリンクでも試し、Unity やキャンバスの UI では寄らないことがあることを確認する。許可を外すとメニューが `⚠️ Magnet: on (no Accessibility permission)` になり、カーソルは頭の向きだけで動くこと。
9. fine mode（hold-to-slow）: 画面中央付近を見ている状態で `⌃⌥⌘F`（Cornix LP からは `LCAG(KC_F)` または単一キー `F20`。mbp5 では `F18` / `F19` を使わない）を押しっぱなしにし、メニューの状態行が `Fine: on` になること。押している間に頭を動かすと、通常の約 0.4 倍（`fine_mode.gain` 0.4）の移動量でゆっくり動くこと。頭を片側に振り続けると画面の端まで届き、途中で止まらないこと（キャリブレーション範囲を超えても fine の変位が飽和しないこと）。キーを離すと即座に通常の絶対位置の座標へ戻り、`Fine: off` になること。押している間はボタンに吸着しないこと。ポーズ中・キャリブレーション中・顔を隠しているあいだにキーを押しても状態が残らず、再開後にもう一度押すまで fine mode にならないこと。
10. Cornix 右手スペースの fine mode: まず `uv run headmouse cornix-watch` を実行し、ロックされていれば `Cornix is locked (hold A + S to unlock)` に従って A + S を押し、解除後に Cornix LP の右手スペースを押して `down: row 7 col 5  (in cornix.fine_keys)` と `up:   row 7 col 5` が出ることを確認する（違うセルならその `row` / `col` を `cornix.fine_keys` に書く）。次に通常の headmouse を起動し、ロック中なら画面中央に「Cornix のロックを解除してください」「A と S を同時に押し続けてください」のフローティングパネルがふわっと出て、A + S を押し続けて解除するとフェードアウトして消え、メニューが `Cornix: on` になること。右手スペースを押している間だけメニューが `Fine: on` になって頭の動きが約 0.4 倍に縮み、Layer 2 と同時に fine mode になること。押下から fine mode までおおむね 40〜100ms（典型 70ms 前後）で反応すること。短く押して離したときは fine mode にならないこと。離すと即座に通常の絶対位置へ戻ること。`⌃⌥⌘F` と右手スペースを両方押した場合は両方離すまで fine mode が続くこと。ポーズ・キャリブレーション・顔を隠している間は解除され、顔を戻してキーを押し続けていても勝手に位置がずれないこと。Cornix LP の BLE を切ると `⚠️ Cornix: on (not connected)` になり、警告は一度だけで、頭のカーソル制御と `⌃⌥⌘F` はそのまま動くこと。
11. 照度センサーと dark pause: `uv run headmouse light-watch` で現在の照度（例: `103 lux`）が表示されることを確認する。`config.json` の `ambient_light` を `min_lux: 1000` / `resume_lux: 1200` / `poll_ms: 500` に一時変更して `Reload config`（または再起動）し、メニューが `Light: 103 lux (too dark)` と `Paused: too dark (103 lux)` になってカーソルが動かなくなること、fine mode とマグネット吸着が解除されることを確認する。`min_lux` / `resume_lux` を現在値より下に戻して `Reload config` すると自動で再開し、再開時にカーソルがジャンプしないこと、顔を隠しているあいだは照度が回復しても動かず、顔を戻すと通常どおり復帰することを確認する。手動ポーズ中は照度が変わってもポーズのままで、解除時に暗ければ `Paused: too dark …` になること、dark pause 中に `⌃⌥⌘H` を押すと手動ポーズに切り替わることも確認する。`uv run headmouse --no-ambient-light` で起動すると `Light: off` で照度に関係なく動くこと、`uv run headmouse trigger status` に `Light:` と `dark pause:` が出ることも確認する。確認後は `ambient_light` を既定（30 / 45 / 2000）に戻す。
12. 他の入力による一時停止（input guard）: 保存済みキャリブレーションで `uv run headmouse` を起動し、メニューに `Guard: on (2s)` が出ることを確認する。頭を動かしてカーソルが追従している間に、物理トラックパッドを指で動かす/クリックする/スクロールする、またはマウスを動かすと、その瞬間に状態が `Paused: other input`、アイコンが一時停止の表示、Guard 行が `Guard: active (2s)` になり、カーソルが止まることを確認する。無効化中にさらにトラックパッドへ触れるとタイマーがリセットされ、最後の入力から約 2 秒で `Running` に戻り、カーソルがジャンプせず現在位置から頭の動きに追従し始めることを確認する。頭だけを動かしている間（自前のカーソルワープ中）は一度も `Paused: other input` が出ないこと、fine mode 中にトラックパッドへ触れると fine mode とマグネット吸着が解除されること、手動ポーズ中・dark pause 中・顔を隠している間・Recenter 中はそれぞれの状態が優先されることを確認する。`config.json` の `input_guard.timeout_ms` を `1000` に変えて `Reload config` すると 1 秒で再開すること、`uv run headmouse --no-input-guard` で `Guard: off` になりトラックパッド操作で停止しないこと、`uv run headmouse trigger status` に `Guard:` が出ることも確認する。キーボード入力だけでは発動しないことも確認する。
13. 入力ガードの除外機器（Cornix）: メインウィンドウの `動き` ページの `入力ガードの除外機器` に Cornix（`Cornix` / VendorID `57624` / ProductID `1`）が表示されていることを確認する。Cornix LP のマウスクリック系キーを押してもメニューが `Paused: other input` / `Guard: active` にならずカーソルが止まらないこと、内蔵トラックパッドやマウスの操作では従来どおり `Paused: other input` になることを確認する。`機器を追加…` で接続中の HID 機器から追加・`追加済み` 表示・`削除`・手動入力（`0xE118` など）を試し、`Reload config` なしで `config.json` の `input_guard.excluded_devices` に保存・即時反映されることも確認する。

気に入った値が見つかったら、設定ファイルに書くか、起動コマンドにオプションとして付けてください。

## 配布用の macOS アプリバンドル（`Headmouse.app`）

受取側に Python や uv がなくても起動できるスタンドアロンの `Headmouse.app` をビルドできます。

### ビルド

```sh
cd headmouse
./scripts/build_app.sh                                # dist/Headmouse.app と dist/Headmouse-0.1.0.zip を作る
./scripts/build_app.sh --copy-to ~/Downloads          # ビルド後に指定ディレクトリへコピー
./scripts/build_app.sh --copy-to ~/Downloads --force  # 既存の成果物を上書きする場合のみ
./scripts/build_app.sh --skip-smoke                   # オフスクリーン GUI 自己テストを省略
```

- 必要なもの（ビルドする Mac のみ）: macOS（Apple Silicon / arm64。macOS 27 で検証）、`uv`、Xcode Command Line Tools（`codesign` / `ditto` / `plutil`）。アイコンを再生成する場合は `rsvg-convert` と `iconutil` も使います（ない場合はコミット済みの `assets/AppIcon.icns` と `assets/menubar-icon.png` をそのまま使います）。
- ビルド用の依存（`pyinstaller`）は `pyproject.toml` の `[dependency-groups] build` にあり、スクリプトが `uv sync --group build` で同期します。通常の実行には不要です。
- `scripts/build_app.sh` は PyInstaller で `.app` を作成し、`assets/`・`AppIcon.icns`・モデル `face_landmarker.task`（`~/.cache/headmouse/` からコピー、なければ Google の配布 URL から取得）を `Contents/Resources/` に同梱し、Info.plist を設定して ad-hoc 署名（`codesign --force --deep --sign -`）し、`ditto` で `Headmouse-<version>.zip` を作ります。
- Info.plist には `CFBundleName` / `CFBundleDisplayName` = `Headmouse`、`CFBundleIdentifier` = `com.yukurust.headmouse`、`CFBundleShortVersionString` / `CFBundleVersion`（0.1.0）、`CFBundleIconFile` = `AppIcon`、`NSCameraUsageDescription`（日本語）、`LSApplicationCategoryType` = `public.app-category.utilities`、`NSHighResolutionCapable`、`LSMinimumSystemVersion` = `13.0` を設定します。
- モデルを同梱しているので、配布先で初回起動時にネットワークがなくても顔推定が動きます。設定やキャッシュは初回起動時にユーザー領域（`~/.config/headmouse/` など）に作成されます。
- ビルドの最後に `HEADMOUSE_SMOKE_TEST=1` で AppKit のメインウィンドウ・アプリメニュー・AVFoundation / PyObjC / MediaPipe / OpenCV / hidapi の読み込みをオフスクリーン確認します（カメラやカーソル、画面には触れません）。`--skip-smoke` で省略できます。
- 成果物は `dist/Headmouse.app` と `dist/Headmouse-0.1.0.zip` です。`--copy-to DIR` を付けると指定ディレクトリへコピーします（既存の `Headmouse.app` / zip があれば上書きせずエラーにします。`--force` で上書き）。

### 署名・公証と配布時の注意

- このビルドは **ad-hoc 署名のみ**で、Apple Developer ID 署名と公証（notarization）は行っていません。そのため、他の Mac へ配布すると Gatekeeper により「開発元を検証できません」と警告されることがあります。
- 本格的に配布する場合は、Apple Developer Program の Developer ID Application 証明書で署名し（`codesign --force --options runtime --timestamp --deep --sign "Developer ID Application: ..." Headmouse.app` など）、`xcrun notarytool submit Headmouse-0.1.0.zip --keychain-profile ... --wait` で公証し、`xcrun stapler staple Headmouse.app` でチケットを添付したうえで zip を作り直してください。Hardened Runtime と必要な entitlements も設定してください。
- ad-hoc 署名のままでも、自分でビルド・利用する場合は起動できます（初回は右クリック > 開く、または システム設定 > プライバシーとセキュリティ から許可）。配布先では `xattr -dr com.apple.quarantine Headmouse.app` が必要になる場合がありますが、公証済みビルドでは不要です。
- 署名が変わるたびに macOS のプライバシー許可（カメラ・アクセシビリティ・入力監視）はリセットされることがあります。`Headmouse.app` に対して許可を与え、許可変更後はアプリを再起動してください。
- ビルドは Apple Silicon（arm64）向けです。Intel Mac や Universal バイナリは対象外です。
- アイコンのソースは `assets/icon.svg`（アプリ用、角丸スクエア + 頭シルエット + ポインタ）と `assets/menubar-icon.svg`（メニューバー用テンプレート）です。`scripts/make_icon.sh` で `assets/AppIcon.icns`・`assets/icon-1024.png`・`assets/menubar-icon.png` を再生成できます。

## 開発

```sh
cd headmouse
uv sync
uv run pytest          # カメラ・画面なしで動く単体テスト
uv run ruff check .
```

| ファイル | 内容 |
| --- | --- |
| `src/headmouse/pose.py` | 変換行列から yaw / pitch / roll を取り出す |
| `src/headmouse/mapping.py` | 角度から画面座標へのマッピング、gain、curve、クランプ |
| `src/headmouse/filters.py` | One Euro フィルタ |
| `src/headmouse/config.py` | 設定の読み込み、検証、保存、コマンドラインによる上書き |
| `src/headmouse/calibration.py` | 5 点キャリブレーション、安定姿勢の検出、リセンターの状態遷移 |
| `src/headmouse/controller.py` | フレームごとの制御（初期ニュートラル、リセンター、ポーズ、顔なし、再開、平滑化、fine mode、カーソル移動） |
| `src/headmouse/tracker.py` | カメラ、モデルのダウンロード、FaceLandmarker |
| `src/headmouse/runner.py` | カメラから制御までの 30 fps ループ |
| `src/headmouse/cursor.py` | Quartz のカーソル操作と、テスト・`--dry-run` 用の仮想カーソル |
| `src/headmouse/magnet.py` | 近くの押せる要素へのマグネット吸着（Accessibility のヒットテスト、`strength` による部分スナップ） |
| `src/headmouse/cornix.py` | Cornix LP の Vial Raw HID スイッチマトリクス監視（`hidapi`、バックグラウンドポーリング、再接続、Vial ロック検出とアンロック待ち） |
| `src/headmouse/ambient_light.py` | 照度センサー（IORegistry の `AppleSPUVD6286` / `CurrentLux`）の読み取り、バックグラウンドポーリング、利用不可時のフォールバック |
| `src/headmouse/input_guard.py` | NSEvent グローバルモニタによるトラックパッド・マウス入力の検出、自前ワープ除外、利用不可時のフォールバック |
| `src/headmouse/ipc.py` | `headmouse trigger` 用のローカル Unix ドメインソケット制御 |
| `src/headmouse/app.py`, `app_menus.py`, `hotkey.py`, `announcer.py` | メニューバー、標準アプリメニュー / Dock メニュー、Cornix ロック解除の HUD パネル、設定可能なグローバルホットキー、音声案内 |
| `src/headmouse/ui_model.py` | GUI の表示モデル（状態の日本語表示、ステータス行、権限行、スナップショット）。AppKit 非依存 |
| `src/headmouse/main_window.py` | AppKit のメインウィンドウ（標準コントロール、SF Symbols、ライト / ダーク対応）。失敗しても本体は継続 |
| `src/headmouse/permissions.py` | カメラ・アクセシビリティ・入力監視の許可状態取得とシステム設定へのリンク |
| `src/headmouse/resources.py`, `smoke.py` | 同梱モデル / アセットの解決と、バンドルのオフスクリーン自己テスト |
| `assets/icon.svg`, `assets/menubar-icon.svg`, `assets/AppIcon.icns`, `assets/icon-1024.png`, `assets/menubar-icon.png` | アプリアイコンのソースと生成物、メニューバー用テンプレート画像 |
| `scripts/make_icon.sh`, `scripts/build_app.sh`, `scripts/headmouse_launcher.py` | アイコン生成、スタンドアロン `Headmouse.app` のビルド、PyInstaller エントリポイント |

テストは、既知の yaw / pitch の列を合成して流し、保存済み・未保存の起動、リセンター、5 点キャリブレーションからカーソル位置、ポーズ、再開、顔なし、終了までの動作を確認しています。
