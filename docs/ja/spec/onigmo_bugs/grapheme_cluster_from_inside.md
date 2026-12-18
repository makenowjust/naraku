---
translation: ../../../en/spec/onigmo_bugs/grapheme_cluster_from_inside.md
translation_sha256: 565e07f4c0197da8d9016ffa6ea45eacfb4a33a04e3ab0529306e2c15e44b219
---
# 書記素クラスタの途中から、`\X` が別のクラスタを読む

## 現在のOnigmo/Rubyの挙動

Onigmoの `\X` は、[UAX #29](https://www.unicode.org/reports/tr29/) の拡張書記素クラスタの規則を正規表現に展開したもので、いまの位置をクラスタの始まりとみなして読みます。
そのため、クラスタの途中から始めると、`String#grapheme_clusters` とは違う区切り方をします。

```ruby
flags = "\u{1F1EF}\u{1F1F5}\u{1F1FA}\u{1F1F8}"  # 日本とアメリカの国旗
flags.grapheme_clusters                        # => 2つの国旗
flags.match(/\X/, 1)[0]                        # => 日本の2つ目とアメリカの1つ目の地域指示子
```

## Narakuの挙動

`\X` はいまの位置から、文字列の全体を先頭から区切ったときの次の境界までにマッチします ([文字](../characters.md#書記素クラスタ)、テストケース `gc_from_inside`)。
境界の位置から始める場合 (`scan` などのふつうの使い方) は、結果は変わりません。

## 理由

始める位置によって `String#grapheme_clusters` と違う区切り方をするのは、経路で答えが違うバグです。
境界を文字列の全体から求めれば、前向きと後ろ向き (後読みの中) で同じ定義になり、`\y` とも揃います。
