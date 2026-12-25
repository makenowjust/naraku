---
translation: ../../../en/spec/onigmo_bugs/ascii_flag_posix_bracket_single_byte.md
translation_sha256: 1a48f5f661fc7b2e3681567c80527c69c75186b64c1d13cdf3ffc857c646162d
---
# 1バイトのエンコーディングで、`\s` と、`(?a)` のもとの一部のPOSIXブラケットが、ASCIIに限られない

## 現在のOnigmo/Rubyの挙動

`(?a)` は、POSIXブラケットをASCIIの文字に限ります。
文字タイプ `\s` は、デフォルトとフラグ `a` のもとでは、ASCIIの文字だけです。
UTF-8では、そのとおりに動きます。

1バイトのエンコーディング (ISO-8859-1、ISO-8859-2、ISO-8859-15、Windows-1252、Windows-1251、KOI8-R で確認) では、`alpha`、`alnum`、`upper`、`lower`、`punct`、`space`、`blank`、`cntrl` が、`(?a)` のもとでもASCIIの外の文字に一致します。
`graph`、`print`、`word` は、正しく限られます。
(`digit` と `xdigit` は、ASCIIの外にこれらの文字がないので、違いが見えません。)

```ruby
e = Encoding::ISO_8859_1
Regexp.new("(?a)[[:alpha:]]".encode(e)) =~ "É".encode(e)   # => 0 (ASCIIに限られていない)
Regexp.new("(?a)[[:graph:]]".encode(e)) =~ "É".encode(e)   # => nil
Regexp.new("(?a)\\w".encode(e)) =~ "É".encode(e)           # => nil
```

そのため、同じ `(?a)` のもとで、`[[:graph:]]` はASCIIの文字に限られ、`[[:alpha:]]` は限られません。

ASCII互換の1バイトのエンコーディングのすべて (27個) で、`\s` と `[\s]` も、デフォルトでもフラグ `a` のもとでも、ASCIIの外の空白のバイト 0xA0 (KOI8-RとKOI8-Uでは0x9A) に一致します。
`\S` は、このバイトに一致しません。
ASCIIの外でこうなるのは、このバイトだけです。
UTF-8では、`\s` はU+00A0に一致しません。

```ruby
e = Encoding::ISO_8859_1
s = "\u00A0".encode(e)
Regexp.new("\\s".encode(e)) =~ s     # => 0 (ASCIIに限られていない)
Regexp.new("[\\s]".encode(e)) =~ s   # => 0
Regexp.new("\\S".encode(e)) =~ s     # => nil
Regexp.new("\\s") =~ "\u00A0"        # => nil (UTF-8)
```

原因は、Onigmoが1バイトのエンコーディングのブラケットを作る処理にあります。
この処理では、ASCIIに限る上限が `graph`、`print`、`word` の分岐でしか使われていません。
Onigmoは、文字クラスの外の `\s` も、`(?a)[[:space:]]` と同じ処理で、ASCIIに限る指定を付けて作ります。
そのため、`\s` も `(?a)[[:space:]]` と同じく、ASCIIに限られません。

## Narakuの挙動

1バイトのエンコーディングでも、`(?a)` はすべてのPOSIXブラケットをASCIIの文字に限ります ([エンコーディング](../encoding.md#文字クラス)、テストケース `enc_ascii_posix_brackets`)。
デフォルトとフラグ `a` のもとでは、`\s` と `[\s]` はどのエンコーディングでもASCIIの文字だけを含み、`\S` は0xA0に一致します ([文字クラス](../classes.md#文字タイプ)、[エンコーディング](../encoding.md#文字クラス)、テストケース `enc_ascii_space`)。
`[[:space:]]` と `(?u)\s` は、0xA0に一致します。

## 理由

`(?a)` の意味は、ブラケットの種類やエンコーディングによらず1つです。
`\s` がデフォルトでASCIIの文字だけであることも、エンコーディングによりません。
一部のブラケットと `\s` だけがASCIIに限られないのは、誰かが選んだ規則ではなく、実装の漏れだと考えられます。
