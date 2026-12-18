---
translation: ../../../en/spec/onigmo_quirks/quantified_assertion.md
translation_sha256: ec669be23deb96ce05c87eeb0ff5efa3422773ccb35210ff39a17562e080354a
---
# アンカーと先読み・後読みを繰り返せる

## 現在のOnigmo/Rubyの挙動

アンカー (`^`、`$`、`\A`、`\b` など) と先読み・後読みに量指定子を付けられます。
警告も出ません。

```ruby
/^*/ =~ "a"      # => 0
/\b+/ =~ "a"     # => 0
/(?=a)*/ =~ "a"  # => 0
```

## Narakuの挙動

Onigmoと同じく、アンカーと先読み・後読みに量指定子を付けられます ([繰り返し](../quantifiers.md#アサーションの繰り返し)、テストケース `quant_assertion`)。
繰り返しの意味はほかのアトムと同じく空のループの規則で決まります。

`(*strict_assertion_quantifiers)` のもとでは、アンカーと先読み・後読みに付けた量指定子は、非キャプチャのグループで包んだものも含めて、エラー `QUANTIFIED_ASSERTION` です ([繰り返し](../quantifiers.md#繰り返せないもの)、テストケース `quant_assertion_strict`)。

## 理由

文字を読まないものを繰り返しても、ほとんど意味がありません。
`^*` は常に空の文字列にマッチし、`\b+` は `\b` と同じです。
本家のOnigurumaはエラーにします。

ただし、いまのRubyはこれを通し、Rubyのテスト (ruby/spec) もこれが通ることを確かめています。
そのため、デフォルトでは通し、エラーにするかをスイッチで選べるようにします。
