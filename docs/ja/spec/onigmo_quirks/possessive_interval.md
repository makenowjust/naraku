---
translation: ../../../en/spec/onigmo_quirks/possessive_interval.md
translation_sha256: 9d6585ff1840c9bd97fa5c994b56c669db74373f6a002b5bc2d3199d6e1cf6f8
---
# 区間のあとの `+` がpossessiveでなく繰り返しの繰り返しになる

## 現在のOnigmo/Rubyの挙動

`*+`、`++`、`?+` はpossessiveですが、区間 (`{n,m}`、`{n,}`、`{n}`) のあとの `+` は、区間の繰り返しをさらに1回以上繰り返します。

```ruby
"aaaa"[/a{1,2}+/]       # => "aaaa" (a+ と同じ)
"aa" =~ /a{1,2}+a/      # => 0
"abcd" =~ /\A\h{2}+\z/  # => 0 (偶数桁の16進数)
```

`a{3,4}+` は「3回、4回、6回以上」(5回だけ除く) になります。

## Narakuの挙動

Onigmoと同じく、区間のあとの `+` は区間の繰り返しをさらに1回以上繰り返します ([繰り返し](../quantifiers.md#量指定子)、テストケース `quant_interval_plus`)。
`a{1,2}+` は `(?:a{1,2})+` と同じです。

`(*possessive_intervals)` のもとでは、区間のあとの `+` もほかの量指定子のあとと同じくpossessiveです (テストケース `quant_interval_possessive`)。
`a{1,2}+` は `(?>a{1,2})`、`a{2}+` は `(?>a{2})` と同じです。

## 理由

いまの読み方で意味のある形はほとんどありません。
書き手はPerl、PCRE2、Javaと同じpossessiveな意味のつもりで書くと考えられます。
回数が決まっている `{n}+` も、繰り返す本体に分岐があればpossessiveの意味があります。
調べたコーパス (標準ライブラリとgem 206個の正規表現リテラル) に、区間の直後の `+` はありませんでした。

ただし、いまのRubyはこれを繰り返しの繰り返しとして読み、Rubyのテスト (ruby/specと本体のテスト) もそれを確かめています。
そのため、デフォルトではOnigmoと同じに読み、possessiveにするかをスイッチで選べるようにします。
