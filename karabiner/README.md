# 内蔵 JIS キーボードで大西配列を使う

Karabiner-Elements 17.0.0 の「Simple Modifications」で「Apple Internal Keyboard / Trackpad」を選ぶと、キーごとに割り当てを編集できます。「For all devices」は外付けの Cornix にも適用されるので、ここでは使いません。

## GUI で設定する

1. 既存の設定を残すには、まず「Profiles」で使用中のプロファイルを複製し、複製した方を選びます。「Complex Modifications」で旧「大西配列 (Onishi)」、旧 Layer 1・2、旧 D+F・J+K をオフにします。既存の「レイヤー切替 & Tab/Ctrl (Cornix互換)」はそのまま使えます。
2. 「Simple Modifications」で内蔵キーボードを選び、「Add item」で下表の各キーを左から順に1組ずつ登録します。登録済みの行はその場で編集します。[jis-simple.json](jis-simple.json) は入力例で、Complex Modifications に追加するファイルではありません。
3. 下のコマンドで条件付きのルールをコピーします。旧版のファイルを残したい場合は、上書きの前に別の場所へ保存してください。

   ```sh
   mkdir -p ~/.config/karabiner/assets/complex_modifications
   cp -i karabiner/jis-layer1.json karabiner/jis-controls.json ~/.config/karabiner/assets/complex_modifications/
   ```

4. 「Complex Modifications」→「Add predefined rule」で「Simple 用」を探し、次の順に並べます。Layer 1、Layer 2、レイヤー切替 & Tab/Ctrl、IME 同時押しの順です。レイヤー切替がすでにある場合は追加不要です。旧版の `onishi.json` が候補に残っていても、有効にすると二重に変換されます。
5. 「Virtual Keyboard」のキーボードタイプを ANSI にし、英字入力を ABC にして下の例を確認します。以前の配列に戻すときは元のプロファイルを選びます。

## Simple Modifications の28行

[大西配列の公式設定](https://o24.works/layout/karabiner.json)と同じ25キーと、従来の英数・かな・左 Command の3キーです。Q、P、Z、X、C、V は登録しません。

| From（物理キー） | To（同じ順） |
| --- | --- |
| W E R T | L U comma period |
| Y U I O | F W R Y |
| A S D F G | E I A O hyphen |
| H J K L semicolon | K T N S H |
| B N M comma period slash | semicolon G D M J B |
| hyphen（数字列の -） | slash |
| japanese_eisuu（英数） | left_command |
| japanese_kana（かな） | delete_or_backspace |
| left_command | left_option |

「ろ」には何も登録しません。数字列の `-` と「ろ」を両方とも `slash` にすると、後段の右 Command レイヤーで `7` と `.` を区別できなくなります。`/` と `?` は数字列の `-` と Shift ＋ `-` で入力します。この Mac の ABC 配列を macOS の UCKeyTranslate で調べたところ、ANSI で「ろ」に対応するキーコード 94 は通常も Shift 付きも0文字でした。実際の打鍵結果は未確認です。

## 修飾キーと同時押し

Simple Modifications は Complex Modifications より先に働きます。Shift、Command、Option、Control を押しても、キーの位置は通常入力と同じです。これまでの Option は一部のキーだけを変換し、Control は刻印どおりでした。

| 内蔵 JIS で押すキー | 届くキー |
| --- | --- |
| L、Shift ＋ L、英数 ＋ L | s、S、⌘S |
| 英数 ＋ Shift ＋ J | ⌘⇧T |
| 英数 ＋ 物理左 Command ＋ D | ⌘⌥A |
| 英数 ＋ R、英数 ＋ C | ⌘,、⌘C |
| 物理左 Command ＋ H / J / K / L | ⌥K / T / N / S（AeroSpace の左・下・上・右） |
| Control ＋ H / J / K / L | ⌃K / T / N / S |
| Space ＋ H / J / K / L | 左・下・上・右の矢印 |
| D ＋ F、J ＋ K（修飾キーなし） | 英数、かな |

内蔵の同時押しは変換後の A＋O、T＋N で判定します。外付けは従来どおり D＋F、J＋K です。右 Command は単独で短く押すと Enter、Space は単独で短く押すと空白、左 Control は単独で短く押すと Tab になります。

Simple の割り当てを変えたときは、レイヤーや同時押しでも使うキーなら「Complex Modifications」の「Edit」で入力側を新しい出力に合わせます。たとえば刻印の H は K に変わるので、Space ＋ H の左矢印は `from.key_code` が `k` です。レイヤーに指定のないキーでも Simple の置換は有効です。

## 右 Command を押しながら数字を入力する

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
