---
translation: ../../en/spec/groups.md
translation_sha256: e04040e88960a64d44fef543567bab34355a7afeb0cdb83d0de65a69e58b9175
---
# 選択とグループ

このファイルは選択 (`|`) とグループ (キャプチャ、非キャプチャ、アトミック、非包含演算子) を説明します。
先読み・後読みは[アサーション](./assertions.md)、後方参照、部分式の呼び出し、条件分岐は[参照](./references.md)、フラグを付けたグループ (`(?i:...)` など) とコメント (`(?#...)`) は[フラグとスイッチ](./flags-and-switches.md)で説明します。

## 選択

`X|Y` は `X` か `Y` を読みます。
左の選択肢を先に試し、続きが失敗すれば、右の選択肢を試します ([マッチングの規則](./matching.md#バックトラック))。
空の選択肢は空の文字列を読みます。

`|` はパターンかグループの全体を区切ります。
`ab|cd` は `(?:ab)|(?:cd)` です。

> **テストケース**: `alt_simple`
>
> * `/a|ab/ =~ "ab"` => MATCH `[(0, 1)]`
> * `/ab|a/ =~ "ab"` => MATCH `[(0, 2)]`
> * `/ab|cd/ =~ "xcd"` => MATCH `[(1, 3)]`
> * `/a|/ =~ "b"` => MATCH `[(0, 0)]`
> * `/x(?:a|b|c)y/ =~ "xcy"` => MATCH `[(0, 3)]`

## キャプチャ

`(X)` は `X` を読み、読んだ範囲をキャプチャします。
キャプチャのグループには `(` の現れる順に1から番号が付きます。
キャプチャのグループは65535個まで書けます。
それより多いと、エラー `TOO_MANY_CAPTURE_GROUPS` です。

`(?<名前>X)` と `(?'名前'X)` は名前の付いたキャプチャです。
名前のあるグループにもほかのキャプチャと通しで番号が付きます。
同じ名前のグループをいくつも書けます。

パターンに名前の付いたグループがあると、名前のない `(X)` はキャプチャせず、`(?:X)` と同じになります。
そのパターンでは、番号による後方参照と部分式の呼び出し (`\1`、`\g<1>` など) は、エラー `NUMBERED_REF_WITH_NAMED_GROUPS` です ([参照](./references.md))。

名前は `>` (`'` で囲むときは `'`) で終わります。
名前には次のものを除いて、どんな文字の列も書けます。

- 空の名前: エラー `EMPTY_GROUP_NAME` です。
- 数字か `-` で始まる名前と、`+` と数字で始まる名前: 番号や相対の番号 (`\g<-1>`、`\g<+1>` など) と紛れるので、エラー `INVALID_GROUP_NAME` です。
  ここでの数字は参照で番号として読むASCIIの数字 (`0`〜`9`) です。
  全角の数字などで始まる名前は、参照で番号と紛れないので、書けます (`(?<１>x)\k<１>`)。
- エスケープしていない `)` を含む名前: `)` がグループを閉じるので、名前が閉じず、エラー `UNTERMINATED_GROUP_NAME` です (`(?<a)b>x)`)。

`+`、`-`、空白、記号、ASCIIの外の文字も、名前に書けます (`(?<dec-octet>x)`、`(?<a+>x)`、`(?<a b>x)`)。
末尾が `+` か `-` と数字の名前 (`a-1` など) も定義できます。
ただし、後方参照と条件分岐では、そのまま書くと名前とレベルとして読まれるので、符号をエスケープして指します (`(?<a-1>x)\k<a\-1>`。[参照](./references.md#名前の読み方))。

名前の中のエスケープは、名前の外と同じく文字を表し、その文字が名前に入ります ([文字](./characters.md#エスケープシーケンス))。
`(?<\x61>x)` の名前は `a`、`(?<a\)b>x)` の名前は `a)b` です。
参照 (`\k<名前>`、`\g<名前>` など) の名前の中のエスケープも同じです。

> **テストケース**: `capture_simple`
>
> * `/(a)(b)/ =~ "ab"` => MATCH `[(0, 2), (0, 1), (1, 2)]`
> * `/(a(b))/ =~ "ab"` => MATCH `[(0, 2), (0, 2), (1, 2)]`
> * `/(a)|(b)/ =~ "b"` => MATCH `[(0, 1), nil, (0, 1)]`
> * `/()/ =~ ""` => MATCH `[(0, 0), (0, 0)]`
> * `/(?:a)(b)/ =~ "ab"` => MATCH `[(0, 2), (1, 2)]`

> **テストケース**: `capture_group_count`
>
> * `/<PARENS*65536>/ =~ ""` => ERROR `TOO_MANY_CAPTURE_GROUPS` (onigmo=ERROR `"too many capture groups are specified"`)
>
> Rubyでは、32768個以上のグループもエラーです。

> **テストケース**: `capture_named`
>
> * `/(?<x>a)/ =~ "a"` => MATCH `[(0, 1), (0, 1)]`
> * `/(?'x'a)/ =~ "a"` => MATCH `[(0, 1), (0, 1)]`
> * `/(?<x>a)(?<x>b)/ =~ "ab"` => MATCH `[(0, 2), (0, 1), (1, 2)]`
> * `/(?<a-b>x)/ =~ "x"` => MATCH `[(0, 1), (0, 1)]`
> * `/(?<x>a)(b)/ =~ "ab"` => MATCH `[(0, 2), (0, 1)]`
> * `/(?<x>a)(b)\1/ =~ "aba"` => ERROR `NUMBERED_REF_WITH_NAMED_GROUPS` (onigmo=ERROR `"numbered backref/call is not allowed. (use name)"`)
> * `/(?<>a)/ =~ "a"` => ERROR `EMPTY_GROUP_NAME` (onigmo=ERROR `"group name is empty"`)
> * `/(?<1a>x)/ =~ "x"` => ERROR `INVALID_GROUP_NAME` (onigmo=ERROR `"invalid group name <1a>"`)
> * `/(?<-a>x)/ =~ "x"` => ERROR `INVALID_GROUP_NAME` (onigmo=ERROR `"invalid group name <-a>"`)
> * `/(?<+1>x)/ =~ "x"` => ERROR `INVALID_GROUP_NAME` (onigmo=MATCH `[(0, 1), (0, 1)]`)
> * `/(?'+1'x)/ =~ "x"` => ERROR `INVALID_GROUP_NAME` (onigmo=MATCH `[(0, 1), (0, 1)]`)
> * `/(?<１>x)\k<１>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid group name <１>"`)
> * `/(?<１>x)\g<１>/ =~ "xx"` => MATCH `[(0, 2), (1, 2)]` (onigmo=ERROR `"invalid group name <１>"`)
> * `/(?<\x61>x)\k<a>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"undefined name <a> reference"`)
> * `/(?<a\)b>x)\k<a\x29b>/ =~ "xx"` => MATCH `[(0, 2), (0, 1)]` (onigmo=ERROR `"invalid group name <a\)b>x)\k<a\x29b>>"`)
> * `/(?<+a>x)/ =~ "x"` => MATCH `[(0, 1), (0, 1)]`
> * `/(?<a b>x)/ =~ "x"` => MATCH `[(0, 1), (0, 1)]`
> * `/(?<a)b>x)/ =~ "x"` => ERROR `UNTERMINATED_GROUP_NAME` (onigmo=ERROR `"invalid group name <a)b>x)>"`)
>
> `+` と数字で始まる名前は、Onigmoでは書けました ([`group_names_like_numbers`](./onigmo_quirks/group_names_like_numbers.md))。
> 全角の数字で始まる名前は、Onigmoではエラーでした ([`non_ascii_digit_group_names`](./onigmo_quirks/non_ascii_digit_group_names.md))。
> 名前の中のエスケープは、Onigmoではエスケープした文字によって解釈されないことがありました ([`escapes_in_group_names`](./onigmo_bugs/escapes_in_group_names.md))。

グループの値はグループを出たときに、読んだ範囲になります。
グループに入るときは、値を消します。
グループの中から、そのグループへの後方参照は失敗します ([参照](./references.md))。
繰り返しの中のグループは最後のループで読んだ範囲になります。
グループを出たあとで続きが失敗し、バックトラックしたときは、値も元に戻ります ([マッチングの規則](./matching.md#バックトラック))。

> **テストケース**: `capture_values`
>
> * `/(a|b)*/ =~ "ab"` => MATCH `[(0, 2), (1, 2)]`
> * `/(?:(a)|b)*/ =~ "ab"` => MATCH `[(0, 2), (0, 1)]`
> * `/(a|ab)(c|bcd)(d*)/ =~ "abcd"` => MATCH `[(0, 4), (0, 1), (1, 4), (4, 4)]`
> * `/(a)|b/ =~ "b"` => MATCH `[(0, 1), nil]`
>
> 2つ目は、2回目のループでグループ1に入らないので、1回目のループの値が残ります。

## 非キャプチャのグループ

`(?:X)` は `X` を読みます。
キャプチャせず、選択や量指定子の範囲を区切るためだけに使います。

## アトミックなグループ

`(?>X)` は `X` の読み方を、最初に成功した読み方に決めます。
あとで続きが失敗しても、`X` のほかの読み方に戻りません。
`X` の中で行ったキャプチャは残ります。

> **テストケース**: `atomic_simple`
>
> * `/(?>a*)b/ =~ "aab"` => MATCH `[(0, 3)]`
> * `/(?>a*)a/ =~ "aa"` => NO MATCH
> * `/(?>a|ab)c/ =~ "abc"` => NO MATCH
> * `/(?>(a)|b)c/ =~ "ac"` => MATCH `[(0, 2), (0, 1)]`
>
> 2つ目は `a*` が2文字を読んだ読み方に決まるので、続く `a` が読めません。
> 3つ目は `a` を読んだ読み方に決まるので、`ab` を試しません。

## 非包含演算子

`(?~X)` はいまの位置から始まる範囲のうち、`X` のマッチを含まないものを読みます。
範囲が `X` のマッチを含むとは、範囲の中の位置 (範囲の両端を含む) から `X` を読み始め、範囲の終わりかその手前で読み終えられることです。
`X` の読み方はどれでもよく、選択肢の順や、量指定子がgreedyかreluctantかによりません。
空の範囲も、その位置で `X` が空の文字列にマッチすれば、`X` のマッチを含みます。
いちばん長い範囲を先に試し、続きが失敗すれば、1文字ずつ短い範囲を試します。

`X` は範囲を区切らずに、文字列の全体の上で読みます。
`X` の中のアンカーや先読みは、範囲の外の文字列も見ます。
`X` は含むかを確かめるだけなので、`X` の中で行ったキャプチャは残りません。

`X` がどの位置でも空の文字列にマッチする (`(?~)`、`(?~a*)` など) ときは、どの範囲も `X` のマッチを含むので、`(?~X)` はどこにもマッチしません。
`\z` や `\b` のように、空の文字列に特定の位置でだけマッチする `X` は、その位置を含む範囲だけを除きます。

後読みの中では、`(?~X)` はいまの位置で終わる範囲を後ろ向きに読みます。
`X` も後ろ向きに読みます。

> **テストケース**: `absence_simple`
>
> * `/(?~ab)/ =~ "aab"` => MATCH `[(0, 2)]`
> * `/(?~ab)/ =~ "abc"` => MATCH `[(0, 1)]`
> * `/(?~ab)b/ =~ "aab"` => MATCH `[(0, 3)]`
> * `/(?~ab)c/ =~ "aabc"` => MATCH `[(2, 4)]`
> * `/\A(?~abc)\z/ =~ "abab"` => MATCH `[(0, 4)]`
> * `/(?~a|b)/ =~ "cab"` => MATCH `[(0, 1)]`
>
> 3つ目はいちばん長い `aa` のあとに `b` が読めるので、そのまま成功します。
> 4つ目は位置0と1からは、`c` の手前までの範囲が `ab` を含むので失敗し、位置2から `b` を読みます。

> **テストケース**: `absence_any_reading`
>
> * `/\A(?~ab|a)/ =~ "ab"` => MATCH `[(0, 0)]` (onigmo=MATCH `[(0, 1)]`)
> * `/\A(?~a|ab)/ =~ "ab"` => MATCH `[(0, 0)]`
> * `/\A(?~a+)/ =~ "aab"` => MATCH `[(0, 0)]` (onigmo=MATCH `[(0, 1)]`)
> * `/\A(?~a+?)/ =~ "aab"` => MATCH `[(0, 0)]`
> * `/(?~abc|ab)/ =~ "abc"` => MATCH `[(0, 1)]` (onigmo=MATCH `[(0, 2)]`)
>
> 1つ目は、`a` の範囲も、`X` の2つ目の選択肢で読める `a` を含むので、空の範囲を読みます。
> 選択肢の順を入れ替えた2つ目と、量指定子をreluctantにした4つ目も、同じ範囲を読みます。
> Onigmoでは、選択肢の順や量指定子によって、`X` のマッチを含む範囲を読んでいました ([`absence_range_contains_x`](./onigmo_bugs/absence_range_contains_x.md))。

> **テストケース**: `absence_empty`
>
> * `/(?~)/ =~ "abc"` => NO MATCH (onigmo=MATCH `[(3, 3)]`)
> * `/(?~)/ =~ ""` => NO MATCH (onigmo=MATCH `[(0, 0)]`)
> * `/a(?~)/ =~ "a"` => NO MATCH (onigmo=MATCH `[(0, 1)]`)
> * `/a(?~)b/ =~ "ab"` => NO MATCH
> * `/(?~a*)/ =~ "bb"` => NO MATCH (onigmo=MATCH `[(2, 2)]`)
> * `/(?~.*)/ =~ "abcdef"` => NO MATCH (onigmo=MATCH `[(0, 3)]`)
>
> Onigmoでは、文字列の終わりでだけ、`X` を確かめずにマッチしていました ([`empty_absence_matches_at_end`](./onigmo_bugs/empty_absence_matches_at_end.md))。
> `(?~.*)` は、文字列の終わりの手前でも、`X` のマッチを含む範囲を読んでいました ([`absence_range_contains_x`](./onigmo_bugs/absence_range_contains_x.md))。

> **テストケース**: `absence_anchors`
>
> * `/(?~\z)/ =~ "ab"` => MATCH `[(0, 1)]` (onigmo=MATCH `[(0, 2)]`)
> * `/(?~$)/ =~ "ab"` => MATCH `[(0, 1)]` (onigmo=MATCH `[(0, 2)]`)
> * `/(?~\b)/ =~ "ab"` => MATCH `[(1, 1)]` (onigmo=MATCH `[(1, 2)]`)
>
> 1つ目は `ab` の全体が位置2の `\z` のマッチを含むので、`a` だけを読みます。
> 3つ目は、位置0から始まる範囲がどれも位置0の `\b` のマッチを含むので、位置1から試します。
> 位置1では、`b` まで読む範囲は位置2の `\b` のマッチを含み、空の範囲は含まないので、空の範囲を読みます。
> Onigmoでは、`X` の中のアンカーが、範囲の終わりを文字列の終わりとして見ていました ([`absence_sees_shortened_end`](./onigmo_quirks/absence_sees_shortened_end.md))。

> **テストケース**: `absence_captures`
>
> * `/(?~(a))/ =~ "bba"` => MATCH `[(0, 2), nil]` (onigmo=MATCH `[(0, 2), (2, 3)]`)
> * `/(?~(a))/ =~ "ba"` => MATCH `[(0, 1), nil]` (onigmo=MATCH `[(0, 1), (1, 2)]`)
>
> Onigmoでは、`X` の中のキャプチャが、マッチの範囲の外を指して残っていました ([`absence_capture_leaks`](./onigmo_bugs/absence_capture_leaks.md))。

> **テストケース**: `absence_backward`
>
> * `/(?<=\A(?~ab))c/ =~ "xac"` => MATCH `[(2, 3)]` (onigmo=ERROR `"invalid pattern in look-behind"`)
> * `/(?<=\A(?~ab))c/ =~ "abc"` => NO MATCH (onigmo=ERROR `"invalid pattern in look-behind"`)
>
> 後読みの中に非包含演算子を書けるのは、Narakuの拡張です ([`unrestricted_lookbehind`](./naraku_extensions/unrestricted_lookbehind.md))。
