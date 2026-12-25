---
translation: ../../en/spec/encoding.md
translation_sha256: 7e2a957dd1d92222cceeeae9a9a615a1d9e1156f11227902dce9cba7ec2e6e37
---
# エンコーディング

このファイルは、エンコーディングの性質、パターンと文字列がそれぞれ持つエンコーディング、パターンが文字列にマッチするときのエンコーディング、文字の性質を決めるcharset、エンコーディングで変わる規則を説明します。

## エンコーディングの性質

- ASCII互換: ASCIIの文字を、ASCIIと同じ1バイト (0x00〜0x7F) で表すエンコーディングです。
  UTF-8、EUC-JP、Windows-31J、ISO-8859-1、US-ASCII、ASCII-8BITなどがASCII互換です。
  UTF-16LEやUTF-32LEなどはASCII互換ではありません。
- Unicodeのエンコーディング: UTF-8、UTF-16、UTF-32などです。
  文字の性質を決めるcharsetは、Unicodeのエンコーディングとそれ以外のエンコーディングで異なります ([charset](#charset))。

使えるエンコーディングは[エンコーディングの一覧](./encoding_list.md)にあります。

## パターンのエンコーディング

パターンは、エンコーディングと、それが固定されているかどうかを持ちます。

`Regexp.new` では、エンコーディングはパターンの文字列のエンコーディングで、固定しません。
`Regexp.new` の引数で次のように変わります。

- `Regexp::FIXEDENCODING`: エンコーディングを固定します。
- `Regexp::NOENCODING`: エンコーディングをASCII-8BITにします。
  固定はしません。

正規表現リテラルでは、エンコーディングはソースのエンコーディングで、固定しません。
フラグで次のように変わります。

- `u`、`e`、`s`: エンコーディングを、それぞれUTF-8、EUC-JP、Windows-31Jに固定します (`Regexp::FIXEDENCODING` が付きます)。
- `n`: `Regexp::NOENCODING` と同じです。

### エンコーディングの自動の固定

`Regexp.new` の引数やフラグで固定しなくても、パターンが次のどれかに当たれば、エンコーディングは固定されます。

- エンコーディングがASCII互換でない。
- パターンが書く文字に、ASCIIの外の文字がある。
  パターンが書く文字とは、文字リテラル、文字クラスの中の文字と範囲の端、文字を表すエスケープ (バイトのエスケープ、`\u{...}`、`\x{...}` など) が表す文字です。
- `\p{...}` (`\P{...}`、`\p{^...}` を含む) か `(*character_names)` のもとの `\N{...}` に、US-ASCIIのcharsetで使えない名前がある。
- グループの名前に、ASCIIの外の文字がある。

文字の集合を表すもの (`\w`、`[[:lower:]]`、`\X` など) は、ASCIIの外の文字にマッチしても、エンコーディングを固定しません。
コメント (`(?#...)` と、`x` フラグのもとの `#` から行の終わりまで) は文字を書くものではないので、ASCIIの外の文字を含んでいてもエンコーディングを固定しません。
グループの名前は文字を書くものではありませんが、パターンのエンコーディングの文字列として外に出る (`Regexp#names` など) ので、ASCIIの外の文字があればエンコーディングを固定します。
`\p{...}` も、US-ASCIIのcharsetで使える名前 (`\p{Alpha}` など) なら、エンコーディングを固定しません。

この判定はパターンのエンコーディングで行います。
エンコーディングが固定されていないパターンでは、`\p{...}` と `\N{...}` の名前と、文字の集合は、マッチングするエンコーディングのcharsetで決まります。

エンコーディングが固定されていないパターンは、ASCII互換のエンコーディングの文字列に、その文字列のエンコーディングでマッチします ([マッチングのエンコーディング](#マッチングのエンコーディング))。

パターンのエラーのほとんどは、パターンだけで、パターンのエンコーディングで決まります。
次のエラーは、マッチングのエンコーディングで変わりうるので、マッチングのエンコーディングごとに決まります。

- `(*class_sets)` のもとの、文字列を含む集合の補集合 (`COMPLEMENT_OF_STRINGS`)。
  `i` フラグで閉じた集合は、charsetで変わります。
- エンジンが実装の設定 ([実装の設定](./flags-and-switches.md#実装の設定)) と、パターンから作るものの大きさの上限で返すエラー。

パターンだけで決まるエラーがあれば、マッチングのエンコーディングによらず、そのエラーです。

Rubyと同じく、エンコーディングが自動で固定されたパターンにも `Regexp::FIXEDENCODING` が付きます (`Regexp#fixed_encoding?` が真)。
エンコーディングが固定されていないパターンは、エンコーディングとしてUS-ASCIIを示します (`Regexp#encoding`)。

> **テストケース**: `encoding_not_fixed`
>
> * `/\A[[:lower:]]x/i =~ "ssx"` => MATCH `[(0, 3)]` (onigmo=NO MATCH)
> * `/\A[[:lower:]]x/i =~ "ssx"` (string_enc=Windows-31J) => NO MATCH
> * `/\p{Alpha}/ =~ "あa"` (string_enc=EUC-JP) => MATCH `[(2, 3)]` (onigmo=ERROR `"incompatible encoding regexp match (UTF-8 regexp with EUC-JP string)"`)
> * `/a(?#é)/ =~ "あa"` (string_enc=EUC-JP) => MATCH `[(2, 3)]` (onigmo=ERROR `"incompatible encoding regexp match (UTF-8 regexp with EUC-JP string)"`)
> * `/a#é/x =~ "あa"` (string_enc=EUC-JP) => MATCH `[(2, 3)]` (onigmo=ERROR `"incompatible encoding regexp match (UTF-8 regexp with EUC-JP string)"`)
> * `/(*class_sets)[^[:alpha:]]/i =~ "1"` (string_enc=Windows-31J) => MATCH `[(0, 1)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*class_sets)[^[:alpha:]]/i =~ "1"` => ERROR `COMPLEMENT_OF_STRINGS` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> 1つ目は、パターンがUTF-8の文字列にUTF-8でマッチするので、`ss` が `ß` の小文字の文字列として `[[:lower:]]` に読まれます。
> いまのRubyでは、ASCIIの文字だけの文字列には、パターンがUS-ASCIIでマッチしていたので、文字列の中身でマッチの結果が変わりました ([`unfixed_pattern_on_ascii_string`](./onigmo_bugs/unfixed_pattern_on_ascii_string.md))。
> 3つ目から5つ目は、いまのRubyでは `\p{...}` とコメントがあるとパターンのエンコーディングが固定されていました ([`fixed_by_what_is_read`](./onigmo_quirks/fixed_by_what_is_read.md))。
> 最後の2つは、UTF-8では `[:alpha:]` を `i` で閉じると `ß` の `ss` を含むので、補集合がエラーになります。
> Windows-31Jでは文字列を含まないので、エラーになりません。

> **テストケース**: `group_names_fix_encoding`
>
> * `/(?<あ>.)/ =~ "あa"` (string_enc=EUC-JP) => ERROR `INCOMPATIBLE_ENCODING` (onigmo=ERROR `"incompatible encoding regexp match (UTF-8 regexp with EUC-JP string)"`)
> * `/(?<あ>.)/ =~ "a"` (string_enc=EUC-JP) => MATCH `[(0, 1), (0, 1)]`
> * `/(?<あ>.)/ =~ "あ"` (enc=EUC-JP) => MATCH `[(0, 2), (0, 2)]`
> * `/(?<あ>.)/ =~ "あ"` (enc=EUC-JP, string_enc=UTF-8) => ERROR `INCOMPATIBLE_ENCODING` (onigmo=ERROR `"incompatible encoding regexp match (EUC-JP regexp with UTF-8 string)"`)
> * `/(?<a>.)/ =~ "あ"` (string_enc=EUC-JP) => MATCH `[(0, 2), (0, 2)]`
>
> 名前の `あ` が、パターンのエンコーディングをUTF-8やEUC-JPに固定します。
> 固定されたパターンは、ほかのエンコーディングの文字列には、ASCIIの文字だけのときにマッチします。
> 名前がASCIIの文字だけなら、エンコーディングは固定されません。

### UTF-8への昇格

Unicodeでないエンコーディングのパターンが、ASCIIの外の文字をUnicodeのエスケープ (`\uHHHH`、`\u{H...}`) で書くと、パターンはUTF-8のパターンに昇格し、エンコーディングはUTF-8に固定されます。
Rubyの文字列リテラル `"\u3042"` が、ソースのエンコーディングによらずUTF-8の文字列になるのと同じです。
このため、固定されたエンコーディングが、渡されたパターンのエンコーディングと異なることがあります。

昇格するのは、次のすべてに当たるときです。

- エンコーディングが固定されていない。
  `Regexp::NOENCODING` (フラグ `n`) もない。
- パターンのバイトがすべてASCIIである。
- バイトのエスケープと `\x{...}` が、ASCIIの外の文字を書いていない。

昇格しないときは、パターンを元のエンコーディングで読み、ASCIIの外の文字のUnicodeのエスケープはエラー `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` です。

> **テストケース**: `unicode_escape_promotes_to_utf8`
>
> * `/\u3042/ =~ "あ"` (enc=EUC-JP, string_enc=UTF-8) => MATCH `[(0, 3)]`
> * `/\u3042/ =~ "あ"` (enc=EUC-JP) => ERROR `INCOMPATIBLE_ENCODING` (onigmo=ERROR `"incompatible encoding regexp match (UTF-8 regexp with EUC-JP string)"`)
> * `/\p{Hiragana}\u3042/ =~ "ああ"` (enc=Windows-31J, string_enc=UTF-8) => MATCH `[(0, 6)]`
> * `/\u3042/s =~ "a"` => ERROR `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` (onigmo=ERROR `"incompatible character encoding"`)
> * `/\u3042/n =~ "a"` => ERROR `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` (onigmo=ERROR `"incompatible character encoding"`)
> * `/あ\u3042/ =~ "a"` (enc=EUC-JP) => ERROR `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` (onigmo=ERROR `"UTF-8 character in non UTF-8 regexp"`)
> * `/\u3042\xA4\xA2/ =~ "a"` (enc=EUC-JP) => ERROR `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` (onigmo=ERROR `"escaped non ASCII character in UTF-8 regexp"`, onigmo/prism=ERROR `"UTF-8 mixed within EUC-JP source"`)
>
> 1つ目と2つ目は、EUC-JPのパターンがUTF-8に昇格するので、UTF-8の文字列にマッチし、EUC-JPの `あ` にはマッチングできません。
> 最後の2つは、パターンがほかにもASCIIの外の文字を書くので昇格しません。

### ASCII-8BITへの昇格

US-ASCIIのパターンが、0x80以上のバイトをバイトのエスケープ (`\x80`、`\200`、`\M-a` など) で書くと、パターンはASCII-8BITのパターンに昇格し、エンコーディングはASCII-8BITに固定されます ([文字](./characters.md#バイトのエスケープ))。
Rubyの正規表現リテラル `/\x80/` が、US-ASCIIのソースではASCII-8BITの正規表現になるのと同じです。
このため、固定されたエンコーディングが、渡されたパターンのエンコーディングと異なることがあります。

昇格するのは、次のすべてに当たるときです。

- パターンのエンコーディングがUS-ASCIIである。
- エンコーディングが固定されていない。
- バイトのエスケープが、0x80以上のバイトを書いている。

昇格したパターンは、全体をASCII-8BITで読みます。
US-ASCIIではエラー `CODE_POINT_OUT_OF_RANGE` の `\x{80}` も、昇格したパターンではバイト0x80です。
`\x{...}` はバイトのエスケープではないので、`\x{80}` だけでは昇格しません。
ASCIIの外の文字を書くUnicodeのエスケープが同じパターンにあるときは、バイトのエスケープがASCIIの外の文字を書くのでUTF-8には昇格せず ([UTF-8への昇格](#utf-8への昇格))、ASCII-8BITに昇格したパターンでエラー `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` です。

昇格しないときは、パターンをUS-ASCIIで読み、0x80以上のバイトはUS-ASCIIの文字にならないので、エラー `INVALID_ESCAPED_BYTE_SEQUENCE` です。

> **テストケース**: `byte_escape_promotes_to_ascii_8bit`
>
> * `/\x80/ =~ "\x80"` (enc=US-ASCII, string_enc=ASCII-8BIT) => MATCH `[(0, 1)]`
> * `/[\200-\377]/ =~ "\xFF"` (enc=US-ASCII, string_enc=ASCII-8BIT) => MATCH `[(0, 1)]`
> * `/\M-a\C-\M-a/ =~ "\xE1\x81"` (enc=US-ASCII, string_enc=ASCII-8BIT) => MATCH `[(0, 2)]`
> * `/\x80|a/ =~ "a"` (enc=US-ASCII, string_enc=UTF-8) => MATCH `[(0, 1)]`
> * `/\xE3\x81\x82/ =~ "あ"` (enc=US-ASCII, string_enc=UTF-8) => ERROR `INCOMPATIBLE_ENCODING` (onigmo=MATCH `[(0, 3)]`, onigmo/literal=ERROR `"incompatible encoding regexp match (BINARY (ASCII-8BIT) regexp with UTF-8 string)"`)
> * `/\x{80}\x80/ =~ "\x80\x80"` (enc=US-ASCII, string_enc=ASCII-8BIT) => MATCH `[(0, 2)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\u3042\x80/ =~ "a"` (enc=US-ASCII) => ERROR `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` (onigmo=ERROR `"invalid code point value"`, onigmo/parse.y=ERROR `"escaped non ASCII character in UTF-8 regexp"`, onigmo/prism=ERROR `"UTF-8 mixed within US-ASCII source"`)
> * `/\x80\u3042/ =~ "a"` (enc=US-ASCII) => ERROR `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` (onigmo=ERROR `"invalid code point value"`, onigmo/parse.y=ERROR `"UTF-8 character in non UTF-8 regexp"`, onigmo/prism=ERROR `"UTF-8 mixed within US-ASCII source"`)
> * `/\x80/ =~ "a"` => ERROR `INVALID_ESCAPED_BYTE_SEQUENCE` (onigmo=ERROR `"invalid multibyte escape"`)
>
> 4つ目と5つ目は、ASCII-8BITに固定されたパターンが、ASCIIの文字だけの文字列にはマッチし、UTF-8の `あ` にはマッチングできないことを示します。
> いまのRubyでは、`Regexp.new` に渡したUS-ASCIIのパターンはUS-ASCIIのままで固定されず、バイトのエスケープは文字列のエンコーディングで読まれていました ([`unfixed_byte_escapes_in_us_ascii`](./onigmo_quirks/unfixed_byte_escapes_in_us_ascii.md))。
> 6つ目の `\x{...}` はNarakuの拡張です ([`code_escapes`](./naraku_extensions/code_escapes.md))。
> 最後は、UTF-8のパターンでは昇格せず、`\x80` がUTF-8の文字にならないのでエラーです。

## 文字列のエンコーディング

文字列は、バイト列と、そのエンコーディングを持ちます。

ASCII互換のエンコーディングの文字列で、すべてのバイトが0x80より小さいものを、ASCIIの文字だけの文字列と呼びます。
ASCIIの文字だけの文字列は、どのASCII互換のエンコーディングで読んでも、同じ文字の並びです。

## マッチングのエンコーディング

パターンは、次のエンコーディングで文字列にマッチします。

- 文字列のエンコーディングがパターンのエンコーディングと同じなら、そのエンコーディング。
- パターンのエンコーディングが固定されていなくて、文字列のエンコーディングがASCII互換なら、文字列のエンコーディング。
- パターンのエンコーディングが固定されていて、パターンと文字列のエンコーディングがどちらもASCII互換で、文字列がASCIIの文字だけなら、パターンのエンコーディング。
- それ以外はエラーです (Rubyの `Encoding::CompatibilityError`)。

> **テストケース**: `encoding_fixed`
>
> * `/é/ =~ "abc"` (string_enc=EUC-JP) => NO MATCH
> * `/é/ =~ "é"` (string_enc=EUC-JP) => ERROR `INCOMPATIBLE_ENCODING` (onigmo=ERROR `"incompatible encoding regexp match (UTF-8 regexp with EUC-JP string)"`)
> * `/\p{Lu}/ =~ "A"` (string_enc=EUC-JP) => MATCH `[(0, 1)]`
> * `/[[:alpha:]]/u =~ "a"` (string_enc=EUC-JP) => MATCH `[(0, 1)]`
> * `/[[:alpha:]]/u =~ "あ"` (string_enc=EUC-JP) => ERROR `INCOMPATIBLE_ENCODING` (onigmo=ERROR `"incompatible encoding regexp match (UTF-8 regexp with EUC-JP string)"`)
> * `/a/ =~ "a"` (enc=UTF-16LE, string_enc=UTF-8) => ERROR `INCOMPATIBLE_ENCODING` (onigmo=ERROR `"incompatible encoding regexp match (UTF-16LE regexp with UTF-8 string)"`)
>
> `\p{Lu}` はUS-ASCIIのcharsetで使えない名前なので、パターンのエンコーディングはUTF-8に自動で固定されます。
> `/[[:alpha:]]/u` は、フラグ `u` でUTF-8に固定されています。
> EUC-JPの `"a"` にマッチするのは、文字列がASCIIの文字だけなので、パターンがUTF-8でマッチするためです。
> `"あ"` はASCIIの文字だけではないので、エラーです。

## charset

文字の性質 (文字タイプ、POSIXブラケット、`\p{...}`、case folding、文字の名前) は、charsetで決まります。
Unicodeのエンコーディングのcharsetは、Unicodeの文字データベースのとおりです。
Unicodeの文字データベースの版はRubyと同じで、いまはUnicode 18.0です。

Unicodeでないエンコーディングはcharsetを2つ持ちます。

- 互換のcharset (デフォルト): いまのRubyの挙動を保ちます。
  ただし、同じ問いに経路で違う答えを返すものと、明らかな誤りは直します ([`compat_charset_fixes`](./onigmo_bugs/compat_charset_fixes.md))。
- 一貫したcharset (`(*unicode_consistent)` のもと): それぞれの文字はUnicodeへの対応で写した先の文字の性質を持ちます。

charsetはスイッチ `(*unicode_consistent)` でパターンやグループごとに選びます ([フラグとスイッチ](./flags-and-switches.md#スイッチ))。
`\p{...}` に書ける名前もcharsetで決まります ([文字クラス](./classes.md#プロパティ))。

> **テストケース**: `charset_switch`
>
> * `/[[:alpha:]]/ =~ "あ"` (enc=EUC-JP) => NO MATCH
> * `/(*unicode_consistent)[[:alpha:]]/ =~ "あ"` (enc=EUC-JP) => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?:(*unicode_consistent)[[:alpha:]])|[[:alpha:]]/ =~ "あ"` (enc=EUC-JP) => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(?:(*unicode_consistent)a)|[[:alpha:]]/ =~ "あ"` (enc=EUC-JP) => NO MATCH (onigmo=ERROR `"target of repeat operator is not specified"`)

## エンコーディングで変わる規則

ほかのファイルは、UTF-8、US-ASCII、ASCII-8BITのパターンと文字列の規則を、スイッチ `(*unicode_consistent)` のないときについて書きます。
この節はほかのエンコーディングと `(*unicode_consistent)` のもとで、その規則がどう変わるかをまとめます。

### 文字

文字リテラルとドットは、そのエンコーディングの1文字を読みます。

> **テストケース**: `enc_chars`
>
> * `/あ/ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/./ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/表<LF>/ =~ "表\n"` (enc=Windows-31J) => MATCH `[(0, 3)]`
>
> Windows-31Jの `表` は0x95 0x5Cで、2バイト目は `\` ではありません。

### バイトのエスケープ

バイトのエスケープの連なりは、パターンのエンコーディングで文字に区切ります ([文字](./characters.md#バイトのエスケープ))。
UTF-16のようなASCII互換でないエンコーディングでも、バイトのエスケープを並べて1つの文字を書けます。
UTF-16LEの `\x41` だけではエラーで、`\x41\x00` が `A` です。
エスケープしたバイトと、パターンにそのまま書いた文字を混ぜて1つの文字を書けないのは、このためです。
制御文字のエスケープ (`\n` など) と、特別な意味を持つ文字のエスケープ (`\\` など) は、バイトではなく文字を表します。
UTF-16LEの `\n` はU+000Aの1文字 (0x0A 0x00) です。

> **テストケース**: `enc_byte_sequences`
>
> * `/\x95\x5C/ =~ "表"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/\x20\x00/ =~ " "` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/\x42\x30/ =~ "あ"` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/\x420/ =~ "あ"` (enc=UTF-16LE) => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` (onigmo=ERROR `"too short multibyte code string"`)
> * `/\x41/ =~ "A"` (enc=UTF-16LE) => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` (onigmo=ERROR `"too short multibyte code string"`)
> * `/\x00\xD8\x00\xDC/ =~ "\u{10000}"` (enc=UTF-16LE) => MATCH `[(0, 4)]`
> * `/\x00\xD8/ =~ "\u{10000}"` (enc=UTF-16LE) => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` (onigmo=ERROR `"too short multibyte code string"`)
> * `/\x90\x30\x81\x30/ =~ "\u{10000}"` (enc=GB18030) => MATCH `[(0, 4)]`
> * `/\x95\\/ =~ "表"` (enc=Windows-31J) => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` (onigmo=MATCH `[(0, 2)]`)
>
> `\x42\x30` はUTF-16LEの `あ` (U+3042) のバイト列です。
> `\x420` は、`\x42` のあとの `0` が1バイトではなく文字 (U+0030) なので、`\x42` だけでは文字になりません。
> 6つ目はU+10000のサロゲートペアで、7つ目は上位サロゲートだけなので文字になりません。
> 8つ目はGB18030の4バイトの文字 (U+10000) です。
> 9つ目は、Onigmoでは `\\` をバイト0x5Cとして読み、Windows-31Jの `表` でした ([`escaped_backslash_as_byte`](./onigmo_quirks/escaped_backslash_as_byte.md))。

> **テストケース**: `enc_control_escapes`
>
> * `/\n/ =~ "\n"` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/\\/ =~ "\\"` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/[\t]/ =~ "\t"` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/[\a-\e]/ =~ "\e"` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/\x41\n/ =~ "A\n"` (enc=UTF-16LE) => ERROR `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` (onigmo=ERROR `"too short multibyte code string"`)
>
> 5つ目は、`\x41` の連なりが `\n` で終わり、`\x41` だけでは文字にならないのでエラーです。

### Unicodeのエスケープ

Unicodeのエスケープは、Unicodeのエンコーディング (UTF-8、UTF-16、UTF-32など) では、すべての文字を書けます ([文字](./characters.md#unicodeのエスケープ))。
ほかのエンコーディングでは、ASCIIの文字 (U+007Fまで) を書けます。
ASCIIの外の文字を書くと、パターンはUTF-8のパターンに昇格します ([UTF-8への昇格](#utf-8への昇格))。
昇格しないときはエラー `UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING` です。

> **テストケース**: `enc_unicode_escapes`
>
> * `/\u3042/ =~ "あ"` (enc=UTF-16LE) => MATCH `[(0, 2)]` (onigmo=NO MATCH)
> * `/\u0041/ =~ "A"` (enc=Windows-31J) => MATCH `[(0, 1)]`
> * `/\u3042/ =~ "あ"` (enc=Windows-31J, string_enc=UTF-8) => MATCH `[(0, 3)]`
>
> UTF-16LEのパターンのUnicodeのエスケープは、Onigmoではマッチしませんでした ([`unicode_escape_in_utf16`](./onigmo_bugs/unicode_escape_in_utf16.md))。

### 文字のコード

`\x{H...}` の値は、Unicodeのエンコーディングでは符号位置、Shift_JISやEUC-JPではその文字のバイト列を1つの数として読んだ値です ([文字](./characters.md#文字のコード))。

> **テストケース**: `enc_code_escapes`
>
> * `/\x{82A0}/ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\x{A4A2}/ =~ "あ"` (enc=EUC-JP) => MATCH `[(0, 2)]` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
> * `/\x{3042}/ =~ "あ"` (enc=UTF-16LE) => MATCH `[(0, 2)]`
> * `/\x{FF}/ =~ "a"` (enc=Windows-31J) => ERROR `INVALID_CODE_POINT` (onigmo=ERROR `"invalid hex escape"`, onigmo/prism=ERROR `"invalid hex escape sequence"`)
>
> UTF-16LEのパターンでは、いまのRubyでも `\x{...}` を書けました。
> `\x{...}` はNarakuの拡張です ([`code_escapes`](./naraku_extensions/code_escapes.md))。

### 文字の名前

`(*character_names)` のもとの `\N{名前}` の名前は、マッチングするエンコーディングのcharsetで解決します ([文字](./characters.md#文字の名前))。
Unicodeのエンコーディングと、`(*unicode_consistent)` のもとでは、Unicodeの文字の名前を使えます。
そのエンコーディングで表せない文字の名前は、エラー `CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN` です。
Unicodeでないエンコーディングの互換のcharsetでは、文字の名前を使えず、エラー `UNSUPPORTED_CHAR_NAME_IN_PATTERN` です。

> **テストケース**: `enc_char_names`
>
> * `/(*unicode_consistent)(*character_names)\N{HIRAGANA LETTER A}/ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)\N{HIRAGANA LETTER A}/ =~ "あ"` (enc=Windows-31J) => ERROR `UNSUPPORTED_CHAR_NAME_IN_PATTERN` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*unicode_consistent)(*character_names)\N{LATIN SMALL LETTER E WITH ACUTE}/ =~ "a"` (enc=Windows-31J) => ERROR `CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(*character_names)\N{LATIN SMALL LETTER A}/s =~ "a"` => ERROR `UNSUPPORTED_CHAR_NAME_IN_PATTERN` (onigmo=ERROR `"target of repeat operator is not specified"`)

### 文字クラス

POSIXブラケットと文字タイプの集合は、Unicodeのエンコーディングでは[文字クラス](./classes.md#posixブラケット)の表のとおりです。
Unicodeでないエンコーディングの互換のcharsetでは、いまのRubyの集合を保ちます。

`\p{...}` に書ける名前はcharsetとエンコーディングで決まります ([文字クラス](./classes.md#プロパティ))。

- Unicodeのエンコーディングと、`(*unicode_consistent)` のもとでは、Unicodeの名前のすべて。
- 互換のcharsetのShift_JISとEUC-JPのエンコーディングでは、POSIXの名前と、`Latin`、`Greek`、`Cyrillic`、`Hiragana`、`Katakana`、`Han`。
- そのほかの互換のcharsetではPOSIXの名前だけ。

> **テストケース**: `enc_prop_names`
>
> * `/\p{Hiragana}/ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/\p{Lu}/ =~ "A"` (enc=Windows-31J) => ERROR `UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN` (onigmo=ERROR `"invalid character property name {Lu}"`)
> * `/(*unicode_consistent)\p{Lu}/ =~ "aA"` (enc=Windows-31J) => MATCH `[(1, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/\p{RGI_Emoji}/ =~ "a"` (enc=EUC-JP) => ERROR `UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN` (onigmo=ERROR `"invalid character property name {RGI_Emoji}"`)
> * `/(*string_escapes)\p{RGI_Emoji}/ =~ "a"` (enc=EUC-JP) => ERROR `UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN` (onigmo=ERROR `"target of repeat operator is not specified"`)
>
> スイッチ `(*名前)` はNarakuの拡張です ([`switches`](./naraku_extensions/switches.md))。

1バイトのエンコーディングでも、`(?a)` はPOSIXブラケットをASCIIの文字に限ります。

> **テストケース**: `enc_ascii_posix_brackets`
>
> * `/(?a)[[:alpha:]]/ =~ "É"` (enc=ISO-8859-1) => NO MATCH (onigmo=MATCH `[(0, 1)]`)
> * `/(?a)[[:upper:]]/ =~ "É"` (enc=ISO-8859-1) => NO MATCH (onigmo=MATCH `[(0, 1)]`)
> * `/(?a)[[:alpha:]]/ =~ "ж"` (enc=KOI8-R) => NO MATCH (onigmo=MATCH `[(0, 1)]`)
> * `/[[:alpha:]]/ =~ "É"` (enc=ISO-8859-1) => MATCH `[(0, 1)]`
>
> Onigmoでは、1バイトのエンコーディングで `(?a)` が `alpha`、`alnum`、`upper`、`lower`、`punct`、`space`、`blank`、`cntrl` を限りませんでした ([`ascii_flag_posix_bracket_single_byte`](./onigmo_bugs/ascii_flag_posix_bracket_single_byte.md))。

1バイトのエンコーディングでも、文字タイプ `\s` は、デフォルトとフラグ `a` のもとではASCIIの文字だけです ([文字クラス](./classes.md#文字タイプ))。

> **テストケース**: `enc_ascii_space`
>
> * `/\s/ =~ "\xA0"` (enc=ISO-8859-1) => NO MATCH (onigmo=MATCH `[(0, 1)]`)
> * `/[\s]/ =~ "\xA0"` (enc=ISO-8859-1) => NO MATCH (onigmo=MATCH `[(0, 1)]`)
> * `/\S/ =~ "\xA0"` (enc=ISO-8859-1) => MATCH `[(0, 1)]` (onigmo=NO MATCH)
> * `/\s/ =~ "\x9A"` (enc=KOI8-R) => NO MATCH (onigmo=MATCH `[(0, 1)]`)
> * `/(?u)\s/ =~ "\xA0"` (enc=ISO-8859-1) => MATCH `[(0, 1)]`
> * `/[[:space:]]/ =~ "\xA0"` (enc=ISO-8859-1) => MATCH `[(0, 1)]`
>
> Onigmoでは、1バイトのエンコーディングで `\s` と `[\s]` がASCIIの外の空白に一致し、`\S` が一致しませんでした ([`ascii_flag_posix_bracket_single_byte`](./onigmo_bugs/ascii_flag_posix_bracket_single_byte.md))。

`\w` に一致する文字は、`\W` を否定した `[^\W]` にも一致し、`[\W]` には一致しません。

> **テストケース**: `enc_word_complement`
>
> * `/(?u)\w/ =~ "한"` (enc=EUC-KR) => MATCH `[(0, 2)]`
> * `/(?u)[^\W]/ =~ "한"` (enc=EUC-KR) => MATCH `[(0, 2)]` (onigmo=NO MATCH)
> * `/(?u)[^\W\d]/ =~ "中"` (enc=GBK) => MATCH `[(0, 2)]` (onigmo=NO MATCH)
> * `/(?u)[^\W]/ =~ "中"` (enc=Big5) => MATCH `[(0, 2)]` (onigmo=NO MATCH)
> * `/(?u)[\W]/ =~ "한"` (enc=EUC-KR) => NO MATCH (onigmo=MATCH `[(0, 2)]`)
>
> Onigmoでは、2つ目から4つ目が一致せず、5つ目が一致しました ([`word_complement_in_multibyte`](./onigmo_bugs/word_complement_in_multibyte.md))。

### 改行と書記素クラスタ

`\R` は、UnicodeのエンコーディングではU+0085、U+2028、U+2029の1文字にもマッチします ([文字](./characters.md#改行))。

書記素クラスタ (`\X`、`\y`、`\Y`) は、Unicodeのエンコーディングでは[UAX #29](https://www.unicode.org/reports/tr29/) の拡張書記素クラスタです ([文字](./characters.md#書記素クラスタ))。
Unicodeでないエンコーディングでは、互換のcharsetでは `\r\n` か1文字です。
`(*unicode_consistent)` のもとでは、Unicodeへの対応を通してUAX #29を当てます。

> **テストケース**: `enc_grapheme_clusters`
>
> * `/\X/ =~ "あ"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/\X/ =~ "\r\n"` (enc=Windows-31J) => MATCH `[(0, 2)]`
> * `/\X\n/ =~ "\r\n"` (enc=Windows-31J) => NO MATCH
> * `/(*grapheme_cluster_boundaries)\r\Y\n/ =~ "\r\n"` (enc=Windows-31J) => MATCH `[(0, 2)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
