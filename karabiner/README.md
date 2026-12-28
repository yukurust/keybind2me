# 内蔵キーボードだけで大西配列を使う

Karabiner-Elements 17.0.0 の「Complex Modifications」で切り替えられます。[大西配列の公式設定](https://o24.works/layout/karabiner.json)の25キーに加え、内蔵 JIS の `_` を Cornix と同じ位置の `/` に割り当てます。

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

仮想キーボードが ANSI で英字入力が ABC のとき、記号は次のように入力できます。数字列のハイフンでも引き続き `/` と `?` を入力できます。

| 内蔵 JIS の刻印 | R | T | G | B | `:` | `_`（ろ） |
| --- | --- | --- | --- | --- | --- | --- |
| 通常 | `,` | `.` | `-` | `;` | `'` | `/` |
| Shift | `<` | `>` | `_` | `:` | `"` | `?` |

## ホーム段で移動する

内蔵キーボードの刻印で H・J・K・L が、大西配列の K・T・N・S（左・下・上・右）に対応します。次の操作は各アプリに K・T・N・S の移動設定がある場合に使えます。

| 操作 | 内蔵キーボードで押すキー |
| --- | --- |
| AeroSpace でフォーカスを移す | Option ＋ H・J・K・L のいずれか |
| AeroSpace でウィンドウを動かす | Option ＋ Shift ＋ H・J・K・L のいずれか |
| WezTerm でペインを移る | Control ＋ Q を離してから H・J・K・L のいずれか |
| Neovim のノーマルモードでカーソルを動かす | H・J・K・L のいずれか |

Command を押さずに Option と組み合わせると、変換するのはこの4キーだけです。左 Command を Option に割り当てている場合は左 Command でも操作できます。Control だけを添える場合は従来の位置を使います。Neovim の分割移動は Control ＋ 刻印の K・T・N・S です。

外付けキーボードと `cornix_layer` が 1 または 2 の間は変換しません。既存の Space 長押しでは H・J・K・L が矢印キーになります。

## 大西配列でショートカットを使う

英数を左 Command に割り当てている場合は、英数を押しながら次のキーを押します。物理左 Command は従来どおり Option、右 Command は短押しで Enter、長押しで数字・記号です。

| 内蔵 JIS で押すキー | アプリに届くキー |
| --- | --- |
| 英数 ＋ L | ⌘S |
| 英数 ＋ Shift ＋ J | ⌘⇧T |
| 英数 ＋ 物理左 Command ＋ D | ⌘⌥A |
| 英数 ＋ R | ⌘, |
| 英数 ＋ `_`（ろ） | ⌘/ |
| 英数 ＋ C | ⌘C（位置は同じ） |

Command と一緒に押した Shift、Option、Control などもそのまま届きます。英数を先に押してから D＋F や J＋K を押すと、IME 切り替えの対象外になり、それぞれ A と O、T と N の位置でショートカットが働きます。

旧版から更新するときは、手順1の `cp -n` を `cp -i` に変えて上書きします。ファイルを更新しても、追加済みのルールは変わりません。旧ルールをオフにして、手順2と3で「⌘対応」と表示されるルールを追加してください。スイッチを切ると、通常入力とショートカットが一緒に元の配列に戻ります。

配列を編集したら、リポジトリのルートで `python3 karabiner/test_onishi.py` を実行すると、左右の Command 用の割り当てを通常入力の26件と照合できます。

## 右 Command を押しながら数字を入力する

既存のレイヤー切り替えルールが右 Command を押している間に `cornix_layer` を 1 にする環境で使えます。大西配列とは別のルールです。

```sh
cp -n karabiner/jis-layer1.json ~/.config/karabiner/assets/complex_modifications/
```

「Complex Modifications」で旧 Layer 1 をオフにしてから「Add predefined rule」で「内蔵 JIS キーボードの数字レイヤー」を追加します。レイヤー切り替えルールはオンのままにしてください。割り当ては Layer 1 の「Edit」で変更できます。

| 内蔵 JIS の刻印（左から） | 右 Command を押している間 |
| --- | --- |
| `-` `^` `¥` | `7` `8` `9` |
| `P` `@` `[` | `4` `5` `6` |
| `;` `:` `]` | `1` `2` `3` |
| `.` `/` `_` | `0` `,` `.` |

最下段の `/` と `_` はそれぞれ半角カンマと半角ピリオドのキーを送ります。Return 左の `]` は `non_us_pound` と `backslash` のどちらのキーコードでも 3 になります。

## 右 Command を押しながら記号を入力する

Cornix で Enter を長押ししたときと同じ位置です。次の記号に Shift は不要です。

| 内蔵 JIS の刻印（左から） | 入力する記号 |
| --- | --- |
| W E R T | `@` `#` `<` `>` |
| A S D F G | `^` `&` `*` `!` `_` |
| V B | `?` `:` |
| U I | `{` `}` |
| J K | `[` `]` |
| M `,` | `(` `)` |

右 Command と U・J の組み合わせは、旧版の `/`・`-` から `{`・`[` に変わりました。Y・H・N では引き続き `*`・`+`・`=` を入力できます。

旧版を更新する場合は、両方のコピーコマンドで `cp -n` を `cp -i` に変えてファイルを上書きします。GUI で旧ルールをオフにして、大西配列と「数字・Cornix記号」の両方を再追加してください。大西配列は同時押しより下に置きます。
