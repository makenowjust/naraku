# オプション

このファイルはマッチングの設定を切り替える構文を説明します。
フラグ、インラインのフラグ、スイッチ `(*名前)`、`x` フラグの空白とコメントです。

## フラグ

| フラグ | 意味 |
|---|---|
| `i` | 大文字・小文字を区別しない ([大文字・小文字を区別しないマッチ](./case-folding.md)) |
| `m` | `.` が改行にもマッチする ([文字](./characters.md#ドット)) |
| `x` | パターンの空白とコメントを無視する (下の[空白とコメント](#空白とコメント)) |
| `a` | 文字タイプ、単語の境界、POSIXブラケットを、ASCIIの文字に限る ([文字クラス](./classes.md)) |
| `u` | 文字タイプ、単語の境界、POSIXブラケットに、ASCIIの外の文字も含める |
| `d` | 文字タイプ、単語の境界、POSIXブラケットを、デフォルトに戻す |

`i`、`m`、`x` は、Rubyの正規表現リテラルのフラグ (`/.../i`) としても書けます。
ほかのフラグはインラインのフラグとしてだけ書けます。
Rubyの正規表現リテラルの `/.../u` などはエンコーディングのフラグで、インラインのフラグ `u` とは別のものです ([エンコーディング](./encoding.md#パターンのエンコーディング))。
`a`、`u`、`d` はどれか1つを選ぶもので、同じ場所に並べると、最後のものが効きます。

> **テストケース**: `option_char_types`
>
> * `/(?a)\w/ =~ "é"` => NO MATCH
> * `/(?u)\w/ =~ "é"` => MATCH `[(0, 2)]`
> * `/(?d)\w/ =~ "é"` => NO MATCH
> * `/(?a)[[:alpha:]]/ =~ "é"` => NO MATCH
> * `/(?au)\w/ =~ "é"` => MATCH `[(0, 2)]`
> * `/(?ua)\w/ =~ "é"` => NO MATCH

## インラインのフラグ

`(?フラグ-フラグ)` は、そのあとからそれを囲むグループ (なければパターン) の終わりまで、`-` の前のフラグを入れ、後ろのフラグを切ります。
`(?フラグ-フラグ:X)` は `X` の中だけでフラグを切り替えます。

`(?フラグ)` による切り替えは、選択の `|` をまたいで効きます。
`a(?i)b|c` は `a(?i:b|c)` と同じです。

`-` のあとには `i`、`m`、`x` だけを書けます。
ほかのフラグを切ろうとすると、エラー `NON_BOOLEAN_GROUP_OPTION` です。
フラグでない文字はエラー `UNDEFINED_GROUP_OPTION` です。

> **テストケース**: `option_inline`
>
> * `/(?i)a/ =~ "A"` => MATCH `[(0, 1)]`
> * `/(?i:a)b/ =~ "Ab"` => MATCH `[(0, 2)]`
> * `/(?i:a)b/ =~ "AB"` => NO MATCH
> * `/a(?i)b/ =~ "aB"` => MATCH `[(0, 2)]`
> * `/(?i)a(?-i)b/ =~ "AB"` => NO MATCH
> * `/(?i)a(?-i:b)/ =~ "Ab"` => MATCH `[(0, 2)]`
> * `/(?:(?i)a)b/ =~ "AB"` => NO MATCH
> * `/a(?i)b|c/ =~ "aC"` => MATCH `[(0, 2)]`
> * `/a(?i)b|c/ =~ "C"` => NO MATCH
> * `/(?i-i)a/ =~ "A"` => NO MATCH
> * `/(?m)./ =~ "\n"` => MATCH `[(0, 1)]`
> * `/(?-a)a/ =~ "a"` => ERROR `NON_BOOLEAN_GROUP_OPTION`
> * `/(?z)a/ =~ "a"` => ERROR `UNDEFINED_GROUP_OPTION`

## スイッチ

`(*名前)` は機能を切り替えるスイッチです。
デフォルトに戻すのは `(*名前=off)` です。
値を選ぶスイッチは `(*名前=値)` と書きます。

| スイッチ | 機能 |
|---|---|
| `(*class_sets)` | 文字クラスを文字と文字の列の集合として扱う ([文字クラス](./classes.md#文字の列を含む集合-class_sets)) |
| `(*unicode_consistent)` | Unicodeでないエンコーディングで、Unicodeへの対応から作ったcharsetを使う ([エンコーディング](./encoding.md)) |
| `(*strict_escapes)` | 英数字の未知のエスケープをエラーにする ([文字](./characters.md#未知のエスケープ)) |
| `(*grapheme_cluster_boundaries)` | `\y` を書記素クラスタの境界に、`\Y` を境界でない位置にマッチさせる ([アサーション](./assertions.md#書記素クラスタの境界)) |
| `(*strict_assertion_quantifiers)` | アンカーと先読み・後読みに付けた量指定子をエラーにする ([繰り返し](./quantifiers.md#繰り返せないもの)) |
| `(*character_names)` | `\N{名前}` を文字の名前で文字を表すものとして読む ([文字](./characters.md#文字の名前)) |
| `(*possessive_intervals)` | 区間 (`{n,m}` の形) のあとの `+` を所有的の印として読む ([繰り返し](./quantifiers.md#量指定子)) |
| `(*case_fold=値)` | `i` のcase foldingの種類を選ぶ。`full` (完全。デフォルト) か `simple` (単純) ([大文字・小文字を区別しないマッチ](./case-folding.md#case-folding)) |
| `(*case_fold_locale=値)` | `i` のcase foldingのロケールを選ぶ。`none` (デフォルト)、`tr`、`az`、`lt`、`ascii` のどれか ([大文字・小文字を区別しないマッチ](./case-folding.md#case-folding)) |

スイッチはパターンの先頭とグループの先頭にだけ書けます。
スイッチが効く範囲は、そのパターンかグループの全体です。
スイッチは続けて並べられます (`(*class_sets)(*strict_escapes)`)。
選択の枝の先頭、グループの途中、インラインのフラグ `(?i)` の後ろに書くと、エラー `MISPLACED_SWITCH` です。
`x` フラグのもとでは、先頭の空白とコメントを飛ばした位置も先頭です。
`(` と `*` の間に空白を挟んだ `( *名前)` は、`x` フラグのもとでもスイッチにならず、`(` の直後の `*` が繰り返すものがないので、エラー `NOTHING_TO_REPEAT` です。
ない名前はエラー `UNDEFINED_SWITCH` です。
スイッチの値が正しくないとき (`(*class_sets=on)`、値のない `(*case_fold)` など) は、エラー `INVALID_SWITCH_VALUE` です。

部分式の呼び出しで読むグループには、グループを書いた位置のスイッチが効きます。

> **テストケース**: `switch_position`
>
> * `/(*class_sets)(?i)a/ =~ "A"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/a(?:(*class_sets)b|c)/ =~ "ac"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets=off)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/ (*class_sets)a/x =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?i)(*class_sets)a/ =~ "A"` => ERROR `MISPLACED_SWITCH`
> * `/a(*class_sets)b/ =~ "ab"` => ERROR `MISPLACED_SWITCH`
> * `/a(?:b|(*class_sets)c)/ =~ "ac"` => ERROR `MISPLACED_SWITCH`
> * `/(*nope)a/ =~ "a"` => ERROR `UNDEFINED_SWITCH`
> * `/( *class_sets)a/x =~ "a"` => ERROR `NOTHING_TO_REPEAT`
>
> スイッチはNarakuの拡張です ([`switches`](./naraku_extensions/switches.md))。

> **テストケース**: `switch_scope`
>
> * `/(?:(*class_sets)[\p{RGI_Emoji}])|[a]/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?:(*class_sets)a)|[\p{RGI_Emoji}]/ =~ "a"` => ERROR `CLASS_SETS_REQUIRED`
>
> 2つ目はスイッチがグループの中にだけ効くので、外の文字列のプロパティはエラーです。

## 空白とコメント

`x` フラグのもとでは、パターンの空白 (空白、`\t`、`\n`、`\v`、`\f`、`\r`) を無視し、`#` から行の終わりまでをコメントとして無視します。
文字クラスの中の空白と `#` は無視しません。
空白は `\ ` とエスケープすれば読めます。

`(?#...)` は `x` フラグによらずコメントです。
`)` で終わり、入れ子にはなりません。

> **テストケース**: `option_extended`
>
> * `/a b/x =~ "ab"` => MATCH `[(0, 2)]`
> * `/a\ b/x =~ "a b"` => MATCH `[(0, 3)]`
> * `/a#c/x =~ "a"` => MATCH `[(0, 1)]`
> * `/a[ b]/x =~ "a "` => MATCH `[(0, 2)]`
> * `/(?x:a b)c/ =~ "abc"` => MATCH `[(0, 3)]`
> * `/(?x)a b(?-x) c/ =~ "ab c"` => MATCH `[(0, 4)]`
> * `/a(?#x)b/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/(?#a/ =~ "a"` => ERROR `UNTERMINATED_GROUP`
