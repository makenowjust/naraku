---
translation: ../../en/spec/classes.md
translation_sha256: 74dfa2480b7e994c6a8b472c084bffde66b1c70fc2e6eb73af238a0bf8aff319
---
# 文字クラス

このファイルは文字の集合の1文字を読む構文を説明します。
文字クラス (`[...]`)、文字タイプ (`\w` など)、POSIXブラケット (`[:alpha:]` など)、プロパティ (`\p{...}`) です。
`(*string_escapes)` のもとの文字列のitemと、`(*class_sets)` のもとで文字クラスを文字列を含む集合として扱う規則も、ここで説明します。

`i` フラグのもとで、集合がどの文字や文字列にマッチするかは、[大文字・小文字を区別しないマッチ](./case-folding.md)で説明します。
このファイルの説明は、`i` フラグがないときのものです。

文字の集合を読む部分は、いまの位置の1文字が集合に含まれていれば、その1文字を読みます。
後ろ向きに読むときは、いまの位置で終わる1文字です。
文字が集合に含まれるかは、その位置で効いているcharsetで決まります ([エンコーディング](./encoding.md))。

## 文字クラス

`[...]` は中に並べたitemの和集合です。
`[^...]` はその補集合です。

itemには次のものを書けます。

- 文字: 文字リテラルと、文字を表すエスケープ ([文字](./characters.md))。
  デフォルトでは、`\u{61 62}` のように複数の文字を書いたエスケープは、その文字がそれぞれ1つのitemです ([文字](./characters.md#unicodeのエスケープ))。
- 文字列: `(*string_escapes)` のもとで、複数の文字を書いたエスケープ、名前の付いた文字の列、`\q{...}` (下の[文字列のitem](#文字列のitem-string_escapes))。
- 範囲: `a-z` のように、2つの文字を `-` でつないだもの。
  両端を含むコードの範囲です。
- 文字タイプ、POSIXブラケット、プロパティ。
- 入れ子の文字クラス: `[a[b-d]]` など。
- 積集合: `[a-z&&[^aeiou]]` のように、`&&` の両側の積集合です。
  `&&` はほかのitemより弱く結びつきます。

`&&` の両側には、それぞれ1つ以上のitemが要ります。
空の側があれば (`[a&&]`、`[&&a]`、`[a&&&&b]`)、エラー `EMPTY_CHAR_CLASS_OPERAND` です。
`[a&&b&&c]` のように続けた `&&` は、すべての側の積集合です。
`[^...]` の否定は、`&&` を含む全体の補集合です (`[^a&&b]` は `a` と `b` の積集合の補集合)。

`[` の直後の `]` (否定なら `[^` の直後) は文字の `]` です。
`-` は範囲の形にならない位置 (先頭や末尾) では、文字の `-` です。

> **テストケース**: `class_simple`
>
> * `/[abc]/ =~ "xb"` => MATCH `[(1, 2)]`
> * `/[abc]/ =~ "x"` => NO MATCH
> * `/[^abc]/ =~ "ax"` => MATCH `[(1, 2)]`
> * `/[^abc]/ =~ "\n"` => MATCH `[(0, 1)]`
> * `/[a-c]/ =~ "xb"` => MATCH `[(1, 2)]`
> * `/[あ-う]/ =~ "い"` => MATCH `[(0, 3)]`
> * `/[]a]/ =~ "]"` => MATCH `[(0, 1)]` (onigmo/prism=ERROR `"empty char-class"`)
> * `/[^]a]/ =~ "]b"` => MATCH `[(1, 2)]`
> * `/[a-]/ =~ "-"` => MATCH `[(0, 1)]`
> * `/[-a]/ =~ "-"` => MATCH `[(0, 1)]`
>
> `[^...]` は改行にもマッチします。
> 7つ目は、Rubyの正規表現リテラルでは、Prismでエラーでした ([`prism_class_starting_with_bracket`](./onigmo_bugs/prism_class_starting_with_bracket.md))。

> **テストケース**: `class_leading_bracket`
>
> * `/[]]/ =~ "]"` => MATCH `[(0, 1)]` (onigmo/prism=ERROR `"empty char-class"`)
> * `/[]-a]/ =~ "^"` => MATCH `[(0, 1)]` (onigmo/prism=ERROR `"empty char-class"`)
> * `/[a[]b]]/ =~ "]"` => MATCH `[(0, 1)]` (onigmo/prism=ERROR `"empty char-class"`)
> * `/[^]]/ =~ "]"` => NO MATCH
>
> 2つ目は、`]` から `a` までの範囲です。
> 3つ目は、入れ子のクラスの `[` の直後の `]` です。
> 最初の3つは、Rubyの正規表現リテラルでは、Prismが `[]` を空の文字クラスと読み、エラーにしていました ([`prism_class_starting_with_bracket`](./onigmo_bugs/prism_class_starting_with_bracket.md))。

> **テストケース**: `class_nested_and_intersection`
>
> * `/[a[b-d]]/ =~ "c"` => MATCH `[(0, 1)]`
> * `/[a-z&&[^aeiou]]/ =~ "ab"` => MATCH `[(1, 2)]`
> * `/[a-z&&[^aeiou]]/ =~ "a"` => NO MATCH
> * `/[a-z&&b-y&&c-x]/ =~ "bc"` => MATCH `[(1, 2)]`
> * `/[^a-z&&b]/ =~ "b"` => NO MATCH
> * `/[^a-z&&b]/ =~ "a"` => MATCH `[(0, 1)]`
> * `/[a&&]/ =~ "a"` => ERROR `EMPTY_CHAR_CLASS_OPERAND` (onigmo=NO MATCH)
> * `/[&&a]/ =~ "a"` => ERROR `EMPTY_CHAR_CLASS_OPERAND` (onigmo=NO MATCH)
>
> `[^a-z&&b]` は `[a-z&&b]` (つまり `b`) の補集合です。
> 空の側は、Onigmoでは空の集合として読まれ、`[a&&]` は何にもマッチしませんでした ([`empty_class_operand`](./onigmo_quirks/empty_class_operand.md))。

範囲の両端は1つの文字でなければなりません。
始まりが終わりより大きい範囲は、エラー `CHAR_CLASS_RANGE_OUT_OF_ORDER` です。
端に文字タイプや入れ子のクラスを書いたものはエラーです。

> **テストケース**: `class_range_errors`
>
> * `/[z-a]/ =~ "a"` => ERROR `CHAR_CLASS_RANGE_OUT_OF_ORDER` (onigmo=ERROR `"empty range in char class"`)
> * `/[a-\w]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"char-class value at end of range"`)
> * `/[a-[b]]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=NO MATCH)
>
> `[a-[b]]` は、Onigmoではエラーにならず別の集合になっていました ([`range_with_nested_class`](./onigmo_bugs/range_with_nested_class.md))。

### 範囲と入れ子のクラス

入れ子のクラスのすぐあとの `-` は、その入れ子のクラスの前に1文字がなければ、範囲の形にならず、文字の `-` です。
入れ子のクラスを続けて書いたときは、その並びの前で決めます。
前に1文字がないのは、並びが文字クラスの先頭 (`[^` の直後と、`&&` などの集合演算子の直後を含む) にあるときと、並びの前が範囲のときです。
`[[ab]-c]` は `a`、`b`、`-`、`c` の和集合で、`[x-y[ab]-c]` は `x-y`、`a`、`b`、`-`、`c` の和集合です。
文字の `-` のあとは、ほかのitemのあとと同じく読みます (`[[ab]-c-e]` の `c-e` は範囲)。

並びの前がそのほかのitem (文字、文字列、文字タイプ、POSIXブラケット、プロパティ) のときは、`-` は範囲の形で、始まりが入れ子のクラスなので、エラー `INVALID_CHAR_CLASS_RANGE` です (`[x[ab]-c]`、`[\w[ab]-c]`)。
入れ子のクラスが `-` の右にある形 (`[a-[bc]]`) も、同じくエラーです。

`(*strict_class_ranges)` のもとでは、入れ子のクラスのすぐあとの `-` も範囲の形で、エラー `INVALID_CHAR_CLASS_RANGE` です ([フラグとスイッチ](./flags-and-switches.md#スイッチ))。
`[[ab]-]` のように、`-` が範囲の形にならない位置 (末尾など) にあるときは、スイッチのもとでも文字の `-` です。

`(*class_sets)` のもとでも同じ規則です。
`-` が2つ続く `--` は差集合の演算子なので、この規則の `-` になりません (`[[ab]--[b]]` は `a`)。

> **テストケース**: `class_range_after_nested_class`
>
> * `/[[ab]-c]/ =~ "-"` => MATCH `[(0, 1)]`
> * `/[[ab]-c]/ =~ "xb"` => MATCH `[(1, 2)]`
> * `/[[x][ab]-c]/ =~ "-"` => MATCH `[(0, 1)]`
> * `/[x-y[ab]-c]/ =~ "-"` => MATCH `[(0, 1)]`
> * `/[[ab]-c-e]/ =~ "d"` => MATCH `[(0, 1)]`
> * `/[[[:alnum:]]-_.]/ =~ "-"` => MATCH `[(0, 1)]`
> * `/[^[ab]-c]/ =~ "-"` => NO MATCH
> * `/[a-z&&[b]-c]/ =~ "c"` => MATCH `[(0, 1)]`
> * `/[a-z&&[b]-c]/ =~ "a"` => NO MATCH
> * `/(*class_sets)[[ab]-c]/ =~ "-"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[[ab]--[b]]/ =~ "b"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> `[[ab]-c-e]` の `c-e` は範囲です。
> `[a-z&&[b]-c]` の `[b]` は、`&&` の右の側の先頭にあります。
> Onigmoも、ここに挙げた `-` を文字として読んでいました ([`range_with_nested_class`](./onigmo_bugs/range_with_nested_class.md))。

> **テストケース**: `class_range_after_nested_class_errors`
>
> * `/[a[xyz]-c]/ =~ "b"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=MATCH `[(0, 1)]`)
> * `/[x[ab]-c]/ =~ "x"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"empty range in char class"`)
> * `/[-[ab]-c]/ =~ "-"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=MATCH `[(0, 1)]`)
> * `/[\w[ab]-c]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"unmatched range specifier in char-class"`)
> * `/[[:digit:][ab]-c]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"unmatched range specifier in char-class"`)
> * `/[\w-_]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"unmatched range specifier in char-class"`)
> * `/[[:alnum:]-_]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"unmatched range specifier in char-class"`)
> * `/(*strict_class_ranges)[[ab]-c]/ =~ "-"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_class_ranges)[[[:alnum:]]-_.]/ =~ "-"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_class_ranges)[[ab]-]/ =~ "-"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?:(*strict_class_ranges)a)[[ab]-c]/ =~ "a-"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> Onigmoは、入れ子のクラスの前が1文字のとき、入れ子のクラスを飛ばして、その文字と `-` の右の文字で範囲を作っていました (`[a[xyz]-c]` は `a-c` と `x`、`y`、`z`、`[-[ab]-c]` は `-` から `c` までと `a`、`b`)。
> 最後のパターンの文字クラスは、スイッチのあるグループの外にあります。
> `(*strict_class_ranges)` はNarakuの拡張です ([`switches`](./naraku_extensions/switches.md))。

### 重なったitemの警告

文字クラスのitemが、同じ和集合の中でそれより前に書いたitemと同じ文字を含むと、Narakuは警告を返します。
警告は重なったitemごとに1つで、場所はそのitemです (`[aaa]` は2つ目と3つ目の `a` の2つ)。
マッチングの結果は変わりません。

比べるのは、itemが含む文字です。

- 文字はその文字、範囲は両端を含む範囲の文字です。
- 文字タイプ、POSIXブラケット、プロパティは、その集合です。
  否定のもの (`\W`、`[:^alpha:]`、`\P{...}`) は補集合です。
- 入れ子の文字クラスは1つのitemで、その集合を比べます。
  入れ子の文字クラスの中のitemどうしは、その中で比べます (`[[a][a]]` は2つ目の `[a]`、`[[aa]]` は2つ目の `a`)。
- 文字列のitemのうち、2文字以上の文字列と空の文字列は文字を含みません。

書く順によりません。
`[a-ca]` も `[ba-c]` も、2つ目のitemで警告を返します。
範囲は端の1文字が重なっても警告を返し (`[a-bb-c]`)、隣り合うだけ (`[a-bc-d]`) なら返しません。

集合演算 (`&&`、`(*class_sets)` のもとの `--` と `~~`) の両側は比べず、それぞれの側の中で比べます。
`[a-z&&a]` は警告を返さず、`[aa&&b]` は2つ目の `a` で返します。
`[^...]` の中のitemも比べます (`[^aa]`)。

`i` フラグのもとでも、case foldingで広げる前の、書いたとおりの文字で比べます。
`/[aA]/i` は警告を返さず、`/[aa]/i` は2つ目の `a` で返します。

文字タイプなどの集合は、パターンのエンコーディングとcharsetのものです。
エンコーディングが固定されていないパターンでは、US-ASCIIのcharsetの集合です ([エンコーディング](./encoding.md))。

パターンだけで決まるエラー ([エンコーディングの自動の固定](./encoding.md#エンコーディングの自動の固定)) があるときは、この警告を返しません。
マッチングのエンコーディングごとに決まるエラーは、警告を変えません (`/(*class_sets)[^[:alpha:]][aa]/i` はUTF-8の文字列にはエラーで、警告を返します)。

> **テストケース**: `class_overlapping_items`
>
> * `/[aaa]/ =~ "a"` => MATCH `[(0, 1)]`
> * `/[a-cb-d]/ =~ "d"` => MATCH `[(0, 1)]`
> * `/[ba-c]/ =~ "c"` => MATCH `[(0, 1)]`
> * `/[a-bc-d]/ =~ "c"` => MATCH `[(0, 1)]`
> * `/[\wa]/ =~ "a"` => MATCH `[(0, 1)]`
> * `/[\d\d]/ =~ "1"` => MATCH `[(0, 1)]`
> * `/[[:alpha:][:alnum:]]/ =~ "1"` => MATCH `[(0, 1)]`
> * `/[\w\W]/ =~ "-"` => MATCH `[(0, 1)]`
> * `/[[a][a]]/ =~ "a"` => MATCH `[(0, 1)]`
> * `/[a-z&&a]/ =~ "a"` => MATCH `[(0, 1)]`
> * `/[aa&&b]/ =~ "a"` => NO MATCH
> * `/[aA]/i =~ "a"` => MATCH `[(0, 1)]`
> * `/[い-えあ-う]/ =~ "え"` => MATCH `[(0, 3)]`
>
> 警告を返すのは、`[aaa]` の2つ目と3つ目の `a`、`[a-cb-d]` の `b-d`、`[ba-c]` の `a-c`、`[\wa]` の `a`、`[\d\d]` の2つ目の `\d`、`[[:alpha:][:alnum:]]` の `[:alnum:]`、`[[a][a]]` の2つ目の `[a]`、`[aa&&b]` の2つ目の `a`、`[い-えあ-う]` の `あ-う` です。
> `[a-bc-d]`、`[\w\W]`、`[a-z&&a]`、`/[aA]/i` は警告を返しません。
> Onigmoは、書く順、エンコーディング、入れ子によって、重なったitemに警告を出さないことがあります ([`duplicate_range_warning_missed`](./onigmo_bugs/duplicate_range_warning_missed.md))。

## 文字タイプ

| 文字タイプ | 集合 |
|---|---|
| `\w` | 単語の文字 (`Word`) |
| `\d` | 10進数の数字 (`Digit`) |
| `\s` | 空白 (`Space`) |
| `\h` | 16進数の数字 (`0-9a-fA-F`) |

`\W`、`\D`、`\S`、`\H` はそれぞれの補集合です。

`\w`、`\d`、`\s` は、デフォルトとフラグ `a` のもとではASCIIの文字だけを含み、フラグ `u` のもとではASCIIの外の文字も含みます。
`\h` は常にASCIIの文字だけです。

> **テストケース**: `char_type_simple`
>
> * `/\w/ =~ "-a"` => MATCH `[(1, 2)]`
> * `/\w/ =~ "_"` => MATCH `[(0, 1)]`
> * `/\d/ =~ "a1"` => MATCH `[(1, 2)]`
> * `/\s/ =~ "a\t"` => MATCH `[(1, 2)]`
> * `/\h/ =~ "xF"` => MATCH `[(1, 2)]`
> * `/\W/ =~ "a-"` => MATCH `[(1, 2)]`
> * `/\D/ =~ "1a"` => MATCH `[(1, 2)]`

> **テストケース**: `char_type_ascii`
>
> * `/\w/ =~ "あ"` => NO MATCH
> * `/(?u)\w/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/\d/ =~ "١"` => NO MATCH
> * `/(?u)\d/ =~ "١"` => MATCH `[(0, 2)]`
> * `/\W/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/(?u)\h/ =~ "Ａ"` => NO MATCH
> * `/(?u)\w/ =~ "²"` => NO MATCH (onigmo=MATCH `[(0, 2)]`)
> * `/(?u)\W/ =~ "²"` => MATCH `[(0, 2)]` (onigmo=NO MATCH)
>
> Onigmoでは、文字クラスの外の `(?u)\w` が `²` に一致し、`(?u)\W` が一致しませんでした ([`latin1_numbers_as_word`](./onigmo_bugs/latin1_numbers_as_word.md))。

## POSIXブラケット

文字クラスの中の `[:名前:]` はPOSIXの文字の集合です。
`[:^名前:]` はその補集合です。

| 名前 | 集合 |
|---|---|
| `alnum` | 英字と数字 |
| `alpha` | 英字 |
| `ascii` | ASCIIの文字 |
| `blank` | 空白とタブ |
| `cntrl` | 制御文字 |
| `digit` | 10進数の数字 |
| `graph` | 空白以外の印字できる文字 |
| `lower` | 小文字 |
| `print` | 印字できる文字 |
| `punct` | 句読点 |
| `space` | 空白 |
| `upper` | 大文字 |
| `word` | 単語の文字 |
| `xdigit` | 16進数の数字 |

名前は、`[:` (否定なら `[:^`) のあとから、最初の `:]` の前までです。
このテーブルにない名前は、長さによらずエラー `INVALID_POSIX_BRACKET_NAME` です。
`[[:a:b:]]` の名前は `a:b` で、エラーです。

> **テストケース**: `posix_bracket_unknown_name`
>
> * `/[[:foo:]]/ =~ "a"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=ERROR `"invalid POSIX bracket type"`)
> * `/[[:^foo:]]/ =~ "a"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=ERROR `"invalid POSIX bracket type"`)
> * `/[[:abcdefghijklmnopqrst:]]/ =~ "a]"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=ERROR `"invalid POSIX bracket type"`)
> * `/[[:abcdefghijklmnopqrstu:]]/ =~ "a]"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=MATCH `[(0, 2)]`)
> * `/[[:^abcdefghijklmnopqrstu:]]/ =~ "a]"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=MATCH `[(0, 2)]`)
> * `/[[:a:b:]]/ =~ "a]"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=MATCH `[(0, 2)]`)
> * `/[[:^a:b:]]/ =~ "a]"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=MATCH `[(0, 2)]`)
> * `/[[:alpha:b:]]/ =~ "a]"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=ERROR `"invalid POSIX bracket type"`)
>
> Onigmoは、21文字以上の知らない名前や、`:` を含む知らない名前の `[:...:]` を、文字の並びとして読みました ([`unknown_posix_bracket_names_as_characters`](./onigmo_quirks/unknown_posix_bracket_names_as_characters.md))。

名前が空の `[::]` と `[:^:]` は、エラー `EMPTY_POSIX_BRACKET_NAME` です。

> **テストケース**: `posix_bracket_empty_name`
>
> * `/[[::]]/ =~ "a"` => ERROR `EMPTY_POSIX_BRACKET_NAME` (onigmo=ERROR `"invalid POSIX bracket type"`)
> * `/[[:^:]]/ =~ "a"` => ERROR `EMPTY_POSIX_BRACKET_NAME` (onigmo=ERROR `"invalid POSIX bracket type"`)

名前の中のエスケープは、名前の外と同じく文字を表し、その文字が名前に入ります ([文字](./characters.md#エスケープシーケンス))。
`[:\x61lpha:]` は `[:alpha:]` です。
グループの名前の中のエスケープと同じです ([選択とグループ](./groups.md#キャプチャ))。

> **テストケース**: `posix_bracket_escape_in_name`
>
> * `/[[:\x61lpha:]]/ =~ "1a"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid POSIX bracket type"`)
> * `/[[:^\x61lpha:]]/ =~ "a1"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid POSIX bracket type"`)
> * `/[[:\u0061lpha:]]/ =~ "1a"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid POSIX bracket type"`)
> * `/[[:\x66oo:]]/ =~ "a"` => ERROR `INVALID_POSIX_BRACKET_NAME` (onigmo=ERROR `"invalid POSIX bracket type"`)
>
> Onigmoは、名前の中のエスケープを文字として読まず、エラーにしました ([`escapes_in_posix_bracket_names`](./onigmo_quirks/escapes_in_posix_bracket_names.md))。

文字クラスの中の `[.文字.]` と `[=文字=]` (POSIXのcollating elementとequivalence class) は、サポートせず、エラー `UNSUPPORTED_POSIX_BRACKET` です。

> **テストケース**: `posix_bracket_unsupported`
>
> * `/[[.a.]]/ =~ "a"` => ERROR `UNSUPPORTED_POSIX_BRACKET` (onigmo=MATCH `[(0, 1)]`)
> * `/[[=a=]]/ =~ "a"` => ERROR `UNSUPPORTED_POSIX_BRACKET` (onigmo=MATCH `[(0, 1)]`)
>
> Onigmoは、`[.a.]` と `[=a=]` を入れ子の文字クラスとして読みました ([`collating_and_equivalence_brackets`](./onigmo_quirks/collating_and_equivalence_brackets.md))。

POSIXブラケットは、デフォルトとフラグ `u` のもとではASCIIの外の文字も含み、フラグ `a` のもとではASCIIの文字だけを含みます。
文字タイプとは、デフォルトの範囲が逆です。

UTF-8では、POSIXブラケットと文字タイプの集合を、Unicodeの文字データベースのプロパティで次のように定めます。
ASCIIの文字だけを含むときと、US-ASCIIとASCII-8BITでは、この集合とASCIIの文字の積集合です。

| 名前 | 集合 |
|---|---|
| `alnum` | `alpha` と `digit` の和集合 |
| `alpha` | `Alphabetic` |
| `ascii` | U+0000〜U+007F |
| `blank` | 一般カテゴリ `Zs` と U+0009 |
| `cntrl` | 一般カテゴリ `Cc` |
| `digit` (`\d`) | 一般カテゴリ `Nd` |
| `graph` | 一般カテゴリ `Z`、`Cc`、`Cs`、`Cn` 以外のすべての文字 |
| `lower` | `Lowercase` |
| `print` | `graph` と一般カテゴリ `Zs` の和集合 |
| `punct` | 一般カテゴリ `P` と、`$`、`+`、`<`、`=`、`>`、`^`、`` ` ``、`\|`、`~` |
| `space` (`\s`) | `White_Space` |
| `upper` | `Uppercase` |
| `word` (`\w`) | `Alphabetic`、一般カテゴリ `M`、`Nd`、`Pc`、`Join_Control` の和集合 |
| `xdigit` | `ASCII_Hex_Digit` |

`[:punct:]` は、プロパティの `\p{Punct}` (一般カテゴリ `P`) と違い、ASCIIの記号の一部 (`$`、`+` など) も含みます。

> **テストケース**: `posix_bracket`
>
> * `/[[:alpha:]]/ =~ "1a"` => MATCH `[(1, 2)]`
> * `/[[:alpha:]]/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/(?a)[[:alpha:]]/ =~ "あ"` => NO MATCH
> * `/[[:^alpha:]]/ =~ "a1"` => MATCH `[(1, 2)]`
> * `/[[:digit:][:upper:]]/ =~ "aB"` => MATCH `[(1, 2)]`
> * `/[[:word:]]/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/[[:xdigit:]]/ =~ "xf"` => MATCH `[(1, 2)]`
> * `/[[:punct:]]/ =~ "$"` => MATCH `[(0, 1)]`
> * `/\p{Punct}/ =~ "$"` => NO MATCH
> * `/(?u)\w/ =~ "\u{301}"` => MATCH `[(0, 2)]`

## プロパティ

`\p{名前}` はその名前のプロパティを持つ文字の集合です。
`\P{名前}` と `\p{^名前}` はその補集合です。
名前には一般カテゴリ (`Lu` など)、スクリプト (`Hiragana` など)、ブロック (`In_Hiragana` など)、二値のプロパティ (`Alphabetic` など)、POSIXの名前 (`Alpha` など) を書けます。
`名前=値` の形 (`Script=Greek`、`gc=Lu`、`scx=Hira`、`Age=6.0` など) も書けます。
`Age=版` は、その版かそれより前の版で割り当てられた文字の集合です (`\p{Age=6.0}` は、Unicode 6.0までに割り当てられた文字)。
`Age=Unassigned` (`Age=NA`) は、どの版でも割り当てられていない符号位置の集合です。
`gc=Cn` と違い、noncharacter (U+FDD0 など) を含みません。
Unicodeの文字データベースの版を上げると、この集合は縮みます。

名前を比べるときは、ASCIIの大文字・小文字の違いと、空白、`-`、`_` を無視します。
無視する空白は[UAX #44](https://www.unicode.org/reports/tr44/) のUAX44-LM3と同じです。
先頭の `is` は特別に扱いません (`IsL` は、どのプロパティの名前でもありません)。

プロパティは `a` フラグの影響を受けません。

UTF-8では、Unicodeの名前をすべて書けます。
US-ASCIIとASCII-8BITでは、POSIXの名前だけを書けます。

どのプロパティの名前でもない名前はエラー `INVALID_CHAR_PROP_NAME_IN_PATTERN` です。
そのエンコーディングで書けない名前はエラー `UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN` です。

> **テストケース**: `prop_simple`
>
> * `/\p{Lu}/ =~ "aB"` => MATCH `[(1, 2)]`
> * `/\P{Lu}/ =~ "Ba"` => MATCH `[(1, 2)]`
> * `/\p{^Lu}/ =~ "Ba"` => MATCH `[(1, 2)]`
> * `/\p{Hiragana}/ =~ "アあ"` => MATCH `[(3, 6)]`
> * `/\p{Script=Hiragana}/ =~ "アあ"` => MATCH `[(3, 6)]` (onigmo=ERROR `"invalid character property name {Script=Hiragana}"`)
> * `/\p{In_Hiragana}/ =~ "アあ"` => MATCH `[(3, 6)]`
> * `/\p{In_No_Block}/ =~ "a\u{2FE0}"` => MATCH `[(1, 4)]`
> * `/\p{InNoBlock}/ =~ "\u{2FE0}"` => MATCH `[(0, 3)]`
> * `/\p{No_Block}/ =~ "\u{2FE0}"` => ERROR `INVALID_CHAR_PROP_NAME_IN_PATTERN` (onigmo=ERROR `"invalid character property name {No_Block}"`)
> * `/\p{gc=Lu}/ =~ "aB"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid character property name {gc=Lu}"`)
> * `/\p{Age=6.0}/ =~ "a"` => MATCH `[(0, 1)]`
> * `/\p{Age=2.1}/ =~ "\u{20AC}"` => MATCH `[(0, 3)]`
> * `/\p{Age=1.1}/ =~ "\u{20AC}"` => NO MATCH
> * `/\p{Age=Unassigned}/ =~ "a\u{378}"` => MATCH `[(1, 3)]` (onigmo=ERROR `"invalid character property name {Age=Unassigned}"`)
> * `/\p{Age=NA}/ =~ "a\u{FDD0}"` => NO MATCH (onigmo=ERROR `"invalid character property name {Age=NA}"`)
> * `/\p{GCB=Other}/ =~ "\u{9}a"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid character property name {GCB=Other}"`)
> * `/\p{Grapheme_Cluster_Break=XX}/ =~ "\u{9}"` => NO MATCH (onigmo=ERROR `"invalid character property name {Grapheme_Cluster_Break=XX}"`)
> * `/\p{l u}/ =~ "aB"` => MATCH `[(1, 2)]`
> * `/\p{L<TAB>u}/ =~ "aB"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid character property name {L\tu}"`)
> * `/(?a)\p{Alpha}/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/[\p{Lu}\d]/ =~ "a1"` => MATCH `[(1, 2)]`
>
> `Age=` などの一部を除く `名前=値` の形と、タブなどの空白は、Narakuの拡張です ([`property_names`](./naraku_extensions/property_names.md))。

> **テストケース**: `prop_names_by_charset`
>
> * `/\p{Alpha}/ =~ "a"` (enc=US-ASCII) => MATCH `[(0, 1)]`
> * `/\p{Lu}/ =~ "A"` (enc=US-ASCII) => ERROR `UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN` (onigmo=ERROR `"invalid character property name {Lu}"`)
> * `/\p{IsL}/ =~ "a"` => ERROR `INVALID_CHAR_PROP_NAME_IN_PATTERN` (onigmo=ERROR `"invalid character property name {IsL}"`)
> * `/\p{NoSuchName}/ =~ "a"` => ERROR `INVALID_CHAR_PROP_NAME_IN_PATTERN` (onigmo=ERROR `"invalid character property name {NoSuchName}"`)

## 文字列のitem (`(*string_escapes)`)

`(*string_escapes)` のもとでは、文字クラスに文字列のitemを書けます ([フラグとスイッチ](./flags-and-switches.md#スイッチ))。
`(*class_sets)` がなくても書けます。
文字列のitemは次のものです。

- 複数の文字を書いた `\u{...}` と `\x{...}` ([文字](./characters.md#unicodeのエスケープ))。
- 名前の付いた文字の列 ([文字](./characters.md#文字の名前))。
- `\q{...}` に書いた文字列 (下の[文字列の選択](#文字列の選択-q))。

文字列のitemを含む文字クラスは、いまの位置から、集合の文字か文字列のどれかを読みます。
`(*class_sets)` のないところでは、1文字を先に試し、そのあと短い文字列から試します。
`i` フラグのもとのデフォルトの規則と同じ順です ([大文字・小文字を区別しないマッチ](./case-folding.md#デフォルト))。
`(*class_sets)` のもとでは、長い文字列から試します ([文字列を含む集合](#文字列を含む集合-class_sets))。
どちらもアトミックではないので、続きが失敗すれば、ほかの長さに戻ります。

> **テストケース**: `string_escapes_class`
>
> * `/(*string_escapes)[a\u{61 62}]/ =~ "ab"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[a\u{61 62}]/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)\A[a\u{61 62}]\z/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)\A[a\u{61 62}]b\z/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)\A[\u{61 62}]\z/ =~ "a"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\u{61 62}x]+/ =~ "abxab"` => MATCH `[(0, 5)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\x{61 62 63}\u{61 62}]/ =~ "abc"` => MATCH `[(0, 2)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[\x{61 62 63}\u{61 62}]/ =~ "abc"` => MATCH `[(0, 3)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"target of repeat operator is not specified"`)
>
> 3つ目は1文字の `a` を先に読み、`\z` が失敗するので、文字列の `ab` に戻ります。
> 4つ目は文字列の `ab` を先に読み、`b` が失敗するので、1文字の `a` に戻ります。
> スイッチ `(*string_escapes)` と `(*class_sets)` はNarakuの拡張です ([`string_escapes`](./naraku_extensions/string_escapes.md)、[`switches`](./naraku_extensions/switches.md))。

### 文字列の選択 (`\q`)

`(*string_escapes)` のもとでは、文字クラスの中の `\q{...}` は、括弧の中を `|` で区切った文字列の選択です (`\q{ab|c}` は文字列 `ab` と文字 `c`)。
1文字だけの文字列は文字です。
空の文字列も書けます (`\q{}`、`\q{a|}`)。
空の文字列はいちばん短い文字列です。
そのため、`(*class_sets)` のないところでは1文字のすぐあとに試し、`(*class_sets)` のもとでは1文字のあとの最後に試します。

括弧の中では、`\`、`|`、`}` のほかの文字はその文字自身です (`[`、`]`、`-`、空白も)。
文字クラスの中で文字を表すエスケープも書けます。
`\|`、`\}`、`\\` はその文字です。
複数の文字を書いた `\u{...}` と `\x{...}`、名前の付いた文字の列は、その文字を文字列に加えます。
文字タイプやプロパティのように集合を表すエスケープは、エラー `SET_IN_STRING_DISJUNCTION` です。
閉じていない `\q{` はエラー `UNTERMINATED_STRING_DISJUNCTION` です。

`\q{...}` が文字列の選択になるのは、`(*string_escapes)` のもとの文字クラスの中だけです。
ほかのところでは、`\q` はほかの英字と同じく[未知のエスケープ](./characters.md#未知のエスケープ)で、`{...}` はそのあとの文字の並びです。
つまり、次の `\q` は未知のエスケープです。

- 文字クラスの外の `\q` (`(*string_escapes)` のありなしによらない)。
  `(*string_escapes)` のもとの `\q{ab}` も `q{ab}` という文字の並びです。
- `(*string_escapes)` のないところの、文字クラスの中の `\q` (`[\q{ab}]` は `q`、`{`、`a`、`b`、`}` の和集合)。
- `(*string_escapes)` のもとの文字クラスの中で、`{` の続かない `\q`。

> **テストケース**: `string_escapes_disjunction`
>
> * `/(*string_escapes)[\q{ab|c}]+/ =~ "abcab"` => MATCH `[(0, 5)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{abc|ab}]/ =~ "abc"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[\q{abc|ab}]/ =~ "abc"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{|ab}]/ =~ "ab"` => MATCH `[(0, 0)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[\q{|ab}]/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[a\q{}]/ =~ "ab"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[a\q{}]/ =~ "b"` => MATCH `[(0, 0)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{a\|b|\}}]+/ =~ "a|b}"` => MATCH `[(0, 4)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{[a-]}]/ =~ "[a-]"` => MATCH `[(0, 4)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{\u{61 62}c|\x41}]/ =~ "abc"` => MATCH `[(0, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[^\q{a|b}]/ =~ "abc"` => MATCH `[(2, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_escapes)(*string_escapes)[\q{ab}]/ =~ "ab"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> `[\q{|ab}]` は、`(*class_sets)` のないところでは、1文字のどれにもマッチしないので、次に短い空の文字列にマッチします。
> `[\q{[a-]}]` の `[`、`]`、`-` は文字です。
> `[^\q{a|b}]` は1文字の文字列だけを含むので、`[^ab]` と同じです。

> **テストケース**: `string_escapes_unknown_q`
>
> * `/(*string_escapes)\q{ab}/ =~ "q{ab}"` => MATCH `[(0, 5)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)\q{2}/ =~ "qq"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/\q{ab}/ =~ "q{ab}"` => MATCH `[(0, 5)]`
> * `/[\q{ab}]+/ =~ "q{ab}"` => MATCH `[(0, 5)]`
> * `/(*string_escapes)[\q]/ =~ "q"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\qa]+/ =~ "qa"` => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_escapes)(*string_escapes)\q{ab}/ =~ "q{ab}"` => ERROR `UNKNOWN_ESCAPE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_escapes)[\q{ab}]/ =~ "ab"` => ERROR `UNKNOWN_ESCAPE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_escapes)(*string_escapes)[\q]/ =~ "q"` => ERROR `UNKNOWN_ESCAPE` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 2つ目は、文字クラスの外の `\q` が未知のエスケープなので、`{2}` は `q` の2回の繰り返しです。

### 範囲、否定、集合演算

文字列のitemは範囲の端になりません。
範囲の端に書くと、`[a-\w]` と同じくエラー `INVALID_CHAR_CLASS_RANGE` です (`[\u{61 62}-z]`、`[a-\u{61 62}]`)。
`\q{...}` は、1文字だけを書いたもの (`\q{a}`) も範囲の端になりません。

`(*class_sets)` のないところでは、否定は文字の補集合で、否定する集合の文字列を無視します (`[^\q{ab|c}]` は `[^c]` と同じ、`[^\u{61 62}]` はすべての文字)。
否定する集合が文字列を含むときは、警告を返します (`[^\u{61 62}]`、`[^\q{ab|c}]`、入れ子の `[a[^\u{61 62}]]`)。
空の文字列も文字列です (`[^\q{}]`)。
書かれた文字と文字列の上で集合演算をした集合が、文字列を含むかで決めます。
`i` フラグのもとでcase foldingで広げた文字列 ([大文字・小文字を区別しないマッチ](./case-folding.md#デフォルト)) は数えません。
重なったitemの警告と同じく、パターンだけで決まるエラーがあるときは返しません ([重なったitemの警告](#重なったitemの警告))。
`(*class_sets)` のもとでは、文字列を含む集合の否定はエラー `COMPLEMENT_OF_STRINGS` です ([文字列を含む集合](#文字列を含む集合-class_sets))。

集合演算 (`&&` と、`(*class_sets)` のもとの `--` と `~~`) は、文字列も集合の要素として扱います (`[\q{ab|c}&&\q{ab}]` は `ab`)。
`i` フラグのもとでは、文字列のitemもほかの文字列と同じ規則で広げます ([大文字・小文字を区別しないマッチ](./case-folding.md#文字クラス))。

> **テストケース**: `string_escapes_operators`
>
> * `/(*string_escapes)[\q{ab|c}&&\q{ab|d}]/ =~ "cab"` => MATCH `[(1, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[\q{ab|cd|e}--\q{cd}]/ =~ "cde"` => MATCH `[(2, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[^\q{ab|c}&&c]/ =~ "ab"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[^\u{61 62}]/ =~ "c"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[^\q{ab|c}]/ =~ "abc"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[a[^\u{61 62}]]/ =~ "c"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[^\q{}]/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 3つ目は、積集合が文字の `c` だけなので、警告を返しません。
> 4つ目から7つ目は、否定する集合が文字列を含むので、文字列を無視した文字の補集合を読み、警告を返します。
> 4つ目と6つ目は、すべての文字を読みます。

> **テストケース**: `string_escapes_errors`
>
> * `/(*string_escapes)[\u{61 62}-z]/ =~ "c"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[a-\u{61 62}]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{ab}-z]/ =~ "c"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{a}-z]/ =~ "c"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[^\q{ab|c}]/ =~ "d"` => ERROR `COMPLEMENT_OF_STRINGS` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{ab]/ =~ "ab"` => ERROR `UNTERMINATED_STRING_DISJUNCTION` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\q{a\d}]/ =~ "a1"` => ERROR `SET_IN_STRING_DISJUNCTION` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> `[\q{ab]` の `]` は `\q{...}` の中の文字なので、`\q{` が閉じていません。

## 文字列を含む集合 (`(*class_sets)`)

`(*class_sets)` のもとでは、文字クラスを文字と文字列の集合として扱います ([フラグとスイッチ](./flags-and-switches.md))。

- `(*string_escapes)` のもとで、文字列のプロパティ (`\p{RGI_Emoji}` など) を書けます。
  文字クラスの外にも書けます。
- 差集合 `--` と対称差 `~~` を書けます。
  `&&` と同じく、ほかのitemより弱く結びつきます。
  同じ括弧の中では、1種類の演算子しか使えません。
  違う演算子を混ぜる (`[a--b&&c]`) とエラー `MIXED_CHAR_CLASS_OPERATORS` で、入れ子の文字クラスで区切ります (`[a&&[b--c]]`)。
  同じ演算子を続けたものは、左から順に計算します (`[abc--b--c]` は `a`)。
  空の側はエラー `EMPTY_CHAR_CLASS_OPERAND` です。
- 文字列を含む集合の補集合 (`[^...]`、`\P{...}`) は、エラー `COMPLEMENT_OF_STRINGS` です。

文字列を含む集合は、いまの位置から集合の文字列のどれかを読みます。
長い文字列 (文字の数) を先に試し、そのあと1文字を試します。
空の文字列 ([文字列の選択](#文字列の選択-q)) は最後に試します。
アトミックではないので、続きが失敗すれば、短い文字列に戻ります。

文字列のプロパティには、文字クラスの中でも外でも、`(*string_escapes)` と `(*class_sets)` の両方が要ります。
`(*string_escapes)` のないところではエラー `STRING_ESCAPES_REQUIRED` です。
`(*string_escapes)` のもとで `(*class_sets)` のないところではエラー `CLASS_SETS_REQUIRED` です。
そのエンコーディングで書けない文字列のプロパティは、スイッチのないところでも、エラー `UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN` です。
`--` と `~~` は、デフォルトではいまのRubyと同じく、文字の和集合として読みます。

> **テストケース**: `class_sets_strings`
>
> * `/(*string_escapes)(*class_sets)\p{RGI_Emoji}/ =~ "👨‍👩‍👧"` => MATCH `[(0, 18)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[\p{RGI_Emoji}a]/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)\A[\p{RGI_Emoji}]\u{200D}/ =~ "👨‍👩‍👧"` => MATCH `[(0, 7)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/\p{RGI_Emoji}/ =~ "👨‍👩‍👧"` => ERROR `STRING_ESCAPES_REQUIRED` (onigmo=ERROR `"invalid character property name {RGI_Emoji}"`)
> * `/(*class_sets)\p{RGI_Emoji}/ =~ "👨‍👩‍👧"` => ERROR `STRING_ESCAPES_REQUIRED` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)\p{RGI_Emoji}/ =~ "👨‍👩‍👧"` => ERROR `CLASS_SETS_REQUIRED` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)[\p{RGI_Emoji}]/ =~ "👨‍👩‍👧"` => ERROR `CLASS_SETS_REQUIRED` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)[^\p{RGI_Emoji}]/ =~ "a"` => ERROR `COMPLEMENT_OF_STRINGS` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*string_escapes)(*class_sets)\P{RGI_Emoji}/ =~ "a"` => ERROR `COMPLEMENT_OF_STRINGS` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 3つ目は、家族の絵文字の全体を読んだあと `\u{200D}` が読めないので、短い文字列に戻り、先頭の `👨` を読みます。
> `(*string_escapes)` と `(*class_sets)` はNarakuの拡張です ([`string_escapes`](./naraku_extensions/string_escapes.md)、[`switches`](./naraku_extensions/switches.md))。

> **テストケース**: `class_sets_operators`
>
> * `/(*class_sets)[a-z--[aeiou]]/ =~ "ab"` => MATCH `[(1, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[a-c~~b-d]/ =~ "bcd"` => MATCH `[(2, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/[a-c--b]/ =~ "b"` => MATCH `[(0, 1)]`
> * `/(*class_sets)[^a-c--b]/ =~ "b"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[abc--b--c]/ =~ "ca"` => MATCH `[(1, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[a&&[b--c]]/ =~ "a"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[a--b&&c]/ =~ "a"` => ERROR `MIXED_CHAR_CLASS_OPERATORS` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[a--]/ =~ "a"` => ERROR `EMPTY_CHAR_CLASS_OPERAND` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> デフォルトの `[a-c--b]` は `a-c` と `-` と `b` の和集合です。
