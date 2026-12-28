# 内蔵キーボードだけで大西配列を使う

Karabiner-Elements 17.0.0 の「Complex Modifications」で切り替えられます。[大西配列の公式設定](https://o24.works/layout/karabiner.json)と同じ25キーを変更します。

1. リポジトリのルートで次のコマンドを実行します。既存のファイルは上書きしません。

   ```sh
   mkdir -p ~/.config/karabiner/assets/complex_modifications
   cp -n karabiner/onishi.json ~/.config/karabiner/assets/complex_modifications/
   ```

2. 「Complex Modifications」→「Add predefined rule」で「大西配列 (Onishi)」を探し、「Enable」を押します。
3. 「内蔵キーボードのみ: 大西配列」の行をドラッグし、レイヤーや D+F・J+K の同時押しより下に置きます。再追加したときも順序を確認してください。

一時的に元の配列に戻すには、この行のスイッチをオフにします。削除した場合は手順2から再追加できます。

## キーの位置

```text
Q W E R T   Y U I O P     →   Q L U , .   F W R Y P
A S D F G   H J K L ;     →   E I A O -   K T N S H
Z X C V B   N M , . /     →   Z X C V ;   G D M J B
```

数字列のハイフンはスラッシュになります。Shift と Caps Lock は変換後のキーに引き継ぎます。仮想キーボードが ANSI の場合、Shift と R・T・G・B・ハイフンの組み合わせで順に `<`、`>`、`_`、`:`、`?` が入ります。

Command・Option・Control を併用するときは、Shift を加えても従来のキー位置でショートカットを使えます。既存の `cornix_layer` が 1 または 2 の間は変換しません。外付けキーボードも対象外です。

## 右 Command を押しながら数字を入力する

既存のレイヤー切り替えルールが右 Command を押している間に `cornix_layer` を 1 にする環境で使えます。大西配列とは別のルールです。

```sh
cp -n karabiner/jis-layer1.json ~/.config/karabiner/assets/complex_modifications/
```

「Complex Modifications」で旧 Layer 1 をオフにしてから「Add predefined rule」で「内蔵 JIS キーボードの数字レイヤー」を追加します。レイヤー切り替えルールはオンのままにしてください。割り当ては Layer 1 の「Edit」で変更できます。

| 内蔵 JIS の刻印（左から） | 右 Command を押している間 |
| --- | --- |
| `-` `^` `¥` | `/` `=` Backspace |
| `P` `@` `[` | `7` `8` `9` |
| `;` `:` `]` | `4` `5` `6` |
| `,` `.` `/` `_` | `0` `1` `2` `3` |

数字段の ¥ は Backspace、Return 左の ] は 6 です。JIS の ] に対応するキーコードは `non_us_pound` と `backslash` の両方を受け付けます。Y・U・H・J・N でも引き続き `*`、`/`、`+`、`-`、`=` を入力できます。
