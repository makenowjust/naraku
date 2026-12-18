---
translation: ../../../en/spec/onigmo_bugs/absence_range_contains_x.md
translation_sha256: bd0021da203b464afc7ca7335782fb6c2438175dbec96eb28fcc6b0f78041615
---
# 非包含演算子が、`X` のマッチを含む範囲を読む

## 現在のOnigmo/Rubyの挙動

`(?~X)` が、`X` のマッチを含む範囲を読むことがあります。
結果は `X` の選択肢の順や、量指定子がgreedyかreluctantかで変わり、同じ文字列にマッチする `ab|a` と `a|ab` でも、読む範囲が違います。

```ruby
/\A(?~ab|a)/.match("ab")[0]    # => "a" (/\A(?~a|ab)/ では "")
/\A(?~a+)/.match("aab")[0]     # => "a" (/\A(?~a+?)/ では "")
/(?~ab|a)/.match("xab")[0]     # => "xa"
/(?~abc|ab)/.match("abc")[0]   # => "ab"
/(?~.*)/.match("abcdef")[0]    # => "abc"
```

Onigmoの [#150](https://github.com/k-takata/Onigmo/issues/150) で報告されています。

## Narakuの挙動

`(?~X)` は `X` のマッチを含まない範囲だけを読みます ([グループ](../groups.md#非包含演算子)、テストケース `absence_any_reading`、`absence_empty`)。
`X` の読み方はどれでもよく、選択肢の順や、量指定子がgreedyかreluctantかによりません。
`\A(?~ab|a)` と `\A(?~a|ab)` は、どちらも `"ab"` の先頭の空の範囲を読みます。

## 理由

非包含演算子は `X` のマッチを含まない範囲を読む構文です。
読んだ範囲が `X` のマッチを含むのはバグです。

調べた4,608個の正規表現のうち、非包含演算子を使うのは2個で、どちらも `X` が文字の並び (`-->`) なので、結果は変わりません。
