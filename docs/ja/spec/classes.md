# 文字クラス

このファイルは文字の集合の1文字を読む構文を説明します。
文字クラス (`[...]`)、文字タイプ (`\w` など)、POSIXブラケット (`[:alpha:]` など)、プロパティ (`\p{...}`) です。
`(*class_sets)` のもとで、文字クラスを文字の列を含む集合として扱う規則も、ここで説明します。

`i` フラグのもとで、集合がどの文字や列にマッチするかは、[大文字・小文字を区別しないマッチ](./case-folding.md)で説明します。
このファイルの説明は、`i` フラグがないときのものです。

文字の集合を読む部分は、いまの位置の1文字が集合に含まれていれば、その1文字を読みます。
後ろ向きに読むときは、いまの位置で終わる1文字です。
文字が集合に含まれるかは、その位置で効いているcharsetで決まります ([エンコーディング](./encoding.md))。

## 文字クラス

`[...]` は中に並べたitemの和集合です。
`[^...]` はその補集合です。

itemには次のものを書けます。

- 文字: 文字リテラルと、文字を表すエスケープ ([文字](./characters.md))。
  `\u{61 62}` のように複数の文字を書いたエスケープは、その文字がそれぞれ1つのitemです ([文字](./characters.md#unicodeのエスケープ))。
- 範囲: `a-z` のように、2つの文字を `-` でつないだもの。両端を含むコードの範囲です。
- 文字タイプ、POSIXブラケット、プロパティ。
- 入れ子の文字クラス: `[a[b-d]]` など。
- 積集合: `[a-z&&[^aeiou]]` のように、`&&` の両側の積集合です。`&&` はほかのitemより弱く結びつきます。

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
> * `/[]a]/ =~ "]"` => MATCH `[(0, 1)]`
> * `/[^]a]/ =~ "]b"` => MATCH `[(1, 2)]`
> * `/[a-]/ =~ "-"` => MATCH `[(0, 1)]`
> * `/[-a]/ =~ "-"` => MATCH `[(0, 1)]`
>
> `[^...]` は改行にもマッチします。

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
> * `/[z-a]/ =~ "a"` => ERROR `CHAR_CLASS_RANGE_OUT_OF_ORDER`
> * `/[a-\w]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE`
> * `/[a-[b]]/ =~ "a"` => ERROR `INVALID_CHAR_CLASS_RANGE` (onigmo=NO MATCH)
>
> `[a-[b]]` は、Onigmoではエラーにならず別の集合になっていました ([`range_with_nested_class`](./onigmo_bugs/range_with_nested_class.md))。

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

POSIXブラケットは、デフォルトとフラグ `u` のもとではASCIIの外の文字も含み、フラグ `a` のもとではASCIIの文字だけを含みます。
文字タイプとは、デフォルトの範囲が逆です。

Unicodeのcharsetでは、POSIXブラケットと文字タイプの集合を、Unicodeの文字データベースのプロパティで次のように定めます。
ASCIIの文字だけを含むときは、この集合とASCIIの文字の積集合です。

| 名前 | Unicodeのcharsetでの集合 |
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

Unicodeでないエンコーディングの互換のcharsetでは、いまのRubyの集合を保ちます ([charset](./encoding.md#charset))。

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

名前の照合ではASCIIの大文字・小文字の違いと、空白、`-`、`_` を無視します。
無視する空白は[UAX #44](https://www.unicode.org/reports/tr44/) のUAX44-LM3と同じです。
先頭の `is` は特別に扱いません (`IsL` は、どのプロパティの名前でもありません)。

プロパティは `a` フラグの影響を受けません。

書ける名前はcharsetとエンコーディングで決まります。

- Unicodeのエンコーディングと、`(*unicode_consistent)` のもとでは、Unicodeの名前のすべて。
- 互換のcharsetのShift_JISとEUC-JPのエンコーディングでは、POSIXの名前と、`Latin`、`Greek`、`Cyrillic`、`Hiragana`、`Katakana`、`Han`。
- そのほかの互換のcharsetではPOSIXの名前だけ。

どのプロパティの名前でもない名前はエラー `INVALID_CHAR_PROP_NAME_IN_PATTERN` です。
そのcharsetで書けない名前はエラー `UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN` です。

> **テストケース**: `prop_simple`
>
> * `/\p{Lu}/ =~ "aB"` => MATCH `[(1, 2)]`
> * `/\P{Lu}/ =~ "Ba"` => MATCH `[(1, 2)]`
> * `/\p{^Lu}/ =~ "Ba"` => MATCH `[(1, 2)]`
> * `/\p{Hiragana}/ =~ "アあ"` => MATCH `[(3, 6)]`
> * `/\p{Script=Hiragana}/ =~ "アあ"` => MATCH `[(3, 6)]` (onigmo=ERROR `"invalid character property name {Script=Hiragana}"`)
> * `/\p{gc=Lu}/ =~ "aB"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid character property name {gc=Lu}"`)
> * `/\p{Age=6.0}/ =~ "a"` => MATCH `[(0, 1)]`
> * `/\p{Age=2.1}/ =~ "\u{20AC}"` => MATCH `[(0, 3)]`
> * `/\p{Age=1.1}/ =~ "\u{20AC}"` => NO MATCH
> * `/\p{l u}/ =~ "aB"` => MATCH `[(1, 2)]`
> * `/\p{L<TAB>u}/ =~ "aB"` => MATCH `[(1, 2)]` (onigmo=ERROR `"invalid character property name {L\tu}"`)
> * `/(?a)\p{Alpha}/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/[\p{Lu}\d]/ =~ "a1"` => MATCH `[(1, 2)]`
>
> `Age=` などの一部を除く `名前=値` の形と、タブなどの空白は、Narakuの拡張です ([`property_names`](./naraku_extensions/property_names.md))。

> **テストケース**: `prop_names_by_charset`
>
> * `/\p{Hiragana}/ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/\p{Lu}/ =~ "A"` (enc=Windows-31J) => ERROR `UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN`
> * `/(*unicode_consistent)\p{Lu}/ =~ "aA"` (enc=Windows-31J) => MATCH `[(1, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/\p{IsL}/ =~ "a"` => ERROR `INVALID_CHAR_PROP_NAME_IN_PATTERN`
> * `/\p{NoSuchName}/ =~ "a"` => ERROR `INVALID_CHAR_PROP_NAME_IN_PATTERN`
>
> スイッチ `(*名前)` はNarakuの拡張です ([`switches`](./naraku_extensions/switches.md))。

## 文字の列を含む集合 (`(*class_sets)`)

`(*class_sets)` のもとでは、文字クラスを文字と文字の列の集合として扱います ([オプション](./options.md))。

- 文字列のプロパティ (`\p{RGI_Emoji}` など) を書けます。
  文字クラスの外にも書けます。
- 名前の付いた文字の列 ([文字](./characters.md#文字の名前)) を、文字クラスの中に書けます。
- 差集合 `--` と対称差 `~~` を書けます。`&&` と同じく、ほかのitemより弱く結びつきます。
  同じ括弧の中では、1種類の演算子しか使えません。
  違う演算子を混ぜる (`[a--b&&c]`) とエラー `MIXED_CHAR_CLASS_OPERATORS` で、入れ子の文字クラスで区切ります (`[a&&[b--c]]`)。
  同じ演算子を続けたものは、左から順に計算します (`[abc--b--c]` は `a`)。
  空の側はエラー `EMPTY_CHAR_CLASS_OPERAND` です。
- 文字の列を含む集合の補集合 (`[^...]`、`\P{...}`) は、エラー `COMPLEMENT_OF_STRINGS` です。

文字の列を含む集合は、いまの位置から集合の列のどれかを読みます。
長い列 (文字の数) を先に試し、最後に1文字を試します。
アトミックではないので、続きが失敗すれば、短い列に戻ります。

`(*class_sets)` のないところでは、文字列のプロパティはエラー `CLASS_SETS_REQUIRED` です。
`--` と `~~` は、デフォルトではいまのRubyと同じく、文字の和集合として読みます。

> **テストケース**: `class_sets_strings`
>
> * `/(*class_sets)\p{RGI_Emoji}/ =~ "👨‍👩‍👧"` => MATCH `[(0, 18)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[\p{RGI_Emoji}a]/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)\A[\p{RGI_Emoji}]\u{200D}/ =~ "👨‍👩‍👧"` => MATCH `[(0, 7)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/\p{RGI_Emoji}/ =~ "👨‍👩‍👧"` => ERROR `CLASS_SETS_REQUIRED`
> * `/(*class_sets)[^\p{RGI_Emoji}]/ =~ "a"` => ERROR `COMPLEMENT_OF_STRINGS`
> * `/(*class_sets)\P{RGI_Emoji}/ =~ "a"` => ERROR `COMPLEMENT_OF_STRINGS`
>
> 3つ目は、家族の絵文字の全体を読んだあと `\u{200D}` が読めないので、短い列に戻り、先頭の `👨` を読みます。
> `(*class_sets)` はNarakuの拡張です ([`switches`](./naraku_extensions/switches.md))。

> **テストケース**: `class_sets_operators`
>
> * `/(*class_sets)[a-z--[aeiou]]/ =~ "ab"` => MATCH `[(1, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[a-c~~b-d]/ =~ "bcd"` => MATCH `[(2, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/[a-c--b]/ =~ "b"` => MATCH `[(0, 1)]`
> * `/(*class_sets)[^a-c--b]/ =~ "b"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[abc--b--c]/ =~ "ac"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[a&&[b--c]]/ =~ "a"` => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[a--b&&c]/ =~ "a"` => ERROR `MIXED_CHAR_CLASS_OPERATORS`
> * `/(*class_sets)[a--]/ =~ "a"` => ERROR `EMPTY_CHAR_CLASS_OPERAND`
>
> デフォルトの `[a-c--b]` は `a-c` と `-` と `b` の和集合です。
