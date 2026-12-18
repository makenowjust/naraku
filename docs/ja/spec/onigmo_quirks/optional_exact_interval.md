---
translation: ../../../en/spec/onigmo_quirks/optional_exact_interval.md
translation_sha256: a6bb351e4df6c8e9300b8872749976fccb7e3240848c7e81ec470e462bc1f8fe
---
# `{n}?` がreluctantでなく、省略できることを表す

## 現在のOnigmo/Rubyの挙動

`{n,m}?` と `{n,}?` はreluctantですが、`{n}?` は `(?:a{n})?` と同じで、`n` 回の繰り返し全体を省略できます。

```ruby
"aaa"[/a{2}?/]   # => "aa"
"b" =~ /a{2}?/   # => 0 (空の文字列にマッチ)
```

## Narakuの挙動

Onigmoと同じです ([繰り返し](../quantifiers.md#量指定子)、テストケース `quant_kinds`)。

## 理由

回数が決まっている繰り返しにはreluctantの意味がないので、ほかの量指定子と違う意味を与えています。
この意味で書かれたパターン (ActiveSupportの `[-+]\d{2}?` など) があるので、互換のために保ちます。
