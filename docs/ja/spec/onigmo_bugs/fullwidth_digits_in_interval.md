---
translation: ../../../en/spec/onigmo_bugs/fullwidth_digits_in_interval.md
translation_sha256: 097d7830bf735cb5491daf5ee8f8ed22044b01ccf452901fcedd7d05f7ee6393
---
# 区間の全角の数字が別の数として読まれる

## 現在のOnigmo/Rubyの挙動

区間の数字にASCIIの外の数字 (全角の `１` など) を書くと、区間として読まれます。
数の値はその文字のコードから `0` (0x30) のコードを引いたものです。

```ruby
Regexp.new("a{１}") =~ "a{１}"           # => nil
Regexp.new("a{１}").match("a" * 70000)[0].size  # => 65249 (U+FF11 - U+0030)
```

## Narakuの挙動

区間の数字はASCIIの数字だけです。
`a{１}` は区間の形にならないので、文字の並びです ([繰り返し](../quantifiers.md#区間の書き方)、テストケース `quant_interval_syntax`)。

## 理由

全角の `１` を65249と読むのは、誰も望まない挙動です。

TruffleRuby 40.1.0は、Narakuと同じく、`a{１}` を文字の並びとして読みます。
