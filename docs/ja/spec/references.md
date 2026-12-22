---
translation: ../../en/spec/references.md
translation_sha256: 05b1c966b4304fa792a94af0a612e8b09a6cba442de8369299545af7b93a8416
---
# 参照

このファイルはキャプチャのグループを参照する構文を説明します。
後方参照、部分式の呼び出し、条件分岐です。

## グループの指し方

参照はグループを次のどれかで指します。

- 番号: `1`、`2` など。
- 相対の番号: `-1` は参照の左にある直前のグループ、`+1` は参照の右にある直後のグループです。
  `-n`、`+n` はそこから数えた `n` 番目のグループです。
- 名前: `(?<名前>...)` で付けた名前です。

番号と相対の番号に書く数は、グループの数の上限と同じ65535までです。
それより大きいとき、`+n` で指すグループの番号が65535を超えるときは、エラー `TOO_LARGE_CAPTURE_NUMBER` です。

> **テストケース**: `reference_number_bound`
>
> * `/\k<65535>/ =~ ""` => ERROR `UNDEFINED_GROUP` (onigmo=ERROR `"invalid backref number/name"`)
> * `/\k<65536>/ =~ ""` => ERROR `TOO_LARGE_CAPTURE_NUMBER` (onigmo=ERROR `"invalid backref number/name"`)
> * `/\g<65536>/ =~ ""` => ERROR `TOO_LARGE_CAPTURE_NUMBER` (onigmo=ERROR `"undefined group <65536> reference"`)
> * `/\g<-65536>/ =~ ""` => ERROR `TOO_LARGE_CAPTURE_NUMBER` (onigmo=ERROR `"invalid backref number/name"`)
> * `/(?(65536)a)/ =~ ""` => ERROR `TOO_LARGE_CAPTURE_NUMBER` (onigmo=ERROR `"invalid backref number/name"`)
> * `/(a)\g<+65535>/ =~ "a"` => ERROR `TOO_LARGE_CAPTURE_NUMBER` (onigmo=ERROR `"undefined group <65535> reference"`)
>
> 1つ目の65535は番号として読めますが、そのグループがありません。
> 最後の `+65535` は参照の右の65535番目のグループで、その番号は65536です。

パターンに名前の付いたグループがあるときは、番号と相対の番号では指せません (エラー `NUMBERED_REF_WITH_NAMED_GROUPS`。[選択とグループ](./groups.md#キャプチャ))。
ただし、パターンの全体を呼ぶ `\g<0>` は、名前の付いたグループがあっても使えます。
ないグループを指すと、エラー `UNDEFINED_GROUP` です。

参照は参照より右にあるグループも指せます。
そのグループは繰り返しの次のループなどで値を持ちえます。

同じ名前のグループがいくつもあるときは、構文ごとに次のように扱います。

- 後方参照は、値のあるグループを番号の大きいほうから順に読んでみます ([後方参照](#後方参照))。
- 部分式の呼び出しでは指せません ([部分式の呼び出し](#部分式の呼び出し))。
- 条件分岐は、どれか1つに値があれば成り立ちます ([条件分岐](#条件分岐))。

マッチングの結果を名前で引くときは、値のあるグループのうち番号の最も大きいものです ([マッチングの規則](./matching.md#マッチングの結果))。

### 名前の読み方

後方参照 (`\k<...>`、`\k'...'`) と条件分岐 (`(?(<...>)...)`、`(?('...')...)`) は、終わりの記号 (`>` か `'`) まで読んでから、末尾にレベル ([レベル付きの後方参照](#レベル付きの後方参照)) があるかを見ます。
末尾が、エスケープを使わずに書いた `+` か `-` と数字なら、そこがレベルで、その前が名前です。
そうでなければ、`+` と `-` を含めて、全体が名前です。
`\k<a-1>` は名前 `a` のレベル -1、`\k<dec-octet>`、`\k<a+>`、`\k<a+1b>` はそれぞれ名前 `dec-octet`、`a+`、`a+1b` です。
読み方は書かれた文字だけで決まり、パターンにある名前によりません。

末尾が `+` か `-` と数字の名前 (`a-1` など) は、符号か数字をエスケープして指します (`\k<a\-1>`)。
名前の中のエスケープは文字を表し ([選択とグループ](./groups.md#キャプチャ))、エスケープで書いた文字はレベルとして読まないためです。
`\k<a\-1+0>` は名前 `a-1` のレベル +0 です。

部分式の呼び出し (`\g<...>`、`\g'...'`) はレベルを持たないので、末尾によらず全体が名前です (`\g<a-1>` は名前 `a-1` のグループを呼びます)。

> **テストケース**: `ref_names_with_signs`
>
> * `/(?<dec-octet>x)\k<dec-octet>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid group name <dec-octet>>"`)
> * `/(?<a+>x)\k<a+>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid group name <a+>>"`)
> * `/(?<a+1b>x)\k<a+1b>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid group name <a+1b>>"`)
> * `/(?<a-b>x)?(?('a-b')y|z)/ =~ "z"` => MATCH `[(0, 1), nil]` (onigmo=ERROR `"invalid group name <a-b')y|z)>"`)
> * `/(?<a-1>x)\k<a-1>/ =~ "xx"` => ERROR `UNDEFINED_GROUP` (onigmo=ERROR `"undefined name <a> reference"`)
> * `/(?<a-1>x)\k<a\-1>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"undefined name <a\> reference"`)
> * `/(?<a+1>x)\k<a+\x31>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid group name <a+\x31>>"`)
> * `/(?<a-1>x)\k<a\-1+0>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid group name <a\-1+0>>"`)
> * `/(?<a>x)(?<a-1>y)\k<a-1>/ =~ "xyy"` => NO MATCH
> * `/(?<a>x)(?<a-1>y)\k<a\-1>/ =~ "xyy"` => MATCH `[(0, 3), (0, 1), (1, 2)]` (onigmo=ERROR `"undefined name <a\> reference"`)
> * `/(?<a-1>x)\g<a-1>/ =~ "xx"` => MATCH `[(0, 2), (1, 2)]`
>
> 5つ目は、名前 `a` のグループがないのでエラーです。
> 9つ目は名前 `a` のレベル -1 で、深さ0より浅い深さがないので、マッチしません。
> Onigmoでは、名前の中の最初の `+` か `-` から後ろをレベルとして読んだので、`+` や `-` を含む名前を後方参照と条件分岐で指せませんでした ([`reference_names_cut_at_signs`](./onigmo_bugs/reference_names_cut_at_signs.md))。

## 後方参照

後方参照は指したグループの値の文字列を読みます。

| 構文 | 指すグループ |
|---|---|
| `\1`〜`\9` | その番号 |
| `\10` など、2桁以上の数字 | 番号が1000以下で、その番号のグループがあれば、その番号。そうでなければ後方参照ではない (下を見てください) |
| `\k<n>`、`\k'n'` | 番号 `n` |
| `\k<-n>`、`\k<+n>` | 相対の番号 |
| `\k<名前>`、`\k'名前'` | 名前 |

`\` のあとの2桁以上の数字は、続く数字をすべて1つの番号として読みます。
番号が1000以下で、その番号のグループがあれば、後方参照です。
番号が1000を超えるか、その番号のグループがなければ、次のように読みます。

- 先頭が `1` から `7` なら、8進数の数字を3桁まで読んで1バイトのエスケープにし ([文字](./characters.md#バイトのエスケープ))、残りの数字はそのままの文字です。
  たとえば `\18` は0x01と `8`、`\1234` は0x53と `4` です。
- 先頭が `8` か `9` なら、`\8` と `\9` はその数字の文字で、残りの数字もそのままの文字です (`\81` は `81`)。

たとえば、グループが1000個あれば、`\1000` はグループ1000への後方参照です。
グループが1001個あっても、`\1001` は後方参照ではなく、0x40 (`@`) と `1` です。

1桁の `\1`〜`\9` は常に後方参照で、そのグループがなければエラーです。

指したグループに値がないときは、後方参照は失敗します。
グループに入るときに値を消すので、グループの中からそのグループへの後方参照は失敗します。

名前で指した同じ名前のグループがいくつもあるときは、値のあるグループを番号の大きいほうから順に読んでみて、最初に読めたグループに決めます。
決めたあとで続きが失敗しても、ほかのグループに戻って読み直しません。
値のあるグループがないか、どれも読めなければ、後方参照は失敗します。
名前のないグループと番号の後方参照で書けば、アトミックグループで囲んだ選択と同じです (`(?<n>a)(?<n>b)\k<n>` は `(a)(b)(?>\2|\1)` と同じです)。

`i` のもとでは大文字・小文字を区別せずに読みます ([大文字・小文字を区別しないマッチ](./case-folding.md))。
後読みの中では後ろ向きに読みます。

> **テストケース**: `back_ref_simple`
>
> * `/(a)\1/ =~ "aa"` => MATCH `[(0, 2), (0, 1)]`
> * `/(a)\1/ =~ "ab"` => NO MATCH
> * `/(a)\k<1>/ =~ "aa"` => MATCH `[(0, 2), (0, 1)]`
> * `/(a)(b)\k<-1>/ =~ "abb"` => MATCH `[(0, 3), (0, 1), (1, 2)]`
> * `/(?<n>a)\k<n>/ =~ "aa"` => MATCH `[(0, 2), (0, 1)]`
> * `/(a)?\1b/ =~ "b"` => NO MATCH
> * `/(a\1)/ =~ "aa"` => NO MATCH
> * `/(a\1?){4}/ =~ "aaaaaa"` => MATCH `[(0, 4), (3, 4)]`
> * `/(a)\2/ =~ "a"` => ERROR `UNDEFINED_GROUP` (onigmo=ERROR `"invalid backref number/name"`)
> * `/\8/ =~ "8"` => ERROR `UNDEFINED_GROUP` (onigmo=ERROR `"invalid backref number/name"`)
>
> `(a\1?){4}` では、各ループでグループ1に入ったときに値が消えるので、`\1?` は何も読みません。

> **テストケース**: `back_ref_numbers`
>
> * `/\10/ =~ "\x08"` => MATCH `[(0, 1)]`
> * `/(a)\10/ =~ "a\x08"` => MATCH `[(0, 2), (0, 1)]`
> * `/\18/ =~ "\x018"` => MATCH `[(0, 2)]`
> * `/\1234/ =~ "S4"` => MATCH `[(0, 2)]`
> * `/\81/ =~ "81"` => MATCH `[(0, 2)]`
> * `/(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)\10/ =~ "abcdefghijj"` => MATCH `[(0, 11), (0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 6), (6, 7), (7, 8), (8, 9), (9, 10)]`
> * `/\A<PARENS*1000>\1000\z/ =~ "@0"` => NO MATCH
> * `/\A<PARENS*1001>\1001\z/ =~ ""` => NO MATCH
>
> `<PARENS*1000>` は `()` を1000個並べたものです。
> `\1000` は空のグループ1000への後方参照なので、`"@0"` にマッチしません。
> グループが1001個あっても、`\1001` は0x40 (`@`) と `1` なので、空の文字列にマッチしません。

> **テストケース**: `back_ref_forward`
>
> * `/\1(a)/ =~ "aa"` => NO MATCH
> * `/(?:\1b|(a))+/ =~ "aab"` => MATCH `[(0, 3), (0, 1)]`
> * `/(?:\k<+1>b|(a))+/ =~ "aab"` => MATCH `[(0, 3), (0, 1)]` (onigmo=ERROR `"undefined name <+1> reference"`)
> * `/(?:\k<n>b|(?<n>a))+/ =~ "aab"` => MATCH `[(0, 3), (0, 1)]` (onigmo=ERROR `"undefined name <n> reference"`)
>
> 右のグループを相対の番号と名前で指すのは、Narakuの拡張です ([`forward_and_relative_references`](./naraku_extensions/forward_and_relative_references.md))。

> **テストケース**: `back_ref_duplicate_names`
>
> * `/(?<n>a)(?<n>b)\k<n>/ =~ "aba"` => MATCH `[(0, 3), (0, 1), (1, 2)]`
> * `/(?<n>a)(?<n>b)\k<n>/ =~ "abb"` => MATCH `[(0, 3), (0, 1), (1, 2)]`
> * `/(?<n>a)(?<n>b)?\k<n>/ =~ "aa"` => MATCH `[(0, 2), (0, 1), nil]`
> * `/(?<n>a)|(?<n>b)\k<n>/ =~ "bb"` => MATCH `[(0, 2), nil, (0, 1)]`
> * `/(?<n>a)(?<n>aa)\k<n>/ =~ "aaaa"` => MATCH `[(0, 4), (0, 1), (1, 3)]`
> * `/(?<n>a)(?<n>aa)\k<n>ab/ =~ "aaaaab"` => NO MATCH
> * `/(a)(aa)(?>\2|\1)ab/ =~ "aaaaab"` => NO MATCH
>
> 1つ目は、`\k<n>` が番号の大きいグループ2 (`b`) を読めないので、グループ1 (`a`) を読みます。
> 6つ目は、`\k<n>` が位置3でグループ2 (`aa`) を読めるので、グループ2に決めます。
> 続く `ab` が失敗しても、グループ1に戻りません。
> 7つ目は、6つ目の `\k<n>` を番号とアトミックグループで書いたもので、結果も同じです。

グループの値は、そのグループを含む枝が失敗してバックトラックしたとき、元に戻ります。
値の始めと終わりの両方が戻ります。

> **テストケース**: `back_ref_restored_captures`
>
> * `/(a(?:a|\1))b/ =~ "aaab"` => MATCH `[(1, 4), (1, 3)]` (onigmo=MATCH `[(0, 4), (0, 3)]`)
> * `/(a|b|){2}aa/ =~ "aa"` => MATCH `[(0, 2), (0, 0)]` (onigmo=MATCH `[(0, 2), (1, 0)]`)
>
> 1つ目は、位置0からは `\1` がまだ値のないグループ1を指すので失敗し、位置1から `aab` を読みます。
> Onigmoでは、失敗した枝で設定したグループの終わりが残り、`\1` が `aa` を読んでいました。
> 2つ目は、Onigmoではグループの始めが終わりより後ろになっていました ([`failed_branch_keeps_captures`](./onigmo_bugs/failed_branch_keeps_captures.md))。

## 部分式の呼び出し

部分式の呼び出しは指したグループをその位置で読みます。

| 構文 | 呼ぶもの |
|---|---|
| `\g<0>`、`\g'0'` | パターンの全体 |
| `\g<n>`、`\g'n'` | 番号 `n` のグループ |
| `\g<-n>`、`\g<+n>` | 相対の番号のグループ |
| `\g<名前>`、`\g'名前'` | 名前のグループ |

呼ぶグループは1つに決まらなければならないので、同じ名前のグループがいくつもある名前を呼ぶと、エラー `AMBIGUOUS_SUBEXP_CALL` です。

呼ばれたグループのキャプチャは呼んだあとも残ります (呼び出しの前の値に戻しません)。
`(?<名前>...){0}` でグループを定義だけしておき、呼び出しで読んだ値を取り出せます。
呼ばれたグループの中の `i` などのフラグは、グループを書いた位置のものです。

呼び出しは再帰できます。
呼び出しの深さはパターンの始めを0として、呼び出しに入るたびに1つ深くなります。

> **テストケース**: `call_simple`
>
> * `/(a|b)\g<1>/ =~ "ab"` => MATCH `[(0, 2), (1, 2)]`
> * `/(a)\g<-1>/ =~ "aa"` => MATCH `[(0, 2), (1, 2)]`
> * `/(a)\g<+1>(b)/ =~ "abb"` => MATCH `[(0, 3), (0, 1), (2, 3)]`
> * `/(?<d>\d+){0}\g<d>-\g<d>/ =~ "12-34"` => MATCH `[(0, 5), (3, 5)]`
> * `/(?<a>x)(?i:\g<a>)/ =~ "xX"` => NO MATCH
> * `/\A(?<p>a\g<p>?b)\z/ =~ "aabb"` => MATCH `[(0, 4), (0, 4)]`
> * `/\A(?:a|b\g<0>c)\z/ =~ "bbacc"` => NO MATCH
> * `/(?<n>a)(?<n>b)\g<n>/ =~ "aba"` => ERROR `AMBIGUOUS_SUBEXP_CALL` (onigmo=ERROR `"multiplex definition name <n> call"`)
> * `/(?:(?<n>a)|b\g<0>c)/ =~ "bac"` => MATCH `[(0, 3), (1, 2)]`
>
> `\A(?:a|b\g<0>c)\z` は、呼んだパターンの全体の `\A` と `\z` が文字列の途中で成り立たないので、マッチしません。
> 最後は、名前の付いたグループがあるパターンで `\g<0>` を使えることを確かめます。

### 同じ位置での再帰

マッチングが呼び出しをたどって同じグループ (`\g<0>` ではパターンの全体) に、同じ位置で同じ向きに入り直しうるときは、エラー `RECURSION_AT_SAME_POSITION` です。
エラーの位置はその再帰になる呼び出しのうち、パターンで最初のものです。

入り直しうるかは文字列によらず、パターンの上で、次の規則で保守的に決めます。
この規則でエラーにならないパターンは、同じ位置での再帰が起きないので、マッチングが終わります。
逆に、この規則では入り直しうるとしても、実際のマッチングでは入り直さないパターンもあり、それもエラーです。
たとえば `((?!)\g<1>|b)` は、`(?!)` が必ず失敗するので実際には `\g<1>` に進みませんが、アサーションは成り立ちうるとするので、エラーです。

- 選択と条件分岐はどの枝も通りうるとし、アサーションはどれも成り立ちうるとします。
- 量指定子の中は、上限が0でなければ読みうるとします。
- 空文字列にマッチしうるものは文字を読まずに通れます。
  アサーション、`\K`、非包含演算子 `(?~X)`、下限が0の量指定子、空文字列にマッチしうるグループへの後方参照と呼び出し、空の文字列を含む文字クラス ([文字列のitem](./classes.md#文字列のitem-string_escapes)) です。
- 先読みの中は前向きに、後読みの中は後ろ向きに、いまの位置から読みます。
  先読み・後読みのあとは、位置が元に戻ります。
  `(?~X)` の `X` はいまの位置かその先から同じ向きに読みます。
- 後ろ向きに読むときは、並びを最後の要素から読みます。

呼び出しをたどって同じグループと向きに戻る道は、次のどちらかのとき、同じ位置に戻りうるとします。

- 文字を1つも読まずに通れる。
- 前向きにも後ろ向きにも文字を読みうる。
  何文字読むかは見積もらないので、前向きに読んだ分を後ろ向きに読んで戻りうるとします。

一つの向きにだけ文字を読む道は、たどるたびに位置が進むので、再帰の深さが文字列の長さで限られ、マッチングは終わります。
`(a\g<1>)` のようにどの道も再帰して終わりがないものも、エラーではなくマッチしないだけです。

マッチングが入りうるグループと向きだけを数えます。
`(?<a>x\g<a>|y)` は前向きには同じ位置に戻りませんが、後読みから呼ぶと後ろ向きに読むので戻ります。
`{0}` の中の呼び出しにはマッチングは入りません。

> **テストケース**: `call_recursion_at_same_position`
>
> * `/\g<0>/ =~ "a"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/(a|\g<1>)/ =~ "a"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/(a?\g<1>|b)/ =~ "b"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/((?=x)\g<1>|b)/ =~ "b"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/((?!)\g<1>|b)/ =~ "b"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/(?<a>(?=\g<a>)x)/ =~ "x"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/(?<a>\g<b>|x)(?<b>\g<a>y)/ =~ "xy"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/(a?)(\1\g<2>|b)/ =~ "b"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/(?<a>x\g<a>|y)(?<=\g<a>)/ =~ "xy"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"invalid pattern in look-behind"`)
> * `/(?<a>x(?<=(?=\g<a>)x))/ =~ "x"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"never ending recursion"`)
> * `/(*string_escapes)([a\q{}]\g<1>|b)/ =~ "b"` => ERROR `RECURSION_AT_SAME_POSITION` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/\A(a\g<1>|b)\z/ =~ "aab"` => MATCH `[(0, 3), (0, 3)]`
> * `/(a)(\1\g<2>|b)/ =~ "aaab"` => MATCH `[(0, 4), (0, 1), (1, 4)]`
> * `/(?<=\g<1>)(a)/ =~ "aa"` => MATCH `[(1, 2), (1, 2)]`
> * `/(?<a>(?<=x)y\g<a>|z)/ =~ "xyz"` => MATCH `[(1, 3), (1, 3)]`
> * `/(*string_escapes)([a\q{bc}]\g<1>|d)/ =~ "ad"` => MATCH `[(0, 2), (0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(a|(?:\g<1>){0}b)/ =~ "b"` => MATCH `[(0, 1), (0, 1)]` (onigmo=ERROR `"never ending recursion"`)
> * `/\A(a\g<1>)/ =~ "aaa"` => NO MATCH (onigmo=ERROR `"never ending recursion"`)
>
> `(a?)(\1\g<2>|b)` は、`\1` が空文字列でありうるので、エラーです。
> `(a)(\1\g<2>|b)` は、`\1` が必ず1文字を読むので、エラーではありません。
> `[a\q{}]` は空の文字列を含むので文字を読まずに通れ、エラーです。
> `[a\q{bc}]` は空の文字列を含まないので、必ず1文字以上を読みます。
> `(?<a>x(?<=(?=\g<a>)x))` は、`x` を前向きに読んだあと、後読みで `x` を後ろ向きに読んで戻り、先読みの中で同じ位置から `a` を呼びます。
> `(?<a>(?<=x)y\g<a>|z)` の後読みは、呼び出しの前に終わって位置が戻るので、道は前向きにだけ読みます。
> 最後の2つは、Onigmoではエラーでした。
> Onigmoはマッチングが入らない呼び出しも数え、終わりのない再帰もエラーにしていました ([`terminating_recursion`](./naraku_extensions/terminating_recursion.md))。

### レベル付きの後方参照

`\k<名前+n>`、`\k<名前-n>` (番号でも書けます) は、呼び出しの深さが参照の位置から `n` だけ違うところでのグループの値を読みます。
`\k<名前+0>` は、参照と同じ深さでの値です。
その深さでグループに値がなければ、後方参照は失敗します。
レベルは32ビットの符号付き整数に収まる範囲で書けます。
`+n` の `n` は2147483647まで、`-n` の `n` は2147483648まで書けます。
それより大きいと、エラー `TOO_LARGE_CAPTURE_DEPTH` です。
条件分岐のレベル ([条件分岐](#条件分岐)) も同じです。
同じ名前のグループがいくつもあるときは、その深さで値のあるグループを、名前の後方参照と同じく番号の大きいほうから順に読んでみます。

グループは値を呼び出しの深さごとに持ちます。
その深さで行ったキャプチャで更新し、バックトラックではほかの値と同じく元に戻します。
同じ深さの、前の呼び出しで行ったキャプチャも、その深さの値として残ります。

> **テストケース**: `back_ref_level`
>
> * `/\A(?<a>|.|(?:(?<b>.)\g<a>\k<b+0>))\z/ =~ "abcba"` => MATCH `[(0, 5), (0, 5), (1, 2)]`
> * `/(?<x>(?<b>a)|c){0}\g<x>\g<x>\k<b+1>/ =~ "aca"` => MATCH `[(0, 3), (1, 2), (0, 1)]`
> * `/(?<x>(?<b>a)|c){0}\g<x>\g<x>\k<b+1>/ =~ "acc"` => NO MATCH
> * `/(?<x>.)\g<x>\k<x+0>/ =~ "aba"` => MATCH `[(0, 3), (1, 2)]` (onigmo=NO MATCH)
> * `/(?<x>a)\k<x+1>/ =~ "aa"` => NO MATCH
> * `/(?<x>(?<a>a)|(?<a>b)){0}(?<a>c)\g<x>\k<a+0>/ =~ "cac"` => MATCH `[(0, 3), (1, 2), (1, 2), nil, (0, 1)]`
> * `/(?<x>(?<a>a)|(?<a>b)){0}(?<a>c)\g<x>\k<a+1>/ =~ "caa"` => MATCH `[(0, 3), (1, 2), (1, 2), nil, (0, 1)]`
> * `/(?<x>(?<a>a)(?<a>b)){0}\g<x>\k<a+1>/ =~ "aba"` => MATCH `[(0, 3), (0, 2), (0, 1), (1, 2)]` (onigmo=NO MATCH)
>
> 1つ目は再帰の各深さで `b` を同じ深さの `\k<b+0>` で読み、回文にマッチします。
> 2つ目は、2回目の呼び出しは `b` を設定しませんが、深さ1の値として1回目の呼び出しの `a` が残ります。
> 4つ目は深さ0のグループ `x` の値 (`a`) を読みます。
> グループ `x` の値は、呼び出しが上書きした `b` です。
> Onigmoではマッチしませんでした ([`level_reference_after_call`](./onigmo_bugs/level_reference_after_call.md))。
> 6つ目と7つ目では、名前 `a` のグループが3つあります。
> 深さ0で値があるのはグループ4 (`c`)、深さ1で値があるのは呼び出しの中のグループ2 (`a`) なので、`\k<a+0>` は `c` を、`\k<a+1>` は `a` を読みます。
> 8つ目では、深さ1で値のあるグループ3 (`b`) を読めないので、グループ2 (`a`) を読みます。
> Onigmoは、その深さで最も新しく設定された値だけを読み、ほかのグループを試しませんでした ([`level_reference_after_call`](./onigmo_bugs/level_reference_after_call.md))。

> **テストケース**: `back_ref_level_bound`
>
> * `/(?<x>a)\k<x+1001>/ =~ "aa"` => NO MATCH
> * `/(?<x>a)\k<x+2147483647>/ =~ "aa"` => NO MATCH
> * `/(?<x>a)\k<x+2147483648>/ =~ "aa"` => ERROR `TOO_LARGE_CAPTURE_DEPTH` (onigmo=ERROR `"too big number"`)
> * `/(?<x>a)\k<x-2147483648>/ =~ "aa"` => NO MATCH (onigmo=ERROR `"too big number"`)
> * `/(?<x>a)\k<x-2147483649>/ =~ "aa"` => ERROR `TOO_LARGE_CAPTURE_DEPTH` (onigmo=ERROR `"too big number"`)
> * `/(?<x>a)(?(<x+2147483648>)b)/ =~ "ab"` => ERROR `TOO_LARGE_CAPTURE_DEPTH` (onigmo=ERROR `"too big number"`)
>
> 大きいレベルも書けますが、その深さの値がないので、マッチしません。

## 条件分岐

`(?(条件)X|Y)` は、条件のグループに値があれば `X` を、なければ `Y` を読みます。
`(?(条件)X)` は、`Y` が空のものです。
枝の中のグループの `|` は条件分岐の区切りでないので、グループで包んだ選択 (`(?:a|b)`) は1つの枝です。
枝が3つ以上あると、エラー `TOO_MANY_CONDITIONAL_BRANCHES` です。

| 条件 | 指すグループ |
|---|---|
| `(1)` | 番号 |
| `(-1)`、`(+1)` | 相対の番号 |
| `(<名前>)`、`('名前')` | 名前 |
| `(1+0)`、`(<名前-1>)` など | レベル付き (番号、相対の番号、名前のどれにも付けられます) |

同じ名前のグループがいくつもあるときは、どれか1つに値があれば条件は成り立ちます。
レベル付きの条件は、レベル付きの後方参照と同じ深さでのグループの値を見て、その深さで値があれば成り立ちます ([レベル付きの後方参照](#レベル付きの後方参照))。

> **テストケース**: `conditional_simple`
>
> * `/(a)?(?(1)b|c)/ =~ "ab"` => MATCH `[(0, 2), (0, 1)]`
> * `/(a)?(?(1)b|c)/ =~ "c"` => MATCH `[(0, 1), nil]`
> * `/(a)?(?(1)b)/ =~ "x"` => MATCH `[(0, 0), nil]`
> * `/(?<n>a)?(?(<n>)b|c)/ =~ "c"` => MATCH `[(0, 1), nil]`
> * `/(?<n>a)?(?('n')b|c)/ =~ "ab"` => MATCH `[(0, 2), (0, 1)]`
> * `/(?(1)b|c)(a)/ =~ "ca"` => MATCH `[(0, 2), (1, 2)]`
> * `/(a)?(?(1)b|c|d)/ =~ "c"` => ERROR `TOO_MANY_CONDITIONAL_BRANCHES` (onigmo=ERROR `"invalid conditional pattern"`)

> **テストケース**: `conditional_level`
>
> * `/(a)(?(1+0)b|c)/ =~ "ab"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid char in group name <1+0>"`)
> * `/(?<n>a)(?(<n-1>)b|c)/ =~ "ac"` => MATCH `[(0, 2), (0, 1)]` (onigmo=NO MATCH)
> * `/(?<x>(?<n>a)|c){0}\g<x>(?(<n+1>)b|d)/ =~ "ab"` => MATCH `[(0, 2), (0, 1), (0, 1)]`
> * `/(?<x>(?<n>a)|c){0}\g<x>(?(<n+0>)b|d)/ =~ "ad"` => MATCH `[(0, 2), (0, 1), (0, 1)]` (onigmo=NO MATCH)
>
> 2つ目は、深さ0より1つ浅い深さがないので、グループ `n` にその深さの値がなく、`c` を読みます。
> 4つ目は、グループ `n` の値は深さ1の呼び出しの中で設定されたもので、深さ0には値がないので、`d` を読みます。
> Onigmoは `<...>` で囲んだ条件のレベルを読み捨てて、グループに値があるかだけを見ていました。
> 囲まない番号の条件にはレベルを書けませんでした ([`level_ignored_in_conditions`](./onigmo_bugs/level_ignored_in_conditions.md))。

> **テストケース**: `conditional_relative`
>
> * `/(a)(?(-1)b|c)/ =~ "ab"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid conditional pattern"`)
> * `/(?(+1)b|c)(a)/ =~ "ca"` => MATCH `[(0, 2), (1, 2)]` (onigmo=ERROR `"invalid conditional pattern"`)
>
> 相対の番号の条件はNarakuの拡張です ([`forward_and_relative_references`](./naraku_extensions/forward_and_relative_references.md))。

> **テストケース**: `conditional_duplicate_names`
>
> * `/(?<n>a)?(?<n>b)?(?(<n>)yes|no)/ =~ "byes"` => MATCH `[(0, 4), nil, (0, 1)]` (onigmo=NO MATCH)
> * `/(?<n>a)?(?<n>b)?(?(<n>)yes|no)/ =~ "ayes"` => MATCH `[(0, 4), (0, 1), nil]`
> * `/(?<n>a)?(?<n>b)?(?(<n>)yes|no)/ =~ "no"` => MATCH `[(0, 2), nil, nil]`
>
> Onigmoでは左端のグループだけを見ていました ([`duplicate_names_resolution`](./onigmo_bugs/duplicate_names_resolution.md))。

> **テストケース**: `conditional_group_branch`
>
> * `/(a)(?(1)(?:b|c))/ =~ "ac"` => MATCH `[(0, 2), (0, 1)]` (onigmo=NO MATCH)
>
> Onigmoでは、`(?(1)(?:b|c))` が `(?(1)b|c)` として読まれていました ([`conditional_branch_misparse`](./onigmo_bugs/conditional_branch_misparse.md))。
