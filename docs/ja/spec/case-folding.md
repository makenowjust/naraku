---
translation: ../../en/spec/case-folding.md
translation_sha256: c6b7c91a55d6ef2bc1c193a78d6005ef740c673104211b9ae00325bf076f30f0
---
# 大文字・小文字を区別しないマッチ

このファイルは `i` フラグのもとのマッチを説明します。
文字の大文字・小文字の対応 (case folding) は、その位置で効いているcharsetのものです ([エンコーディング](./encoding.md))。

## case folding

`i` のもとでは、2つの文字列は、それぞれの文字をcase foldingした結果をつないだものが等しいときに、等しいとみなします。
case foldingは文字を大文字・小文字の区別のない形に写します。
`A` と `a` はどちらも `a` に写ります。

case foldingには単純なもの (1文字を1文字に写す) と、完全なもの (1文字を複数の文字に写すことがある) があります。
`ß` は、完全なcase foldingでは `ss` に写り、単純なcase foldingでは `ß` のままです。
デフォルトは完全なもので、スイッチ `(*case_fold=simple)` で単純なもの、`(*case_fold=full)` で完全なものを選びます ([フラグとスイッチ](./flags-and-switches.md#スイッチ))。

case foldingのロケールはスイッチ `(*case_fold_locale=値)` で選びます。

| 値 | ロケール |
|---|---|
| `none` | ロケールなし (デフォルト) |
| `tr`、`az` | トルコ語とアゼルバイジャン語の対応 (`I` と `ı`、`İ` と `i`) |
| `lt` | リトアニア語の対応 (Unicodeのcase foldingにはリトアニア語のものがないので、`none` と同じ) |
| `ascii` | `A-Z` と `a-z` だけを対応させる |

> **テストケース**: `fold_simple`
>
> * `/a/i =~ "A"` => MATCH `[(0, 1)]`
> * `/ss/i =~ "ß"` => MATCH `[(0, 2)]`
> * `/ß/i =~ "SS"` => MATCH `[(0, 2)]`
> * `/ß/i =~ "s"` => NO MATCH
> * `/st/i =~ "ﬆ"` => MATCH `[(0, 3)]`
> * `/ﬆ/i =~ "st"` => MATCH `[(0, 2)]`
> * `/k/i =~ "\u{212A}"` => MATCH `[(0, 3)]`

> **テストケース**: `fold_switches`
>
> * `/(*case_fold=simple)ß/i =~ "ss"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold=simple)ß/i =~ "ẞ"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold=full)ß/i =~ "ss"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=ascii)k/i =~ "\u{212A}"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=ascii)ss/i =~ "ß"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=ascii)σ/i =~ "Σ"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=ascii)a/i =~ "A"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=tr)i/i =~ "İ"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=az)I/i =~ "ı"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=tr)I/i =~ "i"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=lt)i/i =~ "I"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=tr)(?:(*case_fold_locale=ascii)i)/i =~ "İ"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold)a/i =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*case_fold_locale=turkic)a/i =~ "a"` => ERROR `INVALID_SWITCH_VALUE` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 内側のグループのスイッチは、そのグループの中で外側のものを置き換えます。
> スイッチ `case_fold` と `case_fold_locale` はNarakuの拡張です ([`case_fold_switches`](./naraku_extensions/case_fold_switches.md))。

## 文字の並び

パターンに続けて書いた文字の並び (文字リテラルと、文字を表すエスケープの連なり) は、`i` のもとで、全体をcase foldingした結果と等しい文字列を読みます。
並びの途中の文字の境目にはよりません。
`ss` は `ß` を、`ß` は `ss` を読みます。
文字を表すエスケープには、バイトのエスケープ、`\uHHHH`、`\u{...}`、`\x{...}` などがあり、どの書き方でも並びに入ります。
`\u{73 73}` のように1つのエスケープで複数の文字を書いたときは、その文字がそれぞれ並びに入ります。
`(*string_escapes)` のもとでも、量指定子が付かなければ同じです ([文字](./characters.md#unicodeのエスケープ))。

量指定子、グループ、インラインのフラグは並びを切ります。
`s{2}` や `(?:s)s` は `ß` を読みません。
並びを切った部分は、それぞれが文字列の文字の境目で終わらなければならないためです。

> **テストケース**: `fold_literal_runs`
>
> * `/s(?:s)/i =~ "ß"` => NO MATCH
> * `/(s)s/i =~ "ß"` => NO MATCH
> * `/(?i:s)s/ =~ "ß"` => NO MATCH
> * `/s{2}/i =~ "ß"` => NO MATCH (onigmo=MATCH `[(0, 2)]`)
> * `/\x{73}s/i =~ "ß"` => MATCH `[(0, 2)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\x73s/i =~ "ß"` => MATCH `[(0, 2)]` (onigmo=NO MATCH)
> * `/\u{73 73}/i =~ "ß"` => MATCH `[(0, 2)]` (onigmo=NO MATCH)
> * `/(?<=ß)/i =~ "ß"` => MATCH `[(2, 2)]` (onigmo=NO MATCH)
> * `/(?<=ß)x/i =~ "ßxx"` => MATCH `[(2, 3)]` (onigmo=MATCH `[(3, 3)]`)
> * `/(?<!ß)x/i =~ "ßx"` => NO MATCH (onigmo=MATCH `[(2, 3)]`)
>
> Onigmoでは、`s{2}` が文字の並び `ss` に展開されて、`ß` を読んでいました ([`fold_across_quantifier`](./onigmo_bugs/fold_across_quantifier.md))。
> また、バイトのエスケープや `\u{...}` で書いた文字は、並びを切ることもありました ([`escapes_break_fold_runs`](./onigmo_bugs/escapes_break_fold_runs.md))。
> 後読みの中の並びも、後読みの外と同じ規則で読みます。
> Onigmoの後読みは、case foldingしたあとの文字数 (`ß` では `ss` の2文字) だけ戻ってから前向きに読んでいたので、`ß` を読めず、続きの位置もずれていました ([`lookbehind_not_atomic`](./onigmo_bugs/lookbehind_not_atomic.md))。
> `(?<=ß)x` は `x` を読まずに空でマッチし、`(?<!ß)x` は `ß` を見逃していました。

> **テストケース**: `string_escapes_fold_runs`
>
> * `/(*string_escapes)s\u{73 73}/i =~ "sß"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)\A\u{73 73}+\z/i =~ "ßSS"` => MATCH `[(0, 4)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 1つ目は、`s` と `\u{73 73}` の文字が1つの並び `sss` になります。
> 2つ目は、量指定子が文字列 `ss` の全体に付き、繰り返しのそれぞれが `ß` と `SS` を読みます。

## 後方参照

`i` のもとの後方参照はグループの値をcase foldingした結果と等しい文字列を読みます。
文字の並びと同じく、完全なcase foldingのもとでは、`ß` の値は `ss` を読み、`ss` の値は `ß` を読みます。

> **テストケース**: `fold_back_ref`
>
> * `/(a)\1/i =~ "aA"` => MATCH `[(0, 2), (0, 1)]`
> * `/(ß)\1/i =~ "ßss"` => MATCH `[(0, 4), (0, 2)]` (onigmo=NO MATCH)
> * `/(ss)\1/i =~ "ssß"` => MATCH `[(0, 4), (0, 2)]` (onigmo=NO MATCH)
>
> Onigmoの後方参照は、1文字を複数の文字に写すcase foldingを使いませんでした ([`back_ref_without_multichar_fold`](./onigmo_quirks/back_ref_without_multichar_fold.md))。

## 文字クラス

`i` のもとの文字クラス、プロパティ、POSIXブラケットの規則は `(*class_sets)` のありなしで違います。
文字タイプ (`\w`、`\d`、`\s`、`\h`) はどちらでもcase foldingで広げません。

### デフォルト

デフォルトではいまのRubyの挙動を保ちます。

- 集合演算 (`&&`、入れ子) は、書かれた文字の上で行い、いちばん外側のクラスで1回だけ、case foldingで広げます。
  広げた集合は、case foldingした結果が、集合の文字のどれかをcase foldingした結果と等しい文字を含みます。
- 否定は、書いた場所で補集合を取る段階が違います。
  いちばん外側のクラスの否定 (`[^...]`) と、クラスの外に書いた否定のプロパティ (`\P{...}`、`\p{^...}`) は、広げたあとの補集合です。
  入れ子のクラスの否定 (`[^...]`) と、クラスの中に書いた否定 (`\P{...}`、`\p{^...}`、`[:^alpha:]` など) は、書かれた文字の上の補集合です。
  この補集合は、ほかのitemと同じく、いちばん外側のクラスで広げます。
- ASCIIとして定義されたitem (デフォルトの `\w`、`[:ascii:]`、`\p{ASCII}`、`a` フラグのもとのPOSIXブラケット) は、ASCIIの文字とASCIIの外の文字の間では広げません。
  集合演算と組み合わせたときは、これらのitemを空の集合として同じ集合演算をした結果にも入る文字だけを、ASCIIの文字とASCIIの外の文字の間で広げます。
- 集合の文字の完全なcase foldingが複数の文字のとき (`ß` の `ss`)、その集合は、case foldingした結果が等しい文字列 (`ss`、`SS` など) も読みます。
  否定の集合は文字列を読みません。
  範囲、プロパティ、POSIXブラケットに含まれる文字も同じです。
- 集合が文字列のitemの文字列を含むとき ([文字クラス](./classes.md#文字列のitem-string_escapes))、広げた集合は、case foldingした結果がその文字列をcase foldingした結果と等しい文字と文字列も含みます (`[\q{ss}]` は `ß` と `SS` を読みます)。
- 1文字だけのクラスも文字の並びにならず、クラスのままです。
- 1文字を先に試し、そのあと、短い文字列から試します。

> **テストケース**: `fold_class_default`
>
> * `/\A[À-ÿ]\z/i =~ "ss"` => MATCH `[(0, 2)]`
> * `/\A\p{Lu}\z/i =~ "ss"` => MATCH `[(0, 2)]`
> * `/[[a-zA-Z]&&[^A]]/i =~ "A"` => MATCH `[(0, 1)]`
> * `/[^[^a]]/i =~ "a"` => NO MATCH
> * `/[^[^a]]/i =~ "b"` => NO MATCH
> * `/\P{Lu}/i =~ "a"` => NO MATCH
> * `/\p{^Lu}/i =~ "a"` => NO MATCH
> * `/[\P{Lu}]/i =~ "a"` => MATCH `[(0, 1)]`
> * `/[[:^lower:]]/i =~ "a"` => MATCH `[(0, 1)]`
> * `/[^ß]/i =~ "s"` => MATCH `[(0, 1)]`
> * `/\A[^ß]\z/i =~ "ss"` => NO MATCH
> * `/[^a-z]/i =~ "\u{212A}"` => NO MATCH
> * `/[\w]/i =~ "\u{212A}"` => NO MATCH
> * `/\w/i =~ "\u{212A}"` => NO MATCH
> * `/[\p{L}]/i =~ "ss"` => MATCH `[(0, 1)]`
> * `/\A[[:alpha:]]+s\z/i =~ "class"` => MATCH `[(0, 5)]`
> * `/[kl&&\w]/i =~ "\u{212A}"` => NO MATCH
> * `/[kl&&[^\W]]/i =~ "\u{212A}"` => MATCH `[(0, 3)]`
> * `/[k&&\w]/i =~ "\u{212A}"` => NO MATCH (onigmo=MATCH `[(0, 3)]`)
> * `/[s]s/i =~ "ß"` => NO MATCH (onigmo=MATCH `[(0, 2)]`)
>
> `[[a-zA-Z]&&[^A]]` は、書かれた文字の上で `a-zB-Z` を作ってから広げるので、`A` を読みます。
> `[^[^a]]` では、まず入れ子の `[^a]` が書かれた文字の上の補集合 (`a` 以外のすべての文字) になります。
> これを広げると、`A` から `a` が加わり、すべての文字になります。
> 外側の否定はその補集合なので、何も読みません。
> `[[:^lower:]]` も同じく、書かれた文字の上の補集合に `A` があるので、広げると `a` が加わります。
> `[\p{L}]` は1文字の `s` を先に試します。
> `[kl&&\w]` は、`\w` を空の集合として同じ集合演算をすると空になるので、`k` をU+212Aに広げません。
> `[kl&&[^\W]]` は、`\W` を空の集合とすると `[^\W]` がすべての文字になり、`k` と `l` が残るので、`k` をU+212Aに広げます。
> `[k&&\w]` は1文字だけですが、クラスのままなので、`[kl&&\w]` と同じく広げません。
> 最後の2つは、Onigmoでは1文字だけのクラスが文字になっていました ([`single_char_class_becomes_string`](./onigmo_bugs/single_char_class_becomes_string.md))。
> `[k&&\w]` は文字 `k` になってU+212Aを読み、`[s]` は文字 `s` になって続く `s` と並びになっていました。

> **テストケース**: `string_escapes_fold_class`
>
> * `/(*string_escapes)[\q{ss}]/i =~ "ß"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\u{73 73}]/i =~ "sS"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[\q{ss}]/i =~ "ẞ"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[^\q{ss}]/i =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 文字列のitemの `ss` は、case foldingした結果が `ss` の1文字 `ß` と `ẞ` も読みます。
> 最後は、書かれた集合が文字列を含むので、文字列を無視した文字の補集合 (すべての文字) を読み、警告を返します ([文字クラス](./classes.md#範囲否定集合演算))。

### `(*class_sets)` のもと

`(*class_sets)` のもとでは、itemごとにcase foldingで閉じてから、集合演算をします ([文字クラス](./classes.md#文字列を含む集合-class_sets))。

- 閉じたitemは、case foldingした結果が、itemの文字か文字列のどれかをcase foldingした結果と等しい、すべての文字と文字列を含みます。
- ASCIIとして定義されたitemも、例外なくほかのitemと同じに閉じます。
- 否定は閉じた集合の補集合です。
  閉じた集合が文字列を含むときは、エラー `COMPLEMENT_OF_STRINGS` です。
- 長い文字列から試し、そのあと1文字を試します ([文字クラス](./classes.md#文字列を含む集合-class_sets))。

> **テストケース**: `fold_class_sets`
>
> * `/(*class_sets)[[a-zA-Z]&&[^A]]/i =~ "A"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[^[^a]]/i =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[^a-z]/i =~ "1"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[\w]/i =~ "\u{212A}"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[\p{L}]/i =~ "ss"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)\A[[:alpha:]]+s\z/i =~ "class"` => MATCH `[(0, 5)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[^ß]/i =~ "s"` => ERROR `COMPLEMENT_OF_STRINGS` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[\P{Lu}]/i =~ "a"` => ERROR `COMPLEMENT_OF_STRINGS` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> `[^a-z]` は、閉じた `a-z` が文字列を含まないので、補集合を取れます。
> `\P{Lu}` は、閉じた `\p{Lu}` が `ẞ` の `ss` を含むので、補集合はエラーです。
> `\A[[:alpha:]]+s\z` は 文字列 `ss` を先に試し、続きが失敗すると1文字に戻ります。
