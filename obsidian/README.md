# Obsidian Vim キーバインド仕様

Obsidian 内の操作を Vim 基準に揃えるための設定とプラグインです。編集画面は Obsidian 標準の Vim モードと [`.obsidian.vimrc`](.obsidian.vimrc)、閲覧画面・Hearth Home・PDF・Terminal などの画面は [`reading-vim`](reading-vim/main.js) が担当します。

## モードと切り替え

| 操作 | キー | 説明 |
| :--- | :--- | :--- |
| インサート → ノーマル | `jj` | 編集画面のインサートモードを抜ける。英字は `imap jj <Esc>`。かなの変換中は物理キー `KeyJ` が2回で抜け、未確定の文字は残さない |
| ノーマル / ビジュアル | 入力ソース ABC | `com.apple.keylayout.ABC` にする。キーは IME を通さない |
| インサート / リプレース | 直前のかな | 切り替える直前の非 ASCII 入力ソースに戻す。Apple 日本語と Google 日本語は決め打ちしない |
| 閲覧 → 編集（インサート） | `i` | 閲覧画面から編集画面へ切り替え、そのままインサートモードに入る |
| 編集 ⇄ 閲覧 | `Command + E` | Live Preview（編集）と Reading view（閲覧）を切り替える |
| 編集 ⇄ ソースモード | `Command + Shift + E` | Live Preview とソースモードを切り替える |

## 閲覧画面・Hearth Home・PDF での操作

Markdown の閲覧画面、Hearth Home、PDF 閲覧タブでは [`reading-vim`](reading-vim/main.js) により次のキーが有効になります（長押しによる連続スクロールにも対応）。

| キー | 動作 |
| :--- | :--- |
| `h` / `j` / `k` / `l` | 左 / 下 / 上 / 右へスクロール（64px 単位） |
| `Ctrl-d` / `Ctrl-u` | 半ページ下 / 上へスクロール |
| `Ctrl-f` / `Ctrl-b` | 1ページ下 / 上へスクロール |
| `gg` / `G` | 先頭 / 末尾へ移動 |
| `gt` / `gT` | 次のタブ / 前のタブへ移動 |
| `Ctrl-o` / `Ctrl-i` | 履歴を戻る / 進む |
| `Space Space` | クイックスイッチャーを開く |
| `Space /` | 保管庫全体を検索 |
| `Space t` | 新しいタブを開く |
| `Space q` | 現在のタブを閉じる |
| `Space Q` | 閉じたタブを開き直す |

## ペイン移動・サイズ変更とフォーカス制御

| キー / タイミング | 動作 |
| :--- | :--- |
| `Ctrl-q` のあと `h` / `j` / `k` / `l` | 左 / 下 / 上 / 右のペインへ移動（モーダル内を除く全画面で有効） |
| `Ctrl-q` のあと `s` | ペインサイズ変更モード（`resize_pane`）に入る |
| `resize_pane` 中の `h` / `j` / `k` / `l` | 境界を左 / 下 / 上 / 右へ動かしてペインサイズを調整 |
| `resize_pane` 中の `Enter` / `Esc` / `q` / `Ctrl-c` | サイズ変更モードを終了する |
| タブ・ペイン切り替え時 | 移動先のリーフ内コンテンツ（Terminal の入力欄やエディタ等）へ自動でフォーカスを移す |
| Obsidian 起動時 | メイン領域のアクティブなタブへ自動でフォーカスを当てる |

## モード表示（画面右端）

画面右上に現在のモードを表示します。

- `Ctrl-q` 待機中: `⌃Q COMMAND`（`#59c7fa`）
- サイズ変更モード中: `MODE: resize_pane`（`#ae8b2d`）
- 通常時: `READING` / `NORMAL` / `INSERT` / `VISUAL` / `PDF` / `HOME` / `TERMINAL` などの現在モードを表示

## 編集画面（`.obsidian.vimrc`）の追加割り当て

編集画面のノーマルモード・インサートモードでは、Vim / Neovim の初期キーに加えて次の割り当てが入っています。

- `imap jj <Esc>`: 英字入力の `jj` でインサートモードを抜ける。かなの変換中はプラグインが `event.code` の `KeyJ` を見る
- ノーマルとビジュアルでは入力ソースを ABC にし、インサートとリプレースでは直前の非 ASCII 入力ソースに戻す。切替は Obsidian のプロセスに読み込む `~/.config/keybind2me/input-source.node`。同じ操作のコマンドは `~/.config/keybind2me/input-source`
- ノーマルとビジュアルの間にかなへ戻っても、Vim のキーは効く。`keyCode` 229 のキーが来たら、`event.code` から本来のキー（`KeyI` → `i` など。US 配列の物理キー位置が前提）を求めて、同じ要素へ合成の `keydown` を送る。合成イベントには印を付け、プラグイン側では二重に処理しない。IME が未確定文字を残したときは、コマンドの結果を基準に戻す。そのうえで ABC への切替も試みる（切替は最適化で、効かなくても操作できる）。現在の入力ソースは Obsidian 内の値が古いままになることがあるため、`input-source current` を別プロセスで呼んで毎回読み直す。入力ソースの変更通知、フォーカス移動でも ABC に揃える。判断の根拠は `~/.config/keybind2me/ime-trace.log` の `resync` / `synth` / `watch changed` 行に残る
- `noremap Y y$`: `Y` でカーソル位置から行末までヤンクする（行全体は `yy`）
- `set clipboard=unnamed`: ヤンクと貼り付けをシステムクリップボードと共有する
- `Space` リーダー系（`Space Space`, `Space /`, `Space t`, `Space q`, `Space Q`）、`gt` / `gT`、`<C-q>` + `hjkl`

## フォーカスの維持

`reading-vim` はフォーカスが `document.body` に落ちたままにならないよう、アクティブリーフへ戻します（判断は [`focus-guard.js`](reading-vim/focus-guard.js)、テストは `node obsidian/reading-vim/focus-guard.test.js`）。リーフを閉じたあと、ペインの余白をクリックしたあと、ウィンドウに戻ったときなどに、`focusout`・`layout-change`・`active-leaf-change`・ウィンドウの `focus` を契機に確かめます。

- 戻し先は、Markdown のソース / Live Preview ならエディタ、プレビューなら `.markdown-reading-view`、ターミナルなら `.xterm-helper-textarea`、それ以外（キャンバス・グラフ・PDF・画像・空リーフ）は `tabindex="-1"` を付けたビューのコンテナです。
- `<C-q>` + `hjkl` はフォーカスが body にあってもアクティブリーフを基準に隣へ移り、移動先で同じ方法でフォーカスを載せます。
- モーダル・設定・コマンドパレット・プロンプト・メニューの表示中、入力欄に載っているとき、IME 変換中、ポップアウト、ウィンドウが非アクティブなとき、マウスのボタンを押している間は何もしません。
- 判断の記録は `~/.config/keybind2me/focus-trace.log` の `refocus why=... from=... to=... leaf=...` と `skip why=... reason=...` 行に残ります。

## 反映方法

`obsidian/apply.sh` を実行したあと、Obsidian を再起動します。正本は keybind2me の `obsidian/` です。保管庫に実ファイルがある場合も、その内容を正本で更新します。まだ無い場合はシンボリックリンクを作ります。`apply.sh` は `obsidian/input-source.c` をコンパイルし、コマンドを `~/.config/keybind2me/input-source` に、Obsidian が読むモジュールを `~/.config/keybind2me/input-source.node` に置きます。
