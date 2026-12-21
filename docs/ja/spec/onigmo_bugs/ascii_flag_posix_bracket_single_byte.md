---
translation: ../../../en/spec/onigmo_bugs/ascii_flag_posix_bracket_single_byte.md
translation_sha256: 5763392defbdc7b08909c67ea4dbe77309ca00f55ae22637ba3397a8cd847f0a
---
# 1バイトのエンコーディングで、`(?a)` が一部のPOSIXブラケットをASCIIに限らない

## 現在のOnigmo/Rubyの挙動

`(?a)` は、POSIXブラケットをASCIIの文字に限ります。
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

そのため、同じ `(?a)` が、`[[:graph:]]` には効いて `[[:alpha:]]` には効きません。

## Narakuの挙動

1バイトのエンコーディングでも、`(?a)` はすべてのPOSIXブラケットをASCIIの文字に限ります ([エンコーディング](../encoding.md#文字クラス)、テストケース `enc_ascii_posix_brackets`)。

## 理由

`(?a)` の意味は、ブラケットの種類やエンコーディングによらず1つです。
一部のブラケットにだけ効かないのは、誰かが選んだ規則ではなく、実装の漏れだと考えられます。
Onigmoでは、1バイトのエンコーディングのブラケットを作る処理で、ASCIIに限る上限が `graph`、`print`、`word` の分岐でしか使われていません。
