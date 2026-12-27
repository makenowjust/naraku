---
translation: ../../en/spec/flags-and-switches.md
translation_sha256: 1428f3acc0bf8e999b1c46334ab48dbb79e4b4a9abc71afd6e3ab6a33a004a6c
---
# フラグとスイッチ

このファイルはマッチングの設定を切り替える構文を説明します。
フラグ、インラインのフラグ、スイッチ `(*名前)`、資源の制限のスイッチ、実装の設定 `(**名前)`、`x` フラグの空白とコメントです。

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

> **テストケース**: `flag_char_types`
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
ほかのフラグを切ろうとすると、エラー `NON_BOOLEAN_INLINE_FLAG` です。
フラグでない文字はエラー `UNDEFINED_INLINE_FLAG` です。

> **テストケース**: `flag_inline`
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
> * `/(?-a)a/ =~ "a"` => ERROR `NON_BOOLEAN_INLINE_FLAG` (onigmo=ERROR `"undefined group option"`)
> * `/(?z)a/ =~ "a"` => ERROR `UNDEFINED_INLINE_FLAG` (onigmo=ERROR `"undefined group option"`)

## スイッチ

`(*名前)` は機能を切り替えるスイッチです。
デフォルトに戻すのは `(*名前=off)` です。
値を選ぶスイッチは `(*名前=値)` と書きます。

| スイッチ | 機能 |
|---|---|
| `(*class_sets)` | 文字クラスを文字と文字列の集合として扱う ([文字クラス](./classes.md#文字列を含む集合-class_sets)) |
| `(*string_escapes)` | 複数の文字を書いたエスケープを文字列として読み、文字クラスに文字列のitemを書けるようにする ([文字](./characters.md#unicodeのエスケープ)、[文字クラス](./classes.md#文字列のitem-string_escapes)) |
| `(*unicode_consistent)` | Unicodeでないエンコーディングで、Unicodeへの対応から作ったcharsetを使う ([エンコーディング](./encoding.md)) |
| `(*strict_escapes)` | 英数字の未知のエスケープをエラーにする ([文字](./characters.md#未知のエスケープ)) |
| `(*grapheme_cluster_boundaries)` | `\y` を書記素クラスタの境界に、`\Y` を境界でない位置にマッチさせる ([アサーション](./assertions.md#書記素クラスタの境界)) |
| `(*strict_assertion_quantifiers)` | アンカーと先読み・後読みに付けた量指定子をエラーにする ([繰り返し](./quantifiers.md#繰り返せないもの)) |
| `(*character_names)` | `\N{名前}` を文字の名前で文字を表すものとして読む ([文字](./characters.md#文字の名前)) |
| `(*possessive_intervals)` | 区間 (`{n,m}` の形) のあとの `+` をpossessiveの印として読む ([繰り返し](./quantifiers.md#量指定子)) |
| `(*strict_class_ranges)` | 文字クラスの入れ子のクラスのすぐあとの `-` を範囲の形として読み、エラーにする ([文字クラス](./classes.md#範囲と入れ子のクラス)) |
| `(*case_fold=値)` | `i` のcase foldingの種類を選ぶ。`full` (完全。デフォルト) か `simple` (単純) ([大文字・小文字を区別しないマッチ](./case-folding.md#case-folding)) |
| `(*case_fold_locale=値)` | `i` のcase foldingのロケールを選ぶ。`none` (デフォルト)、`tr`、`az`、`lt`、`ascii` のどれか ([大文字・小文字を区別しないマッチ](./case-folding.md#case-folding)) |

スイッチはパターンの先頭とグループの先頭にだけ書けます。
ただし、資源の制限のスイッチと実装の設定 `(**名前)` は、パターン全体の先頭にだけ書けます ([資源の制限のスイッチ](#資源の制限のスイッチ)、[実装の設定](#実装の設定))。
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
> * `/(?i)(*class_sets)a/ =~ "A"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/a(*class_sets)b/ =~ "ab"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/a(?:b|(*class_sets)c)/ =~ "ac"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*nope)a/ =~ "a"` => ERROR `UNDEFINED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/( *class_sets)a/x =~ "a"` => ERROR `NOTHING_TO_REPEAT` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> スイッチはNarakuの拡張です ([`switches`](./naraku_extensions/switches.md))。

> **テストケース**: `switch_scope`
>
> * `/(*string_escapes)(?:(*class_sets)[\p{RGI_Emoji}])|[a]/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(?:(*class_sets)a)|[\p{RGI_Emoji}]/ =~ "a"` => ERROR `CLASS_SETS_REQUIRED` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 2つ目は `(*class_sets)` がグループの中にだけ効くので、外の文字列のプロパティはエラーです。
> 先頭の `(*string_escapes)` はパターンの全体に効きます。

## 資源の制限のスイッチ

`(*名前=値)` の形で、資源の制限を下げるスイッチもあります。
名前は制限の名前です。
どのエンジンもこのスイッチに従います。

| スイッチ | 制限 |
|---|---|
| `(*max_interval_bound=値)` | 区間の数の上限 ([繰り返し](./quantifiers.md#区間の書き方)) |
| `(*max_parse_depth=値)` | グループと文字クラスの入れ子の深さの上限 |
| `(*timeout=値)` | マッチングの時間の上限 (秒) |

値はASCIIの10進数の数字だけで書きます。
符号、単位、区切りは書けません。
`(*timeout=値)` の値だけは `Regexp.timeout` と同じく小数でも書けます。
小数点のあとには9桁まで書けます (`(*timeout=0.5)`、`(*timeout=0.000000001)`)。
小数点の前とあとには、どちらも数字が要ります。

パターンを読むときとコンパイルするときの制限は、コンパイルのときの値から始めて、スイッチを書いた順に、それまでの値とスイッチの値の小さいほうにしたものです。
スイッチの値がそれまでの値より大きくてもエラーにはならず、制限はそれまでの値のままです。
パターンが制限を緩めることはありません。
資源の制限のスイッチのうち、マッチングで使うのは `(*timeout=値)` だけです。
マッチングのときの時間の上限があれば、スイッチの値より大きくても、その値を使います。
ないときはコンパイルのときに決めた値を使います。
時間の上限は1回の検索 ([検索](./matching.md#検索)) ごとに効きます。
連続するマッチ ([連続するマッチ](./matching.md#連続するマッチ)) を取り出すときは、繰り返すそれぞれの検索に同じ上限が効きます。
検索は時間の上限を超えたところで打ち切られ、エラー `MATCH_TIMEOUT` で終わります。
打ち切られた検索はマッチしないという結果にはなりません。
時間の上限を超えるかどうかは、マシンやエンジンの速さで変わります。
`(*timeout=値)` のほかのスイッチでは0も正しい値です (`(*max_parse_depth=0)` のパターンにはグループを書けません)。

資源の制限のスイッチはパターン全体の先頭のスイッチの並びにだけ書けます。
その並びでは機能のスイッチや実装の設定 ([実装の設定](#実装の設定)) とどの順にも混ぜられます。
パターン全体の先頭のスイッチの並びの外に書くと、エラー `MISPLACED_SWITCH` です。
同じ制限のスイッチを2回以上書くと、小さいほうの値が効きます。

値がないとき、数字でない文字を含むとき、制限の取れる値より大きいときは、エラー `INVALID_SWITCH_VALUE` です。
数の制限は4294967295まで、`(*timeout=値)` は18446744073.709551615秒までの値を取れます。
`(*timeout=値)` では、小数点のあとが10桁以上のときと、値が0のとき (`0`、`0.0` など) もエラーです。

> **テストケース**: `limit_switch_lowers`
>
> * `/(*max_interval_bound=10)a{10}/ =~ "aaaaaaaaaa"` => MATCH `[(0, 10)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_interval_bound=10)a{11}/ =~ "a"` => ERROR `TOO_LARGE_NUMBER_IN_QUANTIFIER` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_interval_bound=0)a{0}b/ =~ "b"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_interval_bound=0)a{1}/ =~ "a"` => ERROR `TOO_LARGE_NUMBER_IN_QUANTIFIER` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=1)a(b)/ =~ "ab"` => MATCH `[(0, 2), (1, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=1)a(b(c))/ =~ "abc"` => ERROR `PARSE_DEPTH_LIMIT_EXCEEDED` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=0)ab*/ =~ "abb"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=0)(a)/ =~ "a"` => ERROR `PARSE_DEPTH_LIMIT_EXCEEDED` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 資源の制限のスイッチはNarakuの拡張です ([`execution_settings`](./naraku_extensions/execution_settings.md))。

> **テストケース**: `limit_switch_host_limit`
>
> * `/(*max_interval_bound=200000)a{100001}/ =~ "a"` => ERROR `TOO_LARGE_NUMBER_IN_QUANTIFIER` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=4294967295)a(b)/ =~ "ab"` => MATCH `[(0, 2), (1, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> コンパイルのときの値より大きい値は、エラーにならず、制限を緩めもしません。
> 区間の数の上限は、デフォルトの100000のままです。

> **テストケース**: `limit_switch_timeout`
>
> * `/(*timeout=1)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=0.5)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=30.000000001)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)

> **テストケース**: `limit_switch_position`
>
> * `/(*class_sets)(*max_parse_depth=2)(?i)[a]/ =~ "A"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=1)(*class_sets)(*timeout=1)[a]/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/a(*max_parse_depth=1)/ =~ "a"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?:(*max_parse_depth=1)a)/ =~ "a"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?i)(*max_parse_depth=1)a/ =~ "a"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/x(?-mix:(*max_parse_depth=1)a)/ =~ "xa"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=1)(*max_parse_depth=2)a(b(c))/ =~ "abc"` => ERROR `PARSE_DEPTH_LIMIT_EXCEEDED` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=2)(*max_parse_depth=1)a(b(c))/ =~ "abc"` => ERROR `PARSE_DEPTH_LIMIT_EXCEEDED` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=1)(*class_sets)(*timeout=2)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 6つ目は、Rubyが `/x#{re}/` で埋め込んだパターンの形です。
> 埋め込んだパターンの先頭の資源の制限のスイッチは、グループの先頭なのでエラーです。

> **テストケース**: `limit_switch_value`
>
> * `/(*max_parse_depth=4294967295)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=4294967296)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=off)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=-1)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=1_000)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=1.0)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth=１)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*max_parse_depth= 1)a/x =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)

> **テストケース**: `limit_switch_timeout_value`
>
> * `/(*timeout=0)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=0.0)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=0.000000000)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=0.0000000001)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=.5)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=5.)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=1.2.3)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=1e3)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*timeout=18446744073.709551616)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*match_timeout_ns=1000000000)a/ =~ "a"` => ERROR `UNDEFINED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 時間の上限には0を書けません。
> 小数点のあとの10桁目からは、ナノ秒より細かいので書けません。

## 実装の設定

`(**名前)` と `(**名前=値)` は実装の設定です。
エンジンごとの設定で、名前と値の意味はエンジンが決めます。
エンジンは知らない名前の実装の設定を、警告を出して無視します。
知らない名前の値は `)` までのどんな文字でもかまいません。
名前はASCIIの英字、数字、`_` を1文字以上並べて書きます。
名前のないもの (`(**)`、`(**=1)`) と、名前にほかの文字を含むもの (`(***foo)`、`(**foo-bar)`) は、`(*名前)` のない名前と同じくエラー `UNDEFINED_SWITCH` です。

実装の設定もパターン全体の先頭のスイッチの並びにだけ書けます。
その並びでは機能のスイッチや資源の制限のスイッチとどの順にも混ぜられます。
パターン全体の先頭のスイッチの並びの外に書くと、知らない名前でもエラー `MISPLACED_SWITCH` です。
同じ実装の設定を2回以上書いてもエラーにはならず、どの値が効くかはエンジンが決めます。

仕様のスイッチ (機能のスイッチと資源の制限のスイッチ) の名前を `(**名前)` と書くと、エラー `WRONG_SWITCH_FORM` です。
仕様のスイッチが知らない実装の設定として無視されることはありません。
エンジンが実装の設定として知っている名前を `(*名前)` と書いたときも、エラー `WRONG_SWITCH_FORM` です。
Narakuが知っている実装の設定は [`execution_settings`](./naraku_extensions/execution_settings.md) を見てください。

> **テストケース**: `implementation_setting`
>
> * `/(**foo)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**foo=bar baz)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**foo)(**foo)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**foo)(*class_sets)(*max_parse_depth=1)[a]/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/a(**foo)/ =~ "a"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?:(**foo)a)/ =~ "a"` => ERROR `MISPLACED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**foo/ =~ "a"` => ERROR `UNTERMINATED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`, onigmo/prism=ERROR `"end pattern with unmatched parenthesis"`)
>
> 知らない名前の実装の設定は、2回書いても無視するだけです。
> 実装の設定はNarakuの拡張です ([`execution_settings`](./naraku_extensions/execution_settings.md))。

> **テストケース**: `implementation_setting_name`
>
> * `/(**Foo_2)a/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**)a/ =~ "a"` => ERROR `UNDEFINED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**=1)a/ =~ "a"` => ERROR `UNDEFINED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(***foo)a/ =~ "a"` => ERROR `UNDEFINED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**foo-bar)a/ =~ "a"` => ERROR `UNDEFINED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**foo bar=1)a/ =~ "a"` => ERROR `UNDEFINED_SWITCH` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 名前にほかの文字を含むと、知らない名前として無視されずにエラーになります。

> **テストケース**: `implementation_setting_wrong_form`
>
> * `/(**max_parse_depth=1)a/ =~ "a"` => ERROR `WRONG_SWITCH_FORM` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**timeout=1)a/ =~ "a"` => ERROR `WRONG_SWITCH_FORM` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**class_sets)a/ =~ "a"` => ERROR `WRONG_SWITCH_FORM` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**case_fold=simple)a/ =~ "a"` => ERROR `WRONG_SWITCH_FORM` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 仕様のスイッチの名前は、実装の設定の形で書けません。

## 空白とコメント

`x` フラグのもとでは、パターンの空白 (空白、`\t`、`\n`、`\v`、`\f`、`\r`) を無視し、`#` から行の終わりまでをコメントとして無視します。
文字クラスの中の空白と `#` は無視しません。
空白 (0x20) は `\ ` とエスケープすれば読めます。

`(?#...)` は `x` フラグによらずコメントです。
`)` で終わり、入れ子にはなりません。

コメントの中の `\` は、次の文字と組にして読み飛ばします。
エスケープとしては解釈しないので、エスケープとして正しくないもの (`\x`、`\cあ` など) もエラーになりません。
`(?#...)` の中の `\)` はコメントを閉じません。

> **テストケース**: `flag_extended`
>
> * `/a b/x =~ "ab"` => MATCH `[(0, 2)]`
> * `/a\ b/x =~ "a b"` => MATCH `[(0, 3)]`
> * `/a#c/x =~ "a"` => MATCH `[(0, 1)]`
> * `/a[ b]/x =~ "a "` => MATCH `[(0, 2)]`
> * `/(?x:a b)c/ =~ "abc"` => MATCH `[(0, 3)]`
> * `/(?x)a b(?-x) c/ =~ "ab c"` => MATCH `[(0, 4)]`
> * `/(?:(?x))a#b/ =~ "a#b"` => MATCH `[(0, 3)]` (onigmo=MATCH `[(0, 1)]`)
> * `/a(?#x)b/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/(?#a/ =~ "a"` => ERROR `UNTERMINATED_GROUP` (onigmo=ERROR `"end pattern in group"`)
> * `/a<VT>b/x =~ "ab"` => MATCH `[(0, 2)]` (onigmo=NO MATCH)
> * `/a<VT>b/x =~ "a\vb"` => NO MATCH (onigmo=MATCH `[(0, 3)]`)
> * `/a\vb/x =~ "a\vb"` => MATCH `[(0, 3)]`
>
> 7つ目は、Onigmoではグループを閉じたあとも `#b` がコメントとして消えていました ([`extend_flag_after_group`](./onigmo_bugs/extend_flag_after_group.md))。
> 10個目と11個目は、Onigmoでは垂直タブ (0x0B) を無視せず、文字として読んでいました ([`vertical_tab_in_extended_mode`](./onigmo_bugs/vertical_tab_in_extended_mode.md))。

> **テストケース**: `flag_comment_escapes`
>
> * `/a(?#\))b/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/a(?#\x)b/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo/parse.y=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/a(?#\c)b/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo/literal=ERROR `"end pattern in group"`)
> * `/a(?#\u{110000})b/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo/prism=ERROR `"invalid Unicode escape sequence"`)
> * `/a # \x<LF>b/x =~ "ab"` => MATCH `[(0, 2)]` (onigmo/parse.y=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/a # \cあ<LF>b/x =~ "ab"` => MATCH `[(0, 2)]` (onigmo/literal=ERROR `"Invalid escape character syntax"`)
> * `/a # \c<LF>b/x =~ "ab"` => MATCH `[(0, 2)]` (onigmo/literal=MATCH `[(0, 1)]`)
> * `/a # \u{110000}<LF>b/x =~ "ab"` => MATCH `[(0, 2)]` (onigmo/prism=ERROR `"invalid Unicode escape sequence"`)
>
> 2つ目から最後は、Rubyの正規表現リテラルでは結果が違いました。
> Rubyのパーサが、コメントの中のエスケープも解釈していたためです ([`literal_escapes_in_comments`](./onigmo_bugs/literal_escapes_in_comments.md))。
