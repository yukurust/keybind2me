# keybind2me

> **Mac をキーボードだけで操る、自分専用のキーバインド環境**  
> AeroSpace (タイリングウィンドウマネージャー) + JankyBorders + WezTerm + Dynamic Island 風ノッチ HUD + Liquid Glass チートシート

---

## ✨ Features

- **AeroSpace (Tiling Window Manager)**
  - 用途別ワークスペース（`Development`, `Browser`, `Note`, `Chat`, `AI`, `Other`）
  - キーボードショートカットで瞬時にアプリ・画面切り替え
  - アプリ自動ルーティング（Cursor, WezTerm, Linear, Obsidian, Slack, LINE など）
  - Finder のオーバーレイ（フローティング）表示
  - **フォーカス時マウス自動追従**: `on-focus-changed` により、フォーカス移動先のウィンドウ中央へカーソルが自動で移動
- **JankyBorders (`borders`)**
  - 今フォーカスしているウィンドウの周囲にカラフルな枠線（シアン `0xff59c7fa` / 幅 `4.0`）を表示し、注目ウィンドウを一目で強調
  - AeroSpace 起動時に自動で立ち上がるよう `after-startup-command` へ組み込み済み
- **Dynamic Island 風 Notch HUD (Swift 自作)**
  - ワークスペース切り替え時に、MacBook のノッチからピル型バッジがニョキッとスプリングアニメーションで飛び出して通知
  - 外部ステータスバーツール不要（Mac 標準の Swift でネイティブ描画）
- **Liquid Glass チートシートウィジェット (Swift 自作)**
  - 画面左下（Dock の左側の空きスペース）に Dock と同じ高さ・位置で自動追従して常駐
  - macOS 26+ の純正 `NSGlassEffectView`（`.clear` スタイル）を採用し、OS の `システム設定 > 外観 > Liquid Glass` の強度設定にリアルタイム追従
- **WezTerm**
  - キーボードドリブンなターミナル設定 & キーバインド（Leader: `Ctrl + Q`）
- **Vimium (Zen)**
  - キー割り当てを [`vimium/key-mappings`](vimium/key-mappings) で管理
  - Zen を終了した状態で `vimium/apply.sh` を実行すると、その内容が Vimium に入る
- **Homerow**
  - AeroSpace でフォーカスした前面ウィンドウのボタンとスクロールをキーボードで操作する
  - クリックは `Control-F`（検索付きは `Command-Shift-Space`）、スクロールは `Control-J` のあと `hjkl`
  - `WezTerm` は無効化対象（`disabled-bundle-paths`）
  - 設定は [`homerow/com.superultra.Homerow.plist`](homerow/com.superultra.Homerow.plist)。`homerow/apply.sh` で読み込む
- **Obsidian Vim**
  - 編集画面は Obsidian 標準の Vim モードと [`obsidian/.obsidian.vimrc`](obsidian/.obsidian.vimrc)
  - 閲覧画面と Hearth Home のスクロール、タブ、ペインは [`obsidian/reading-vim`](obsidian/reading-vim)
  - 文字の削除や挿入は閲覧画面には無い

---

## 🚀 One-line Installation

ターミナルを開き、以下のコマンドを貼り付けるだけでセットアップが完了します：

```bash
curl -fsSL https://raw.githubusercontent.com/yukurust/keybind2me/main/install.sh | bash
```

### インストーラが行う処理
1. `~/repos/github/keybind2me` に本リポジトリを clone（または最新化）
2. `~/.aerospace.toml` および `~/.config/wezterm/` にシンボリックリンクを作成
3. `hud.swift` / `cheatsheet.swift` をネイティブコンパイルして `~/.config/aerospace/` に配置し、チートシートをログイン時起動の LaunchAgent に登録
4. `JankyBorders` (`borders`) をインストール（Homebrew 失敗時はソースから自動ビルド）
5. AeroSpace の設定を即時リロードし、`borders` を起動
6. `vimium/key-mappings` を `~/.config/aerospace/vimium-key-mappings` にリンクし、Zen が終了していれば Vimium に書き込む
7. `obsidian/apply.sh` で各保管庫へ Vim 設定を反映し、入力ソース切替コマンドを `~/.config/keybind2me/input-source` に置く
8. Homerow をインストールし、[`homerow/com.superultra.Homerow.plist`](homerow/com.superultra.Homerow.plist) を設定へ読み込む

---

## 🛠️ 使い方・運用Tips

### 1. 注目ウィンドウの強調（JankyBorders & マウス追従）
- **枠線表示**: AeroSpace 起動時に `after-startup-command` 経由で自動起動します。手動で起動/停止・色を変更したい場合は以下を実行します：
  ```bash
  # 手動起動（例: アクティブ枠をシアン、非アクティブを非表示、太さ 4.0）
  nohup borders active_color=0xff59c7fa inactive_color=0x00000000 width=4.0 hidpi=on >/dev/null 2>&1 &

  # 停止したい場合
  killall borders
  ```
  色や太さを永続変更したい場合は [`aerospace/aerospace.toml`](aerospace/aerospace.toml) の `after-startup-command` を編集して `aerospace reload-config`（および `killall borders` 後に再起動）してください。
- **マウス追従**: `Option + H/J/K/L` などでフォーカスを移動すると、マウスカーソルが自動で移動先ウィンドウの中央（`move-mouse window-lazy-center`）へ追従します。

### 2. チートシートウィジェットの起動・終了
Dock の左右に、同じガラス枠でキーバインド一覧を表示します。左が AeroSpace / WezTerm、右が Vimium です。ログイン時に launchd が `~/.config/aerospace/cheatsheet` を起動します。定義は [`cheatsheet/com.yukurust.keybind2me.cheatsheet.plist`](cheatsheet/com.yukurust.keybind2me.cheatsheet.plist) で、インストール先は `~/Library/LaunchAgents/` です。

```bash
# 今すぐ起動
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.yukurust.keybind2me.cheatsheet.plist

# 終了（次のログインまでは起動しない）
launchctl bootout gui/$(id -u)/com.yukurust.keybind2me.cheatsheet
```
落ちたときは launchd が起動し直します。`killall cheatsheet` だとすぐ戻り、止まったままにはなりません。Dock のアイコン数やサイズ変更、`システム設定 > 外観 > Liquid Glass` の透明度変更に自動で追従します。右側の文言は `vimium/key-mappings` 先頭の `sheet:` 行です。

### 3. Vimium のキーを変える
[`vimium/key-mappings`](vimium/key-mappings) を編集します。`unmapAll` より下に書いた割り当てだけが有効です。反映するには Zen を終了してから次を実行します。

```bash
vimium/apply.sh
```

### 4. Obsidian の Vim を変える
[`obsidian/.obsidian.vimrc`](obsidian/.obsidian.vimrc) または [`obsidian/reading-vim/main.js`](obsidian/reading-vim/main.js) を編集してから次を実行し、Obsidian を再起動します。標準の Vim モードと Vimrc Support がオンである必要があります。

```bash
obsidian/apply.sh
```

基準は Vim / Neovim の初期キーです。編集画面では `jj` でインサートモードを抜け、閲覧画面では `i` で編集画面（インサートモード）に入れます。閲覧画面・Hearth Home・PDF タブでは `hjkl` や `Ctrl-d` / `Ctrl-u` でのスクロール、`gt` / `gT` でのタブ移動、`Space t` / `Space q` / `Space Q` でのタブ開閉、`Ctrl-o` / `Ctrl-i` での履歴移動が使えます。ペイン移動は閲覧画面、編集画面、Hearth Home、PDF、Terminal のいずれでも `Ctrl-q` のあとの `hjkl` で行い、起動時やタブ切り替え時にはコンテンツへ自動でフォーカスを移します。詳しい一覧は [`obsidian/README.md`](obsidian/README.md) を参照してください。

---

## ⌨️ AeroSpace Keybindings

| キーバインド | 動作 |
| :--- | :--- |
| `Option + D` | **Development** へ移動 (Cursor, Antigravity, WezTerm, Linear, Orca) |
| `Option + B` | **Browser** へ移動 (Zen, Spotify, Google Chrome, Safari) |
| `Option + N` | **Note** へ移動 (Obsidian, Apple Notes) |
| `Option + C` | **Chat** へ移動 (Discord, LINE, Slack) |
| `Option + A` | **AI** へ移動 (ChatGPT, Muse, Grok Bot, Gemini) |
| `Option + O` | **Other** へ移動 (Bambu Studio, NordPass, NordVPN など未分類アプリ) |
| `Option + Shift + [D/B/N/C/A/O]` | フォーカス中のウィンドウを指定ワークスペースへ送る |
| `Option + H / J / K / L` | フォーカスを 左 / 下 / 上 / 右 へ移動 (Vim キーバインド) |
| `Option + Shift + H / J / K / L` | ウィンドウ位置を 左 / 下 / 上 / 右 へ入れ替え |
| `Option + - / ;` | フォーカス中のウィンドウを 縮小 / 拡大 |
| `Option + Shift + -` | ワークスペース内のウィンドウサイズを等倍に戻す |
| `Option + F` | タイル ⇄ フローティング 切り替え |
| `Option + Shift + Z` | タイル ⇄ 横アコーディオン 切り替え |
| `Option + Z` | フルスクリーン切り替え |

## Homerow

AeroSpace で選んだ前面ウィンドウの中を操作します。`WezTerm` は `disabled-bundle-paths` で対象外にしており、Zen のページ内は Vimium を使います。

| キー | 動作 |
| :--- | :--- |
| `Control + F` | ボタンに文字を付けてクリック（Click Mode） |
| `Command + Shift + Space` | 検索付きでクリック（Search Mode） |
| `Control + J` | スクロール（Scroll Mode）。`j` / `k`、`d` / `u`、`gg` / `G`（選択後に自動終了） |
| `Esc` | 終了 |

設定を変えたあとは `homerow/apply.sh` を実行します（Homerow 3 の `KeyboardShortcuts_*` と旧ショートカットキーの両方を反映します）。初回起動時に、システム設定の「プライバシーとセキュリティ > アクセシビリティ」で Homerow を許可します。

---

## そのほかのアプリ

- **Nodi** — 頭の向きだけで macOS のカーソルを動かすアプリ（カメラとアクセシビリティだけで即使える一般向け配布版あり）。詳しくは [`nodi/README.md`](nodi/README.md) を参照してください。
- **KeyLens** — 物理キーボードの打鍵やレイヤーを画面上に表示するメニューバー常駐アプリ。詳しくは [`keylens/README.md`](keylens/README.md) を参照してください。

---

## 📁 Repository Structure

```
keybind2me/
├── aerospace/
│   ├── aerospace.toml   # AeroSpace 設定ファイル（JankyBorders・マウス追従含む）
│   └── hud.swift        # ノッチ HUD (Swift ソースコード)
├── cheatsheet/
│   └── cheatsheet.swift # Dock 左右の Liquid Glass チートシート (Swift ソースコード)
├── vimium/
│   ├── key-mappings    # Vimium のキー割り当てと、右側チートシートの文言
│   └── apply.sh        # Zen 終了時に key-mappings を Vimium へ書き込む
├── obsidian/
│   ├── README.md        # Obsidian Vim 操作仕様
│   ├── .obsidian.vimrc  # 編集画面の追加割り当て
│   ├── reading-vim/     # 閲覧画面・Hearth Home・PDF の操作とペイン移動
│   └── apply.sh         # 保管庫へ vimrc と閲覧用プラグインをリンクする
├── homerow/
│   ├── com.superultra.Homerow.plist # クリック、スクロール、ラベルの大きさ
│   └── apply.sh        # 上の設定を Homerow へ読み込む
├── wezterm/
│   ├── wezterm.lua      # WezTerm メイン設定
│   └── keybinds.lua     # WezTerm キーバインド設定
├── install.sh           # ワンライナー用セットアップスクリプト
└── README.md
```
