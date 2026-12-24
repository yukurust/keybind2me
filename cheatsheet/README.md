# Keybind2me

Finder の「アプリケーション」か Raycast で「Keybind2me」を開きます。ターミナルからは `open /Applications/Keybind2me.app` で開けます。

- アプリ名、キー、操作名で検索できます。たとえば `ktns ペイン` と入力すると、WezTerm のペイン移動やサイズ変更を絞り込めます。
- ↑ と ↓ で選択を移し、⌘F で検索欄に戻ります。ショートカットを実行する機能はありません。
- Esc、⌘W、またはアプリをもう一度開く操作で検索画面が閉じます。Dock の左には AeroSpace と WezTerm、右には Vimium の一覧が残ります。⌘Q で両方の一覧も含めて終了します。
- ログイン時の起動は既定でオフです。変更するには右上の歯車から「ログイン時に起動する」か「ログイン時の起動を解除」を選びます。

## 単体でビルドする

macOS 14 以降と macOS 26 以降の SDK が必要です。リポジトリのルートで `./cheatsheet/build.sh` を実行すると、ビルド、ad-hoc 署名、署名の検証、テストを順に実行します。生成した `cheatsheet/build/Keybind2me.app` を「アプリケーション」に移動します。

旧版を使っている場合は、先に実行ファイル、設定、旧版の LaunchAgent をバックアップしてください。旧版の自動起動とプロセスを停止してから移行します。全体の `install.sh` は旧版を検出するとチートシートの導入をスキップします。従来の呼び出しを残すには `~/.config/aerospace/cheatsheet` を次の実行可能なスクリプトに置き換えます。

```sh
#!/bin/sh
exec /usr/bin/open /Applications/Keybind2me.app
```

## 表示内容と権限

AeroSpace と WezTerm の移動キーは大西配列の k/t/n/s（左・下・上・右）です。起動時に `~/.aerospace.toml` で `alt-h = 'focus left'` を検出すると、両方とも h/j/k/l を表示します。WezTerm の設定は直接読みません。

Vimium は `KEYBIND2ME_VIMIUM`、`~/.config/aerospace/vimium-key-mappings`、`~/repos/github/keybind2me/vimium/key-mappings` の順に探します。最初に見つかったファイルの `# sheet:` と `# キー | 説明` を読み、変更を約 1.5 秒ごとに確認します。読み取れない場合は内蔵の一覧を表示します。

検索にはアクセシビリティの許可は不要です。Dock の実寸を読み取れないときは左右とも幅 380pt になります。実寸に合わせるには「システム設定」→「プライバシーとセキュリティ」→「アクセシビリティ」で Keybind2me を許可してください。再ビルドで署名が変わると再許可が必要になる場合があります。
