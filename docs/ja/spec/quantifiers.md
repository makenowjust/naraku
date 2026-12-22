---
translation: ../../en/spec/quantifiers.md
translation_sha256: b0d0b8f2d9879cbab04d240afeee4fad14f75cfcd96f7db90a979715ddcc52b7
---
# 繰り返し

このファイルは量指定子 (`*`、`+`、`?`、`{n,m}`) による繰り返しを説明します。

## 量指定子

量指定子は直前のアトム (文字、文字クラス、グループなど) を繰り返します。

| 量指定子 | 回数 |
|---|---|
| `*` | 0回以上 |
| `+` | 1回以上 |
| `?` | 0回か1回 |
| `{n}` | ちょうど `n` 回 |
| `{n,}` | `n` 回以上 |
| `{,m}` | 0回から `m` 回 |
| `{n,m}` | `n` 回から `m` 回 |

繰り返しはループを1回ずつ読みます。
各ループでは、本体の候補を本体の優先順位の順に試します。
下限の回数までは、続けて次のループを読みます。
下限に達したあとは、ループを読み終えた状態ごとに、もう1回ループするか、そこで止めるかを選びます。
量指定子は、そのどちらを先に試すかで、3つの種類に分かれます。

- greedy (`*` など): もう1回ループする候補を先に、そこで止める候補を後に試します。
  そのため、各ループの本体の候補を保ったまま、多い回数が先に試されます。
- reluctant (`*?` など、量指定子のあとに `?`): そこで止める候補を先に、もう1回ループする候補を後に試します。
  [Rubyリファレンスマニュアル](https://docs.ruby-lang.org/ja/latest/doc/spec=2fregexp.html#quantifier)の「最小量指定子」です。
- possessive (`*+` など、量指定子のあとに `+`): greedyな繰り返しの最初の候補 (最初に成功した読み方) に決めます。
  あとで続きが失敗しても、回数も各ループの本体の読み方も、ほかの候補に戻りません。
  `a*+` はアトミックなグループ `(?>a*)` と同じです ([グループ](./groups.md))。

区間 (`{n,m}` の形) のあとの `+` は、possessiveの印ではなく、区間の繰り返しをさらに1回以上繰り返す量指定子です (`a{1,2}+` は `(?:a{1,2})+` と同じ)。
`(*possessive_intervals)` のもとでは、区間のあとの `+` も、ほかの量指定子のあとと同じくpossessiveの印です (`a{1,2}+` は `(?>a{1,2})` と同じ)。
効くのは、区間を書いたところのスイッチです ([スイッチ](./flags-and-switches.md#スイッチ))。

`{n}?` はreluctantではなく、`{n}` の繰り返し全体が省略できることを表します (`(?:a{n})?` と同じ)。
回数が決まっている繰り返しにはreluctantの意味がないためです。

> **テストケース**: `quant_simple`
>
> * `/a*/ =~ "aaa"` => MATCH `[(0, 3)]`
> * `/a+/ =~ "baa"` => MATCH `[(1, 3)]`
> * `/a?/ =~ "a"` => MATCH `[(0, 1)]`
> * `/a{2}/ =~ "aaa"` => MATCH `[(0, 2)]`
> * `/a{2,}/ =~ "aaaa"` => MATCH `[(0, 4)]`
> * `/a{,2}/ =~ "aaa"` => MATCH `[(0, 2)]`
> * `/a{1,2}/ =~ "aaa"` => MATCH `[(0, 2)]`
> * `/a{0}/ =~ "a"` => MATCH `[(0, 0)]`
> * `/(a){0}/ =~ "a"` => MATCH `[(0, 0), nil]`

> **テストケース**: `quant_kinds`
>
> * `/a*?/ =~ "aaa"` => MATCH `[(0, 0)]`
> * `/a+?/ =~ "aaa"` => MATCH `[(0, 1)]`
> * `/a??/ =~ "a"` => MATCH `[(0, 0)]`
> * `/a{1,2}?/ =~ "aaa"` => MATCH `[(0, 1)]`
> * `/a*+/ =~ "aaa"` => MATCH `[(0, 3)]`
> * `/a*+a/ =~ "aaa"` => NO MATCH
> * `/\A(ab|a|b)+\z/ =~ "ab"` => MATCH `[(0, 2), (0, 2)]`
> * `/\A(?:ab|a){2}b\z/ =~ "aab"` => MATCH `[(0, 3)]`
> * `/a{2}?/ =~ "aaa"` => MATCH `[(0, 2)]`
> * `/a{2}?/ =~ "b"` => MATCH `[(0, 0)]`
>
> `(ab|a|b)+` は、1回目のループで本体の最初の候補 `ab` を読みます。
> もう1回はループできないので、そこで止めて成功します。
> 回数を優先して `a` と `b` の2回のループを先に試すのではないので、グループ1は `(0, 2)` です。
> `{n}?` が省略を表すことは、Onigmoと同じです ([`optional_exact_interval`](./onigmo_quirks/optional_exact_interval.md))。

> **テストケース**: `quant_interval_plus`
>
> * `/a{1,2}+/ =~ "aaaa"` => MATCH `[(0, 4)]`
> * `/a{1,2}+a/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/a{,2}+/ =~ "aaa"` => MATCH `[(0, 3)]`
> * `/\Aa{1}+\z/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/\Aa{3,4}+\z/ =~ "aaaaa"` => NO MATCH
> * `/\A\h{2}+\z/ =~ "abcd"` => MATCH `[(0, 4)]`
> * `/a{1,2}+?/ =~ "aaaa"` => MATCH `[(0, 2)]`
> * `/a{2}++a/ =~ "aaaaa"` => MATCH `[(0, 5)]`
>
> `a{3,4}+` は区間の繰り返しをさらに繰り返すので、5回を除く3回以上です。
> 区間のあとの `+` に続く `?` と `+` は、その `+` の種類の印です (`a{1,2}+?` は `(?:a{1,2})+?`)。
> 区間のあとの `+` の読み方は、Onigmoと同じです ([`possessive_interval`](./onigmo_quirks/possessive_interval.md))。

> **テストケース**: `quant_interval_possessive`
>
> * `/(*possessive_intervals)a{1,2}+/ =~ "aaaa"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*possessive_intervals)a{1,2}+a/ =~ "aa"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*possessive_intervals)a{,2}+/ =~ "aaa"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*possessive_intervals)\A(?:ab|a){2}+b\z/ =~ "aab"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?:(*possessive_intervals)x)a{1,2}+a/ =~ "xaa"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 回数が決まっている `{2}+` でも、繰り返す本体に分岐があれば、possessiveかどうかで結果が変わります。
> 5つ目の区間は、スイッチの効くグループの外にあります。
> スイッチ `(*名前)` は、Narakuの拡張です ([`switches`](./naraku_extensions/switches.md))。

量指定子を続けて書くと、繰り返しの繰り返しになります (`a**` は `(?:a*)*` と同じ)。
`?` と `+` は直前の量指定子の種類を表すので、続けた量指定子にはなりません (`a*?` はreluctant、`a*+` はpossessive)。
ただし、区間のあとの `+` は、`(*possessive_intervals)` のもとでなければ続けた量指定子です ([量指定子](#量指定子))。
その種類の印のあとの量指定子は繰り返しの繰り返しです (`a*?+` は `(?:a*?)+`)。

> **テストケース**: `quant_nested`
>
> * `/a**/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/a*?+/ =~ "aa"` => MATCH `[(0, 0)]`
> * `/a+?*/ =~ "aa"` => MATCH `[(0, 2)]`

### 入れ子の繰り返しの警告

繰り返しの繰り返しが1つの量指定子で書ける (`(?:a+)?` は `a*` と同じ) とき、Narakuは外側の量指定子の場所で警告 `REDUNDANT_NESTED_QUANTIFIER` を返します。
マッチングの結果は変わりません。

警告を返すのは、内側と外側の量指定子がどちらも `?`、`*`、`+` かそのreluctantな形 (`??`、`*?`、`+?`) のときです。

- 区間 `{0,1}` と `{,1}` は `?`、`{0,}` は `*`、`{1,}` は `+` と同じに扱います。
- 内側がpossessive (`a?+`) なら返しません。
  外側がpossessiveなら、greedyと同じに扱います。
- 次の5つの組み合わせは、どの1つの量指定子とも違う順で試すので、返しません: `(?:a?)+?`、`(?:a+)??`、`(?:a+?)?`、`(?:a+?)*`、`(?:a+?)+`。

内側の繰り返しは、量指定子の直前の繰り返し (`a?*`) か、非キャプチャのグループ `(?:X)` で包んだ繰り返し1つ (`(?:a?)*`) です。
グループの入れ子もたどります (`(?:(?:a?))*`)。
フラグを書いたグループ `(?フラグ-フラグ:X)`、キャプチャのグループ、アトミックなグループ、先読み・後読みはたどりません。
Rubyの式展開は埋め込む正規表現を `(?-mix:...)` で囲むので、`/#{re}?/` は警告を返しません。

> **テストケース**: `quant_nested_warning`
>
> * `/a?*/ =~ "a"` => MATCH `[(0, 1)]`
> * `/(?:a+)?/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/(?:(?:a?))*/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/(?:a+)??/ =~ "aa"` => MATCH `[(0, 0)]`
> * `/(?:a+?)*/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/(?:a?+)*/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/(?i:a+)?/ =~ "AA"` => MATCH `[(0, 2)]`
> * `/(?-mix:a+)?/ =~ "aa"` => MATCH `[(0, 2)]`
> * `/(?:(?i:a?))*/ =~ "AA"` => MATCH `[(0, 2)]`
> * `/(a+)?/ =~ "aa"` => MATCH `[(0, 2), (0, 2)]`
> * `/(?>a+)?/ =~ "aa"` => MATCH `[(0, 2)]`
>
> 警告を返すのは、`a?*`、`(?:a+)?`、`(?:(?:a?))*` です。
> ほかは警告を返しません。
> Onigmoも、フラグを書いたグループの中の繰り返しには警告を出しません。

## 区間の書き方

区間の `n` と `m` はASCIIの10進数の数字です。
`{` から始まって区間の形にならないものは、量指定子でなく文字の並びです (`a{x}`、`a{,}`、閉じていない `a{1,2`、空白を含む `a{ 1}` など)。
`n` が `m` より大きい区間はエラー `NUMBERS_OUT_OF_ORDER_IN_QUANTIFIER` です。

区間の数には上限があり、上限を超える数はエラー `TOO_LARGE_NUMBER_IN_QUANTIFIER` です。
上限は資源の制限の1つで、デフォルトは100000です。
パターンの先頭のスイッチ `(*max_interval_bound=値)` で上限を下げることもできます ([フラグとスイッチ](./flags-and-switches.md#資源の制限のスイッチ))。
この検査は数字を読んだときに行うので、区間が閉じていない (`a{100001`) ときもエラーです。

> **テストケース**: `quant_interval_syntax`
>
> * `/a{x}/ =~ "a{x}"` => MATCH `[(0, 4)]`
> * `/a{,}/ =~ "a{,}"` => MATCH `[(0, 4)]`
> * `/a{1,2/ =~ "a{1,2"` => MATCH `[(0, 5)]`
> * `/a{ 1}/ =~ "a{ 1}"` => MATCH `[(0, 5)]`
> * `/{/ =~ "{"` => MATCH `[(0, 1)]`
> * `/a{１}/ =~ "a{１}"` => MATCH `[(0, 6)]` (onigmo=NO MATCH)
> * `/a{2,1}/ =~ "a"` => ERROR `NUMBERS_OUT_OF_ORDER_IN_QUANTIFIER` (onigmo=ERROR `"upper is smaller than lower in repeat range"`)
> * `/a{100000}/ =~ "a"` => NO MATCH
> * `/a{100001}/ =~ "a"` => ERROR `TOO_LARGE_NUMBER_IN_QUANTIFIER` (onigmo=ERROR `"too big number for repeat range"`)
> * `/a{100001/ =~ "a"` => ERROR `TOO_LARGE_NUMBER_IN_QUANTIFIER` (onigmo=ERROR `"too big number for repeat range"`)
>
> 全角の数字は区間の数字ではありません。
> Onigmoでは、`a{１}` が `a` の65249回の繰り返しになっていました ([`fullwidth_digits_in_interval`](./onigmo_bugs/fullwidth_digits_in_interval.md))。

## 繰り返せないもの

量指定子の前にアトムがない (パターンや選択肢の先頭、`(` の直後) ときは、エラー `NOTHING_TO_REPEAT` です。
`{` から始まる区間の形も同じです。

> **テストケース**: `quant_nothing_to_repeat`
>
> * `/*a/ =~ "a"` => ERROR `NOTHING_TO_REPEAT` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/a|*/ =~ "a"` => ERROR `NOTHING_TO_REPEAT` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/{1}/ =~ "{1}"` => ERROR `NOTHING_TO_REPEAT` (onigmo=ERROR `"target of repeat operator is not specified"`)

`(*strict_assertion_quantifiers)` のもとでは、アンカー (`^`、`$`、`\A`、`\b` など) や先読み・後読みに付けた量指定子は、エラー `QUANTIFIED_ASSERTION` です。
非キャプチャのグループで包んだもの (`(?:^)*`) も同じです。
量指定子がスイッチの効く範囲 ([スイッチ](./flags-and-switches.md#スイッチ)) の外にあれば、エラーになりません。

> **テストケース**: `quant_assertion_strict`
>
> * `/(*strict_assertion_quantifiers)^*/ =~ "a"` => ERROR `QUANTIFIED_ASSERTION` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_assertion_quantifiers)\b+/ =~ "a"` => ERROR `QUANTIFIED_ASSERTION` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_assertion_quantifiers)(?=a)*/ =~ "a"` => ERROR `QUANTIFIED_ASSERTION` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_assertion_quantifiers)(?:^)*/ =~ "a"` => ERROR `QUANTIFIED_ASSERTION` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?:(*strict_assertion_quantifiers)^)*/ =~ "a"` => MATCH `[(0, 0)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 5つ目の `*` はスイッチの効くグループの外にあります。
> スイッチ `(*名前)` は、Narakuの拡張です ([`switches`](./naraku_extensions/switches.md))。

## アサーションの繰り返し

`(*strict_assertion_quantifiers)` のないところでは、アンカーと先読み・後読みにも量指定子を付けられます。
繰り返しの意味はほかのアトムと同じです。
アサーションは文字を読まないので、ループはどれも空のループです。
任意のループが前進になるかは、キャプチャで決まります ([空のループ](#空のループ))。

> **テストケース**: `quant_assertion`
>
> * `/^*/ =~ "a"` => MATCH `[(0, 0)]`
> * `/a^?b/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/a\b?b/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/\b+/ =~ "a"` => MATCH `[(0, 0)]`
> * `/\A?a/ =~ "ba"` => MATCH `[(1, 2)]`
> * `/a(?=c)?b/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/(?!a)*b/ =~ "b"` => MATCH `[(0, 1)]`
> * `/(?=(a))?/ =~ "a"` => MATCH `[(0, 0), (0, 1)]`
> * `/(?=(a))*/ =~ "a"` => MATCH `[(0, 0), (0, 1)]`
> * `/(?<=(a))?b/ =~ "ab"` => MATCH `[(1, 2), (0, 1)]`
>
> 8つ目は、1回目のループ (任意のループ) で、値のなかったグループ1を先読みが設定するので前進です。
> `?` は上限の1回で繰り返しを終えます。
> 9つ目は、2回目のループでグループ1が同じ値に設定され、キャプチャがそのループを始めたときと同じなので前進でなく、そこで繰り返しを終えます。
> アンカーと先読み・後読みの繰り返しは、Onigmoと同じです ([`quantified_assertion`](./onigmo_quirks/quantified_assertion.md))。

## 空のループ

繰り返しの1回のループが読み始めた位置で終わることがあります (空のループ)。
空のループを何度でも繰り返せると、マッチングが止まりません。
そのため、空のループのあとで繰り返しを続けるかを次の規則で決めます。

下限までのループ (`{2,}` の2回目のループまで、`+` の1回目のループ) は、空のループでもそのまま次のループに進みます。
下限を超えたループ (任意のループ) が空のループになったときは、ループを終えたときのキャプチャを、その繰り返しで同じ位置から始めたループのそれぞれを始めたときのキャプチャと比べます。
同じ位置から始めたループは、このループと、その前に同じ位置で続いた空のループです (下限までのループも含みます)。

- どれかと同じなら、そのループは前進ではありません。
- どれとも違えば、そのループは前進です。

前進のループのあとはふつうのループのあとと同じく、繰り返しを続けられます。
前進でないループは受け入れ、繰り返しをそこで終えます。
キャプチャの取り方は有限通りなので、前進の空のループは同じ位置で限りなく続きません。

比べるキャプチャには、先読み・後読みの中で設定したグループの値も含みます。

> **テストケース**: `quant_empty_iterations`
>
> * `/(?:a?)*/ =~ "b"` => MATCH `[(0, 0)]`
> * `/(a?)*/ =~ "a"` => MATCH `[(0, 1), (1, 1)]`
> * `/(a*)+/ =~ "ab"` => MATCH `[(0, 1), (1, 1)]`
> * `/(?:a|())*/ =~ "aa"` => MATCH `[(0, 2), (2, 2)]`
> * `/(?:()a?)*/ =~ "a"` => MATCH `[(0, 1), (1, 1)]` (onigmo=MATCH `[(0, 1), (0, 0)]`)
> * `/(?:()a?){2,}/ =~ "a"` => MATCH `[(0, 1), (1, 1)]`
>
> 2つ目は `a` を読んだループのあと、空のループでグループ1が空になり (前進)、次の空のループで終わります。
> 5つ目も同じく、空の2回目のループでグループ1が位置1の空文字列になり (前進)、3回目のループで終わります。
> Onigmoでは、グループ1が1回目のループの値 (位置0の空文字列) のまま残りました ([`empty_loop_check`](./onigmo_bugs/empty_loop_check.md))。
> 6つ目は、2回目のループが下限までのループなので、空のループでも検査せずに受け入れます。

> **テストケース**: `quant_empty_iterations_with_captures`
>
> * `/(a|\2b|())*/ =~ "aaabbb"` => MATCH `[(0, 6), (6, 6), (6, 6)]`
> * `/(?:()|())*\1\2/ =~ ""` => MATCH `[(0, 0), (0, 0), (0, 0)]`
>
> 1つ目は `a` を3回読んだあと、空のループでグループ2が設定され (前進)、続くループで `\2b` が `b` を読みます。

> **テストケース**: `quant_empty_iterations_in_lookaround`
>
> * `/((?=(a)))*/ =~ "a"` => MATCH `[(0, 0), (0, 0), (0, 1)]` (onigmo=ERROR `"regexp match timeout"`)
> * `/(?:(?=(a))())*/ =~ "a"` => MATCH `[(0, 0), (0, 1), (0, 0)]` (onigmo=ERROR `"regexp match timeout"`)
> * `/(?:(?=(a))|())*/ =~ "a"` => MATCH `[(0, 0), (0, 1), nil]` (onigmo=ERROR `"regexp match timeout"`)
> * `/(?=(a?){2})*/ =~ "a"` => MATCH `[(0, 0), (1, 1)]`
> * `/(?:(?=(a?){2})|b)*/ =~ "a"` => MATCH `[(0, 0), (1, 1)]`
> * `/(?:(?=(a(?!\2)|))(?=(a(?=\1)|)))*/ =~ "a"` => MATCH `[(0, 0), (0, 1), (0, 0)]`
>
> Onigmoでは、先読みの中のグループがループのたびに設定されるので、1つ目から3つ目は繰り返しが止まりませんでした。
> 4つ目と5つ目は、1回のループの中でグループ1を2回設定します。
> 2回目のループを終えたときのキャプチャは、そのループを始めたときと同じなので、そこで終わります。
> 6つ目は、ループのたびにグループ1とグループ2の値が入れ替わります。
> 3回目のループで2回目のループを始めたときと同じキャプチャに戻るので、そこで終わります。

> **テストケース**: `quant_empty_iterations_by_bounds`
>
> * `/(?:(a|){1,3}b){2}/ =~ "bb"` => MATCH `[(0, 2), (1, 1)]` (onigmo=NO MATCH)
> * `/(?:(a|)+b){2}/ =~ "bb"` => MATCH `[(0, 2), (1, 1)]`
> * `/(?:a|^){3}/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=MATCH `[(0, 0)]`)
> * `/(?:a|^){2}/ =~ "a"` => MATCH `[(0, 1)]`
>
> この本体と文字列では同じ結果になるはずの書き換え (`{1,3}` と `+`、`{3}` と `{2}`) で、Onigmoでは結果が変わりました ([`empty_loop_check`](./onigmo_bugs/empty_loop_check.md))。

> **テストケース**: `quant_capture_of_fixed_count`
>
> * `/(1|^){3}/ =~ "1b"` => MATCH `[(0, 1), (0, 1)]` (onigmo=MATCH `[(0, 0), (1, 0)]`)
> * `/((?:1|(?<!\w))){2}/ =~ "1b"` => MATCH `[(0, 1), (0, 1)]` (onigmo=MATCH `[(0, 0), (1, 0)]`)
> * `/(1|^){1,3}/ =~ "1b"` => MATCH `[(0, 1), (0, 1)]`
>
> キャプチャの始まりが終わりより後ろになることはありません。
> 全体のマッチが違うのは、空のループの規則のためです ([`empty_loop_check`](./onigmo_bugs/empty_loop_check.md))。
> Onigmoでは、1つ目と2つ目のグループ1が、始まりが1、終わりが0になりました ([`capture_end_before_start`](./onigmo_bugs/capture_end_before_start.md))。
