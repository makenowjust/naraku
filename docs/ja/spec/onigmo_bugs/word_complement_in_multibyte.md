---
translation: ../../../en/spec/onigmo_bugs/word_complement_in_multibyte.md
translation_sha256: e02db49d7b3fb327188d31044743d17901368692d95204ae87b36c0c5a4ff0ff
---
# EUC-KR、GBK、Big5で、`[\W]` と `[^\W]` が `\w` と食い違う

## 現在のOnigmo/Rubyの挙動

`\w` に一致する文字は、`\W` を否定した `[^\W]` にも一致し、`[\W]` には一致しないはずです。
EUC-KR、GBK、Big5 の 2 バイトの文字では、`(?u)` のもとでこれが食い違います。
`(?u)\w` に一致する文字に、`[^\W]` は一致せず、`[\W]` は一致します。
EUC-JP と Windows-31J は正常です。

```ruby
s = "한".encode("EUC-KR")
Regexp.new("(?u)\\w".encode("EUC-KR")) =~ s         # => 0
Regexp.new("(?u)[\\w]".encode("EUC-KR")) =~ s       # => 0
Regexp.new("(?u)[^\\W]".encode("EUC-KR")) =~ s      # => nil
Regexp.new("(?u)[^\\W\\d]".encode("EUC-KR")) =~ s   # => nil
Regexp.new("(?u)[\\W]".encode("EUC-KR")) =~ s       # => 0
```

原因は、Onigmoの `\W` の作り方にあります。
Onigmoは、256個のバイトを調べて、単語の文字でないバイトを `\W` に入れます。
EUC-KR、GBK、Big5 の `code_to_mbclen` は、`0xFF` 以下のどの値にも1を返すので、2バイトの文字の先頭バイトも、単語の文字でないバイトとして入ります。
EUC-JP の `code_to_mbclen` は、`0x80` から `0xFF` にエラーを返すので、入りません。
1バイトの文字だけを持つ文字クラスは、2バイトの文字にも先頭バイトで一致します。
そのため、`[\W]` はこれらの文字に一致し、その補集合の `[^\W]` は一致しません。

## Narakuの挙動

`\w` に一致する文字は、`[^\W]` にも一致し、`[\W]` には一致しません ([エンコーディング](../encoding.md#文字クラス)、テストケース `enc_word_complement`)。

## 理由

`\w` と、その補集合の補集合が違う答えを返すのは、誰も望まない挙動です。
単語の文字かどうかの答えは、書き方によらず1つであるべきです。
