---
translation: ../../en/spec/assertions.md
translation_sha256: 80430fc53b74ae522d77f5d1791e318aef4829e4d2c108bf1283a9b1d8dc6cf6
---
# アサーション

このファイルは、文字を読まずにいまの位置について確かめる構文を説明します。
アンカー、単語の境界、書記素クラスタの境界、先読み・後読みです。

アサーションは、確かめた条件が成り立てば、位置を変えずに続きに進み、成り立たなければ失敗します。
アサーションにも量指定子を付けられます ([繰り返し](./quantifiers.md#アサーションの繰り返し))。
`(*strict_assertion_quantifiers)` のもとではエラーです ([繰り返し](./quantifiers.md#繰り返せないもの))。

## 行と文字列のアンカー

| アンカー | マッチする位置 |
|---|---|
| `^` | 行の始め: 文字列の始めと、改行 (`\n`) の直後 (文字列の終わりを除く) |
| `$` | 行の終わり: 文字列の終わりと、改行 (`\n`) の直前 |
| `\A` | 文字列の始め |
| `\z` | 文字列の終わり |
| `\Z` | 文字列の終わりと、文字列の最後の文字が改行なら、その直前 |
| `\G` | 前のマッチの終わり。前のマッチがなければ検索の開始位置 ([マッチングの規則](./matching.md#マッチングの入力)) |

行の区切りは `\n` だけです。
`\r\n` の `\r` の直前は行の終わりではありません。
文字列の最後の文字が改行のとき、その改行のあとに行はないので、文字列の終わりは行の始めではありません (`"a\n"` で `^` がマッチするのは位置0だけです)。
`^` と `$` は `m` フラグの影響を受けません (Rubyの `m` フラグは、`.` が改行にマッチするかを切り替えます)。

> **テストケース**: `anchor_line`
>
> * `/^b/ =~ "a\nb"` => MATCH `[(2, 3)]`
> * `/a$/ =~ "a\nb"` => MATCH `[(0, 1)]`
> * `/a$/ =~ "a\r\nb"` => NO MATCH
> * `/$/ =~ "a\n"` => MATCH `[(1, 1)]`
> * `/^/ =~ "a\n"` => MATCH `[(0, 0)]`
> * `/^/ =~ "a\n"` at 2 => NO MATCH
> * `/\n^/ =~ "a\n"` => NO MATCH
> * `/^/ =~ ""` => MATCH `[(0, 0)]`
> * `/^/ =~ "a\nb\n"` => MATCHES `[[(0, 0)], [(2, 2)]]`
> * `/a$/m =~ "a\nb"` => MATCH `[(0, 1)]`

> **テストケース**: `anchor_string`
>
> * `/\Ab/ =~ "ab"` => NO MATCH
> * `/a\z/ =~ "a\n"` => NO MATCH
> * `/a\Z/ =~ "a\n"` => MATCH `[(0, 1)]`
> * `/a\Z/ =~ "a\n\n"` => NO MATCH
> * `/a\Z/ =~ "a"` => MATCH `[(0, 1)]`
> * `/\Gab/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/b\G/ =~ "ab"` => NO MATCH

## 単語の境界

`\b` は前後の文字の一方だけが単語の文字である位置にマッチします。
`\B` は `\b` がマッチしない位置にマッチします。
文字列の始めの前と終わりの後ろは単語の文字でないとみなします。

単語の文字は `word` の集合です ([文字クラス](./classes.md#posixブラケット))。
デフォルトとフラグ `u` のもとではASCIIの外の文字も含み、フラグ `a` のもとではASCIIの文字だけです。
文字タイプ `\w` のデフォルト (ASCIIの文字だけ) とは違います ([文字クラス](./classes.md#文字タイプ))。

> **テストケース**: `word_boundary`
>
> * `/\ba/ =~ "ba a"` => MATCH `[(3, 4)]`
> * `/a\b/ =~ "ab a"` => MATCH `[(3, 4)]`
> * `/\Ba/ =~ "ba"` => MATCH `[(1, 2)]`
> * `/\b/ =~ ""` => NO MATCH
> * `/\B/ =~ ""` => MATCH `[(0, 0)]`
> * `/\bあ/ =~ " あ"` => MATCH `[(1, 4)]`
> * `/\bあ/ =~ "xあ"` => NO MATCH
> * `/(?a)\bあ/ =~ " あ"` => NO MATCH
> * `/(?a)\bあ/ =~ "xあ"` => MATCH `[(1, 4)]`
> * `/x\b/ =~ "x²"` => MATCH `[(0, 1)]` (onigmo=NO MATCH)
> * `/x\B/ =~ "x²"` => NO MATCH (onigmo=MATCH `[(0, 1)]`)
>
> デフォルトの `\b` がASCIIの外の文字を単語の文字とみなすことは、Onigmoと同じです ([`word_boundary_not_ascii`](./onigmo_quirks/word_boundary_not_ascii.md))。
> Onigmoでは、`\b` と `\B` が `²` を単語の文字とみなしました ([`latin1_numbers_as_word`](./onigmo_bugs/latin1_numbers_as_word.md))。

## 書記素クラスタの境界

`(*grapheme_cluster_boundaries)` のもとでは、`\y` は書記素クラスタの境界にマッチします。
`\Y` は境界でない位置にマッチします。
文字列の始めと終わりは境界です。
書記素クラスタの区切り方は `\X` と同じです ([文字](./characters.md#書記素クラスタ))。

スイッチのないところでは、`\y` と `\Y` は[未知のエスケープ](./characters.md#未知のエスケープ)で、文字 `y` と `Y` にマッチします。
スイッチがあれば、`(*strict_escapes)` のもとでもエラーになりません。
文字クラスの中の `\y` と `\Y` は、スイッチのもとでも未知のエスケープです。

> **テストケース**: `grapheme_boundary`
>
> * `/(*grapheme_cluster_boundaries)\y/ =~ "a"` => MATCH `[(0, 0)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)\y/ =~ ""` => MATCH `[(0, 0)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)\Y/ =~ ""` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)a\yb/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)e\Y/ =~ "é"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)e\ý/ =~ "é"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)\r\Y\n/ =~ "\r\n"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)(*strict_escapes)\y/ =~ "a"` => MATCH `[(0, 0)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*grapheme_cluster_boundaries)[\y]/ =~ "y"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/\y/ =~ "y"` => MATCH `[(0, 1)]`
> * `/\Y/ =~ "Y"` => MATCH `[(0, 1)]`
> * `/(*strict_escapes)\y/ =~ "y"` => ERROR `UNKNOWN_ESCAPE` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 書記素クラスタの境界の `\y` と `\Y` は、Narakuの拡張です ([`grapheme_boundary_escapes`](./naraku_extensions/grapheme_boundary_escapes.md))。

## 先読みと後読み

| 構文 | マッチする位置 |
|---|---|
| `(?=X)` | いまの位置から `X` を前向きに読める位置 (肯定の先読み) |
| `(?!X)` | いまの位置から `X` を前向きに読めない位置 (否定の先読み) |
| `(?<=X)` | いまの位置から `X` を後ろ向きに読める位置 (肯定の後読み) |
| `(?<!X)` | いまの位置から `X` を後ろ向きに読めない位置 (否定の後読み) |

後読みは `X` をいまの位置から後ろ向きに読みます ([マッチングの規則](./matching.md#読む向き))。
`X` の長さに制限はありません。

先読みと後読みはアトミックです。
`X` が最初に成功した読み方に決め、あとで続きが失敗しても、`X` のほかの読み方に戻りません。

肯定の先読み・後読みのあとは、位置は元に戻り、`X` の中で行ったキャプチャは残ります。
否定の先読み・後読みは `X` を読めなかったときに成功するので、キャプチャは変わりません。

> **テストケース**: `lookaround_simple`
>
> * `/a(?=b)/ =~ "acab"` => MATCH `[(2, 3)]`
> * `/a(?!b)/ =~ "abac"` => MATCH `[(2, 3)]`
> * `/(?<=a)b/ =~ "cbab"` => MATCH `[(3, 4)]`
> * `/(?<!a)b/ =~ "abcb"` => MATCH `[(3, 4)]`
> * `/(?=(a))a/ =~ "a"` => MATCH `[(0, 1), (0, 1)]`
> * `/(?!(a))b/ =~ "b"` => MATCH `[(0, 1), nil]`

> **テストケース**: `lookaround_atomic`
>
> * `/(?=(a|ab))\1c/ =~ "abc"` => NO MATCH
> * `/(?<=(?:(a)|(.))b)c\2/ =~ "abca"` => NO MATCH (onigmo=MATCH `[(2, 4), nil, (0, 1)]`)
>
> 1つ目は先読みが `a` を読んだ読み方に決まるので、`\1c` が `ac` を読もうとして失敗します。
> 2つ目は後読みが `(a)` で `a` を読んだ読み方に決まり、グループ2は設定されないので、`\2` が失敗します。
> Onigmoでは、後読みはアトミックでなく、`(.)` を試し直していました ([`lookbehind_not_atomic`](./onigmo_bugs/lookbehind_not_atomic.md))。

> **テストケース**: `lookbehind_backward`
>
> * `/(?<=(.){2})x/ =~ "abx"` => MATCH `[(2, 3), (0, 1)]` (onigmo=MATCH `[(2, 3), (1, 2)]`)
> * `/(?<=((.)(.)){2})x/ =~ "abcdx"` => MATCH `[(4, 5), (0, 2), (0, 1), (1, 2)]` (onigmo=MATCH `[(4, 5), (2, 4), (2, 3), (3, 4)]`)
> * `/(?<=fo+)x/ =~ "foox"` => MATCH `[(3, 4)]` (onigmo=ERROR `"invalid pattern in look-behind"`)
> * `/(?<=a(?=b))b/ =~ "ab"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid pattern in look-behind"`)
> * `/(?<=a\z)/ =~ "a"` => MATCH `[(1, 1)]` (onigmo=ERROR `"invalid pattern in look-behind"`)
>
> 後読みの中の繰り返しは後ろ向きに読むので、最後のループは文字列の手前の側の文字を読みます。
> Onigmoでは、固定長の後読みはその長さだけ戻ってから前向きに読んでいました ([`lookbehind_not_atomic`](./onigmo_bugs/lookbehind_not_atomic.md))。
> 長さに制限のない後読み、後読みの中の先読みと `\z` は、Narakuの拡張です ([`unrestricted_lookbehind`](./naraku_extensions/unrestricted_lookbehind.md))。

先読み・後読みの中の `\K` はエラー `KEEP_IN_LOOKAROUND` です。
部分式の呼び出しで、先読み・後読みの中から `\K` に届くときも同じです。
マッチの開始がマッチの終わりの後ろや検索の開始位置の前に動くのを防ぐためです。

> **テストケース**: `lookaround_keep`
>
> * `/(?<=\Ka)b/ =~ "ab"` => ERROR `KEEP_IN_LOOKAROUND` (onigmo=MATCH `[(0, 2)]`)
> * `/(?=a\K)a/ =~ "a"` => ERROR `KEEP_IN_LOOKAROUND` (onigmo=MATCH `[(1, 1)]`)
> * `/(?<x>\K){0}(?=\g<x>)a/ =~ "a"` => ERROR `KEEP_IN_LOOKAROUND` (onigmo=MATCH `[(0, 1), (0, 0)]`)
>
> Onigmoでは、先読み・後読みの中の `\K` がマッチの開始を動かしていました ([`keep_in_lookaround`](./onigmo_bugs/keep_in_lookaround.md))。
