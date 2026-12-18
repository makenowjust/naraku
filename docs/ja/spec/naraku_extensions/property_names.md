---
translation: ../../../en/spec/naraku_extensions/property_names.md
translation_sha256: 300543f7f6dfcb33ce045da67c0562c98462e8692cc700cecff13406316ce743
---
# プロパティの名前に、どのプロパティでも `名前=値` の形と、空白 (0x20) 以外の空白を書ける

## 現在のOnigmo/Rubyの挙動

`\p{...}` の `名前=値` の形は `Age=`、`Grapheme_Cluster_Break=`、`InCB=` の3つだけで書けます。
`Grapheme_Cluster_Break=` と `InCB=` は、`\X` の実装が内部で名前を引くためのもので、外から見えているだけです。
一般カテゴリ (`gc=`)、スクリプト (`sc=`)、スクリプト拡張 (`scx=`) などはこの形で書けません。
略した名前 (`GCB=Extend`) も書けません。

名前の中の空白は、空白 (0x20) だけを無視し、タブなどはエラーです。

```ruby
Regexp.new('\p{Age=6.0}')                     # 通る
Regexp.new('\p{Grapheme_Cluster_Break=Extend}') # 通る
Regexp.new('\p{GCB=Extend}')                  # => RegexpError (invalid character property name {GCB=Extend})
Regexp.new('\p{Script=Hiragana}')             # => RegexpError (invalid character property name {Script=Hiragana})
Regexp.new('\p{gc=Lu}')                       # => RegexpError
Regexp.new("\\p{L\tu}")                       # => RegexpError (invalid character property name {L\tu})
```

## Narakuの挙動

`名前=値` の形を `Script`、`Script_Extensions`、`General_Category`、`Block` などのプロパティで、略した名前も含めて書けます。
名前を比べるときに無視する空白は[UAX #44](https://www.unicode.org/reports/tr44/) のUAX44-LM3と同じです ([文字クラス](../classes.md#プロパティ)、テストケース `prop_simple`)。

## 理由

どちらもいまエラーになる書き方なので、いま動いているパターンは変わりません。
`名前=値` の形は[UTS #18](https://www.unicode.org/reports/tr18/) が求める書き方です。
Perl、PCRE2、JavaScript、Java、Rust などが対応していて、JavaScriptではこの形しか書けないので、ほかの言語から持ってきたパターンがそのまま動きます。
スクリプトの名前と一般カテゴリの名前のように、別のプロパティの値の名前がぶつかるときにも区別できます。
