---
translation: ../../../en/spec/onigmo_bugs/single_char_class_becomes_string.md
translation_sha256: d66297e79cc185f15e4ed1d0f4b52ce5916d6a2e0f2256ce3983ca99d436899d
---
# `i` のもとで、1文字だけのクラスが、文字の並びになる

## 現在のOnigmo/Rubyの挙動

`i` のもとで、1文字だけの文字クラスが文字そのものに置き換えられ、隣の文字と並びになって、case foldingで別の文字を読みます。
集合演算の結果が1文字になったクラスも置き換えられるので、ASCIIとして定義されたitemの制限 (ASCIIの文字とASCIIの外の文字の間では広げない) がなくなります。

```ruby
/[s]s/i =~ "ß"               # => 0
/[k&&\w]/i =~ "\u{212A}"     # => 0
/[kl&&\w]/i =~ "\u{212A}"    # => nil (2文字のクラスはクラスのまま)
```

## Narakuの挙動

1文字だけのクラスもクラスのままで、1文字を読みます ([大文字・小文字を区別しないマッチ](../case-folding.md#デフォルト)、テストケース `fold_class_default`)。
`[s]s` は `ß` を読まず、`[k&&\w]` はU+212Aを読みません。

## 理由

文字クラスは文字列の1文字 (`i` のもとでは、集合の文字のcase foldingが複数の文字のとき、その文字列) を読む構文です。
最適化で文字に置き換えた結果、意味が変わるのはバグです。

TruffleRuby 40.1.0は、Narakuと同じく、`[s]s` が `ß` を読みません。
