# 文字

このファイルは1つの文字や文字の列を読む構文を説明します。
文字リテラル、エスケープシーケンス、ドット、改行 (`\R`)、書記素クラスタ (`\X`) です。
文字クラスと文字タイプは[文字クラス](./classes.md)、大文字・小文字を区別しないマッチは[大文字・小文字を区別しないマッチ](./case-folding.md)で説明します。

## 文字リテラル

パターン中の特別な意味を持たない文字は、文字リテラルとしてその文字自身にマッチします。
前向きに読むときは、いまの位置から始まる文字がその文字なら、その文字の終わりに進みます。
後ろ向きに読むときは、いまの位置で終わる文字がその文字なら、その文字の始まりに戻ります。

次の文字はパターン中で特別な意味を持ちます。

- `.`: ドット
- `*`, `+`, `?`, `{`: 繰り返し
- `[`: 文字クラス
- `(`, `)`: グループ
- `|`: 選択
- `^`, `$`: 行の先頭・末尾
- `\`: エスケープ
- `#` と空白: コメントと読み飛ばす空白 (`x` フラグが有効なとき)

> **テストケース**: `lit_simple`
>
> * `/A/ =~ "A"` => MATCH `[(0, 1)]`
> * `/A/ =~ "B"` => NO MATCH
> * `/あ/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/あ/ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]`

`]` と `}` は、対応する `[` や `{` がなければ、ふつうの文字リテラルです。
`{` も回数を指定する繰り返しの形になっていなければ、ふつうの文字リテラルです。
`x` フラグが有効でなければ、`#` もふつうの文字リテラルです。

> **テストケース**: `lit_not_special`
>
> * `/]/ =~ "]"` => MATCH `[(0, 1)]`
> * `/}/ =~ "}"` => MATCH `[(0, 1)]`
> * `/{/ =~ "{"` => MATCH `[(0, 1)]`
> * `/a{1/ =~ "a{1"` => MATCH `[(0, 3)]`
> * `/a{,/ =~ "a{,"` => MATCH `[(0, 3)]`
> * `/#/ =~ "#"` => MATCH `[(0, 1)]`

パターンは、そのエンコーディングで正しいバイト列であることを前提にします。
正しくないバイト列のパターンの結果は未定義です ([`invalid_bytes`](./onigmo_quirks/invalid_bytes.md))。

> **テストケース**: `lit_valid_bytes`
>
> * `/<x90>/ =~ "\x90"` (enc=ASCII-8BIT) => MATCH `[(0, 1)]`

## エスケープシーケンス

### 特別な意味を持つ文字

特別な意味を持つ文字に `\` を付けると、その文字自身にマッチします。

> **テストケース**: `esc_special`
>
> * `/\./ =~ "."` => MATCH `[(0, 1)]`
> * `/\./ =~ "A"` => NO MATCH
> * `/\*/ =~ "*"` => MATCH `[(0, 1)]`
> * `/\+/ =~ "+"` => MATCH `[(0, 1)]`
> * `/\?/ =~ "?"` => MATCH `[(0, 1)]`
> * `/\{/ =~ "{"` => MATCH `[(0, 1)]`
> * `/\}/ =~ "}"` => MATCH `[(0, 1)]`
> * `/\[/ =~ "["` => MATCH `[(0, 1)]`
> * `/\]/ =~ "]"` => MATCH `[(0, 1)]`
> * `/\(/ =~ "("` => MATCH `[(0, 1)]`
> * `/\)/ =~ ")"` => MATCH `[(0, 1)]`
> * `/\|/ =~ "|"` => MATCH `[(0, 1)]`
> * `/\^/ =~ "^"` => MATCH `[(0, 1)]`
> * `/\$/ =~ "$"` => MATCH `[(0, 1)]`
> * `/\\/ =~ "\\"` => MATCH `[(0, 1)]`
> * `/\#/ =~ "#"` => MATCH `[(0, 1)]`

英数字でない文字は、エスケープとしての意味がなければ、`\` を付けてもその文字自身にマッチします。
ASCIIの外の文字も同じです。

> **テストケース**: `esc_not_special`
>
> * `/\"/ =~ "\""` => MATCH `[(0, 1)]`
> * `/\-/ =~ "-"` => MATCH `[(0, 1)]`
> * `/\あ/ =~ "あ"` => MATCH `[(0, 3)]`

パターンの最後の `\` はエラー `INCOMPLETE_ESCAPE` です。

### 未知のエスケープ

`\` のあとにASCIIの英字か数字が続き、エスケープとして意味が定義されていないものは、デフォルトではその文字自身にマッチします (パーサは警告を返します)。
`(*strict_escapes)` のもとではエラー `UNKNOWN_ESCAPE` です ([オプション](./options.md))。
英字や数字を将来のエスケープのために空けておくためです。

> **テストケース**: `esc_unknown`
>
> * `/\i/ =~ "i"` => MATCH `[(0, 1)]`
> * `/\o{2}/ =~ "oo"` => MATCH `[(0, 2)]`
> * `/(*strict_escapes)\i/ =~ "i"` => ERROR `UNKNOWN_ESCAPE` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*strict_escapes)\-/ =~ "-"` => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> スイッチ `(*名前)` は、Narakuの拡張です ([`switches`](./naraku_extensions/switches.md))。

### 制御文字

次のエスケープは、Rubyの文字列リテラルと同じく制御文字を表します。

| エスケープ | 文字 |
|---|---|
| `\a` | ベル (0x07) |
| `\t` | 水平タブ (0x09) |
| `\n` | 改行 (0x0A) |
| `\v` | 垂直タブ (0x0B) |
| `\f` | フォームフィード (0x0C) |
| `\r` | キャリッジリターン (0x0D) |
| `\e` | エスケープ (0x1B) |

`\b` は文字クラスの中でだけバックスペース (0x08) を表します。
文字クラスの外では単語の境界です ([アサーション](./assertions.md))。
`\s` は、Rubyの文字列リテラルと違って空白ではなく文字タイプです ([文字クラス](./classes.md))。

> **テストケース**: `esc_control_chars`
>
> * `/\a/ =~ "\a"` => MATCH `[(0, 1)]`
> * `/\t/ =~ "\t"` => MATCH `[(0, 1)]`
> * `/\n/ =~ "\n"` => MATCH `[(0, 1)]`
> * `/\v/ =~ "\v"` => MATCH `[(0, 1)]`
> * `/\f/ =~ "\f"` => MATCH `[(0, 1)]`
> * `/\r/ =~ "\r"` => MATCH `[(0, 1)]`
> * `/\e/ =~ "\e"` => MATCH `[(0, 1)]`
> * `/[\b]/ =~ "\b"` => MATCH `[(0, 1)]`

### バイトのエスケープ

次のエスケープは1バイトを表します。

- `\xH`, `\xHH`: 1桁か2桁の16進数のバイトです。
- `\0`, `\0O`, `\0OO`: `0` で始まる、3桁までの8進数のバイトです。
- `\OOO`: `1` から `7` で始まる、3桁までの8進数のバイトです。
  ただし、`\1`〜`\9` と、続く数字の全体と同じ番号のグループがあるときは、後方参照になります ([参照](./references.md#後方参照))。
  1バイトに収まらない値 (`\400` など) はエラー `TOO_LARGE_OCTAL_ESCAPE` です。
- `\cX`, `\C-X`: 制御文字です。
  `X` のバイトの値 `x` から、`x & 0x9F` のバイトを表します。
  ただし `\c?` と `\C-?` は 0x7F です。
- `\M-X`: メタ文字です。
  `X` のバイトの値 `x` から、`x | 0x80` のバイトを表します。

`\cX`、`\C-X`、`\M-X` の `X` は、1バイトの文字か、1バイトを表すエスケープです。
1バイトを表すエスケープには、バイトのエスケープ、`\n` や `\t` などの制御文字のエスケープ、`\\` のような特別な意味を持つ文字のエスケープがあります。
`X` は、そのエスケープが表すバイトの値で読みます (`\c\\` は `\` の0x5Cから0x1C)。
`X` がASCIIの外の文字ならエラー `INVALID_CONTROL_ESCAPE_CODE`、`X` がなければエラー `INCOMPLETE_CONTROL_ESCAPE` です。
`\M-\C-X` のように組み合わせることもできます。

> **テストケース**: `esc_bytes`
>
> * `/\x41/ =~ "A"` => MATCH `[(0, 1)]`
> * `/\x9/ =~ "\t"` => MATCH `[(0, 1)]`
> * `/\101/ =~ "A"` => MATCH `[(0, 1)]`
> * `/\0/ =~ "\0"` => MATCH `[(0, 1)]`
> * `/\011/ =~ "\t"` => MATCH `[(0, 1)]`
> * `/\cA/ =~ "\x01"` => MATCH `[(0, 1)]`
> * `/\C-a/ =~ "\x01"` => MATCH `[(0, 1)]`
> * `/\c\\/ =~ "\x1C"` => MATCH `[(0, 1)]`
> * `/\c\x41/ =~ "\x01"` => MATCH `[(0, 1)]`
> * `/\cあ/ =~ "a"` => ERROR `INVALID_CONTROL_ESCAPE_CODE`
> * `/\c?/ =~ "\x7F"` => MATCH `[(0, 1)]` (onigmo=NO MATCH)
> * `/\M-A/ =~ "\xC1"` (enc=ASCII-8BIT) => MATCH `[(0, 1)]`
> * `/\M-\C-A/ =~ "\x81"` (enc=ASCII-8BIT) => MATCH `[(0, 1)]`
> * `/\C-\M-A/ =~ "\x81"` (enc=ASCII-8BIT) => MATCH `[(0, 1)]`
> * `/\400/ =~ "\x00"` => ERROR `TOO_LARGE_OCTAL_ESCAPE`
>
> `\c?` はRubyの正規表現リテラル (`/\c?/`) では0x7Fですが、`Regexp.new('\c?')` では0x1Fでした。
> Narakuではどちらも0x7Fです ([`escapes_differ_by_path`](./onigmo_bugs/escapes_differ_by_path.md))。

バイトのエスケープは、バイトの値によらず (ASCIIの範囲の値でも)、そのバイトを表します。
続けて書いたバイトのエスケープの連なりは、まずバイト列にまとめ、そのバイト列を先頭からパターンのエンコーディングで文字に区切ります。
連なりは、バイトのエスケープでないものが現れたところで終わります。
複数バイトの文字は、エスケープしたバイトを並べて書けます。
区切った文字はそのエンコーディングで正しい文字になっていなければなりません。
正しくない文字はエラー `INVALID_ESCAPED_BYTE_SEQUENCE` です。
文字の途中で連なりが終わっている場合は、エラー `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` です。
そのため、エスケープしたバイトと、パターンにそのまま書いた文字を混ぜて、1つの文字を書くことはできません。
UTF-16のようなASCII互換でないエンコーディングでも、バイトのエスケープを並べて1つの文字を書けるようにするためです (UTF-16LEの `\x41` だけではエラーで、`\x41\x00` が `A` です)。
量指定子は、連なりの最後の文字に付きます (`\xE3\x81\x82+` は `あ+`)。
文字クラスの中でも同じで、区切ったそれぞれの文字が1つのitemです。

> **テストケース**: `esc_byte_sequences`
>
> * `/\xE3\x81\x82/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/\xE3\C-\x81\M-\C-B/ =~ "あ"` => MATCH `[(0, 3)]` (onigmo=ERROR `"invalid multibyte escape"`)
> * `/\x95\x5C/ =~ "表"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/\xED/ =~ "a"` => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE`
> * `/\xED\xA0\xBD/ =~ "a"` => ERROR `INVALID_ESCAPED_BYTE_SEQUENCE`
> * `/\x20\x00/ =~ " "` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/\x42\x30/ =~ "あ"` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/\x420/ =~ "あ"` (enc=UTF-16LE) => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE`
> * `/\x41/ =~ "A"` (enc=UTF-16LE) => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE`
> * `/\xE3\x81\x82+/ =~ "ああ"` => MATCH `[(0, 6)]`
>
> `\x42\x30` はUTF-16LEの `あ` (U+3042) のバイト列です。
> `\x420` は、`\x42` のあとの `0` が1バイトではなく文字 (U+0030) なので、`\x42` だけでは文字になりません。
> `\xE3\C-\x81\M-\C-B` は `Regexp.new` ではエラーでした ([`escapes_differ_by_path`](./onigmo_bugs/escapes_differ_by_path.md))。

### Unicodeのエスケープ

次のエスケープはUnicodeの符号位置で文字を表します。

- `\uHHHH`: 4桁の16進数の符号位置の文字です。
- `\u{H...}`: 1桁から6桁の16進数の符号位置の文字です。
  空白で区切って複数の文字を並べて書けます。
  区切りに使えるのは、空白 (0x20)、`\t`、`\v`、`\f`、`\r` です。改行 (`\n`) は使えません。

複数の文字を並べた `\u{...}` は、それぞれの文字を1文字のエスケープで続けて書いたのと同じです。
量指定子は最後の文字だけに付きます (`\u{61 62}+` は `a` と `b+`)。
文字クラスの中では、それぞれの文字が1つのitemで、範囲の端になるのは `-` に隣り合う文字だけです (`[\u{61 62}-z]` は `a` と `b-z`)。
`\x{...}` も同じです。

サロゲート (U+D800〜U+DFFF) はエラー `INVALID_CODE_POINT`、U+10FFFFより大きい値はエラー `CODE_POINT_OUT_OF_RANGE` です。
`\u{...}` の括弧の中が空ならエラー `EMPTY_CODE_ESCAPE_BRACE`、16進数の数字と区切り以外の文字はエラー `INVALID_CODE_ESCAPE`、閉じていなければエラー `UNTERMINATED_CODE_ESCAPE` です。
UnicodeのエスケープはUnicodeのエンコーディングでだけ使えます。
ほかのエンコーディングではエラー `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` です。

> **テストケース**: `esc_unicode`
>
> * `/\u0041/ =~ "A"` => MATCH `[(0, 1)]`
> * `/\u3042/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/\u{3042}/ =~ "あ"` => MATCH `[(0, 3)]`
> * `/\u{3042 3044}/ =~ "あい"` => MATCH `[(0, 6)]`
> * `/\u{ 3042 <TAB> 3044 }/ =~ "あい"` => MATCH `[(0, 6)]`
> * `/\A\u{61 62}+\z/ =~ "abb"` => MATCH `[(0, 3)]`
> * `/\A\u{61 62}+\z/ =~ "abab"` => NO MATCH
> * `/[\u{61 62}-z]/ =~ "c"` => MATCH `[(0, 1)]`
> * `/\u{3042<LF>3044}/ =~ "あい"` => ERROR `INVALID_CODE_ESCAPE` (onigmo=MATCH `[(0, 6)]`)
> * `/\u{}/ =~ "a"` => ERROR `EMPTY_CODE_ESCAPE_BRACE`
> * `/\u{3042/ =~ "a"` => ERROR `UNTERMINATED_CODE_ESCAPE`
> * `/\uD83D/ =~ "a"` => ERROR `INVALID_CODE_POINT`
> * `/\u{110000}/ =~ "a"` => ERROR `CODE_POINT_OUT_OF_RANGE`
> * `/\u3042/ =~ "あ"` (enc=UTF-16LE) => MATCH `[(0, 2)]` (onigmo=NO MATCH)
> * `/\u3042/ =~ "あ"` (enc=Windows-31J) => ERROR `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING`
>
> 区切りの改行はOnigmoでは使えました ([`newline_in_unicode_escape`](./onigmo_quirks/newline_in_unicode_escape.md))。
> UTF-16LEのパターンの `\u3042` はOnigmoではマッチしませんでした ([`unicode_escape_in_utf16`](./onigmo_bugs/unicode_escape_in_utf16.md))。

### 文字のコード

`\x{H...}` はパターンのエンコーディングでの文字のコード (16進数) で文字を表します。
Unicodeのエンコーディングでは符号位置、Shift_JISやEUC-JPではその文字のバイト列を1つの数として読んだ値、ASCII-8BITではバイトの値です。
`\u{...}` と同じく、空白で区切って複数の文字を並べて書けます。
文字クラスの範囲の端にも書けます。

コードは8桁まで書けます。
そのエンコーディングの文字のコードにならない値はエラー `INVALID_CODE_POINT`、そのエンコーディングのコードの範囲を超える値と、8桁を超えるものはエラー `CODE_POINT_OUT_OF_RANGE` です。
括弧の中の誤りは `\u{...}` と同じエラーです。

> **テストケース**: `esc_code`
>
> * `/\x{41}/ =~ "A"` => MATCH `[(0, 1)]` (onigmo=ERROR `"invalid hex escape"`)
> * `/\x{3042 3044}/ =~ "あい"` => MATCH `[(0, 6)]` (onigmo=ERROR `"invalid hex escape"`)
> * `/\x{82A0}/ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]` (onigmo=ERROR `"invalid hex escape"`)
> * `/\x{A4A2}/ =~ "あ"` (enc=EUC-JP) => MATCH `[(0, 2)]` (onigmo=ERROR `"invalid hex escape"`)
> * `/\x{E3}/ =~ "\xE3"` (enc=ASCII-8BIT) => MATCH `[(0, 1)]` (onigmo=ERROR `"invalid hex escape"`)
> * `/\x{3042}/ =~ "あ"` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/[\x{3041}-\x{3093}]/ =~ "い"` => MATCH `[(0, 3)]` (onigmo=ERROR `"invalid hex escape"`)
> * `/\x{D800}/ =~ "a"` => ERROR `INVALID_CODE_POINT`
> * `/\x{FF}/ =~ "a"` (enc=Windows-31J) => ERROR `INVALID_CODE_POINT`
> * `/\x{110000}/ =~ "a"` => ERROR `CODE_POINT_OUT_OF_RANGE`
> * `/\x{100}/ =~ "a"` (enc=ASCII-8BIT) => ERROR `CODE_POINT_OUT_OF_RANGE`
> * `/\x{123456789}/ =~ "a"` => ERROR `CODE_POINT_OUT_OF_RANGE`
> * `/\x{}/ =~ "a"` => ERROR `EMPTY_CODE_ESCAPE_BRACE`
> * `/\x{4G}/ =~ "a"` => ERROR `INVALID_CODE_ESCAPE`
>
> UTF-16LEのパターンでは、いまのRubyでも `\x{...}` を書けました。
> `\x{...}` はNarakuの拡張です ([`code_escapes`](./naraku_extensions/code_escapes.md))。

### 文字の名前

`\N{名前}` はUnicodeの文字の名前で文字を表します (例: `\N{LATIN SMALL LETTER A}`)。
名前の照合は[UAX #44](https://www.unicode.org/reports/tr44/) のUAX44-LM2に従います。
大文字・小文字、空白、`_` を無視し、`-` は語の途中にあるものだけを無視します。
`{` の続かない `\N` は[未知のエスケープ](#未知のエスケープ)です。

複数の文字は `\N{...}` を並べて書きます。
名前の付いた文字の列 (`NamedSequences.txt` の名前) は、複数の文字の列を表します。
文字の列は `(*class_sets)` のもとでだけ使えます。ほかではエラー `CLASS_SETS_REQUIRED` です。

名前は、マッチングするエンコーディング ([エンコーディング](./encoding.md#マッチングのエンコーディング)) のcharsetで解決します。
そのエンコーディングで表せない文字の名前は、エラー `CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN` です。
どの文字の名前でもない名前はエラー `INVALID_CHAR_NAME_IN_PATTERN` です。
文字の名前を持たないcharset (US-ASCIIなどの互換のcharset) では、エラー `UNSUPPORTED_CHAR_NAME_IN_PATTERN` です。
charsetは[エンコーディング](./encoding.md)で説明します。
名前が空ならエラー `EMPTY_CHAR_NAME`、閉じていなければエラー `UNTERMINATED_CHAR_NAME` です。

> **テストケース**: `esc_char_name`
>
> * `/\N{LATIN SMALL LETTER A}/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=NO MATCH)
> * `/\N{latin_small_letter_a}/ =~ "a"` => MATCH `[(0, 1)]` (onigmo=NO MATCH)
> * `/\N{HIRAGANA LETTER A}\N{HIRAGANA LETTER I}/ =~ "あい"` => MATCH `[(0, 6)]` (onigmo=NO MATCH)
> * `/\N{BED}/ =~ "\u{1F6CF}"` => MATCH `[(0, 4)]` (onigmo=NO MATCH)
> * `/(*unicode_consistent)\N{HIRAGANA LETTER A}/ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/\N{HIRAGANA LETTER A}/ =~ "あ"` (enc=Windows-31J) => ERROR `UNSUPPORTED_CHAR_NAME_IN_PATTERN` (onigmo=NO MATCH)
> * `/\N{NO SUCH NAME}/ =~ "a"` => ERROR `INVALID_CHAR_NAME_IN_PATTERN` (onigmo=NO MATCH)
> * `/(*unicode_consistent)\N{LATIN SMALL LETTER E WITH ACUTE}/ =~ "a"` (enc=Windows-31J) => ERROR `CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN`
> * `/\N{LATIN SMALL LETTER A}/s =~ "a"` => ERROR `UNSUPPORTED_CHAR_NAME_IN_PATTERN` (onigmo=NO MATCH)
> * `/\N{KEYCAP NUMBER SIGN}/ =~ "#\u{FE0F}\u{20E3}"` => ERROR `CLASS_SETS_REQUIRED` (onigmo=NO MATCH)
> * `/(*class_sets)\N{KEYCAP NUMBER SIGN}/ =~ "#\u{FE0F}\u{20E3}"` => MATCH `[(0, 7)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/\N{}/ =~ "a"` => ERROR `EMPTY_CHAR_NAME` (onigmo=NO MATCH)
> * `/\N/ =~ "N"` => MATCH `[(0, 1)]`
>
> `\N{名前}` は、いまのRubyでは未知のエスケープ `\N` と文字の並びで、Narakuでは意味が変わります ([`character_names`](./naraku_extensions/character_names.md))。
> `\N{BED}` のように、16進数の数字だけでできた名前もあります。

## ドット

`.` は改行 (`\n`) を除く任意の1文字にマッチします。
`m` フラグが有効なときは、改行にもマッチします。

> **テストケース**: `dot_simple`
>
> * `/./ =~ "A"` => MATCH `[(0, 1)]`
> * `/./ =~ "\n"` => NO MATCH
> * `/./ =~ "\r"` => MATCH `[(0, 1)]`
> * `/./m =~ "\n"` => MATCH `[(0, 1)]`
> * `/(?m)./ =~ "\n"` => MATCH `[(0, 1)]`
> * `/./ =~ "あ"` => MATCH `[(0, 3)]`
> * `/./ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]`

## 改行

`\R` は改行にマッチします。
`\r\n` (CR LF) か、`\n` (0x0A) から `\r` (0x0D) までの1文字です。
UnicodeのエンコーディングではU+0085、U+2028、U+2029の1文字にもマッチします。
`\R` はアトミックで、`\r\n` にマッチしたあとに続きが失敗しても、`\r` だけにマッチする候補には戻りません。
後読みの中で後ろ向きに読むときも同じで、いまの位置の前が `\r\n` なら、`\r\n` の全体を読み、`\n` だけを読む候補には戻りません。

> **テストケース**: `newline_simple`
>
> * `/\R/ =~ "A"` => NO MATCH
> * `/\R/ =~ "\n"` => MATCH `[(0, 1)]`
> * `/\R/ =~ "\v"` => MATCH `[(0, 1)]`
> * `/\R/ =~ "\f"` => MATCH `[(0, 1)]`
> * `/\R/ =~ "\r"` => MATCH `[(0, 1)]`
> * `/\R/ =~ "\r\n"` => MATCH `[(0, 2)]`
> * `/\R\n/ =~ "\r\n"` => NO MATCH
> * `/(?<=\R)x/ =~ "\r\nx"` => MATCH `[(2, 3)]` (onigmo=ERROR `"invalid pattern in look-behind"`)
> * `/(?<=\r\R)x/ =~ "\r\nx"` => NO MATCH (onigmo=ERROR `"invalid pattern in look-behind"`)
> * `/\R/ =~ "\u{85}"` => MATCH `[(0, 2)]`
> * `/\R/ =~ "\u{2028}"` => MATCH `[(0, 3)]`
> * `/(?a)\R/ =~ "\u{2029}"` => MATCH `[(0, 3)]`
>
> 後読みの中の `\R` は、Onigmoでは書けませんでした ([`unrestricted_lookbehind`](./naraku_extensions/unrestricted_lookbehind.md))。

## 書記素クラスタ

`\X` はいまの位置から次の書記素クラスタの境界までにマッチします。
後読みの中で後ろ向きに読むときは、いまの位置から前の境界までにマッチします。
文字列の終わり (後ろ向きなら先頭) ではマッチしません。

境界はマッチングを始めた位置からではなく文字列の全体を先頭から区切って求めます。
そのため、書記素クラスタの途中から始めても、`\X` はそのクラスタの残りにマッチします。
`\y` (書記素クラスタの境界) と同じ境界です ([アサーション](./assertions.md))。

境界の求め方はcharsetで決まります。
Unicodeのエンコーディングでは、[UAX #29](https://www.unicode.org/reports/tr29/) の拡張書記素クラスタです。
ほかのエンコーディングでは、互換のcharsetでは `\r\n` か1文字、`(*unicode_consistent)` のもとではUnicodeへの対応を通してUAX #29を当てます ([エンコーディング](./encoding.md))。
`a` フラグの影響は受けません。

> **テストケース**: `gc_simple`
>
> * `/\X/ =~ "a"` => MATCH `[(0, 1)]`
> * `/\X/ =~ "か\u{309A}"` => MATCH `[(0, 6)]`
> * `/\X/ =~ "\u{1100}\u{1161}\u{11A8}"` => MATCH `[(0, 9)]`
> * `/\X/ =~ "\u{1F1EF}\u{1F1F5}"` => MATCH `[(0, 8)]`
> * `/\X/ =~ "\r\n"` => MATCH `[(0, 2)]`
> * `/\X/ =~ ""` => NO MATCH
> * `/(?a)\X/ =~ "か\u{309A}"` => MATCH `[(0, 6)]`

> **テストケース**: `gc_from_inside`
>
> * `/\X/ =~ "\u{1F1EF}\u{1F1F5}\u{1F1FA}\u{1F1F8}"` at 4 => MATCH `[(4, 8)]` (onigmo=MATCH `[(4, 12)]`)
> * `/\X/ =~ "e\u{301}x"` at 1 => MATCH `[(1, 3)]`
>
> 1つ目は日本とアメリカの国旗です。
> 位置4は日本の国旗の2つ目の地域指示子の始まりで、書記素クラスタの境界ではありません。
> `\X` は日本の国旗の残り (位置8まで) にマッチします。
> Onigmoは位置4をクラスタの始まりとみなすので、2つ目と3つ目の地域指示子を1つのクラスタとして読みます ([`grapheme_cluster_from_inside`](./onigmo_bugs/grapheme_cluster_from_inside.md))。

> **テストケース**: `gc_backward`
>
> * `/(?<=\X)x/ =~ "か\u{309A}x"` => MATCH `[(6, 7)]` (onigmo=ERROR `"invalid pattern in look-behind"`)
> * `/(?<=\A\X)x/ =~ "か\u{309A}x"` => MATCH `[(6, 7)]` (onigmo=ERROR `"invalid pattern in look-behind"`)
>
> 後読みの中の `\X` はOnigmoではエラーでした ([`unrestricted_lookbehind`](./naraku_extensions/unrestricted_lookbehind.md))。

> **テストケース**: `gc_non_unicode`
>
> * `/\X/ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/\X/ =~ "\r\n"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/\X\n/ =~ "\r\n"` (enc=Windows-31J) => NO MATCH
