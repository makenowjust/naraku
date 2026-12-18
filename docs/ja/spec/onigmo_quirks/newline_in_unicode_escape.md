---
translation: ../../../en/spec/onigmo_quirks/newline_in_unicode_escape.md
translation_sha256: 61033acd0536fa80da9a8af9f5d1462ce20a5ca8cc077fe75087d264a0f0be97
---
# `\u{...}` の区切りに改行を使える

## 現在のOnigmo/Rubyの挙動

正規表現の `\u{...}` では符号位置の区切りに改行 (`\n`) を使えます。
Rubyの文字列リテラルの `\u{...}` では、改行は区切りに使えず、エラーです。

```ruby
Regexp.new("\\u{3042\n3044}") =~ "あい"   # => 0
"\u{3042
3044}"                                   # => SyntaxError
```

## Narakuの挙動

区切りに使えるのは、空白 (0x20)、`\t`、`\v`、`\f`、`\r` で、改行はエラー `INVALID_CODE_ESCAPE` です ([文字](../characters.md#unicodeのエスケープ)、テストケース `esc_unicode`)。

## 理由

Rubyの文字列リテラルの `\u{...}` と揃えるためです。
