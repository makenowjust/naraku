---
translation: ../../../en/spec/onigmo_bugs/prism_class_starting_with_bracket.md
translation_sha256: 23a7dce5677ec6c67249707e1766cad6c62fb8e6615ecc35888eb44886c836d6
---
# 正規表現リテラルでは、Prismが文字クラスの先頭の `]` をエラーにする

## 現在のOnigmo/Rubyの挙動

Prismは、正規表現リテラルの `[` の直後の `]` を空の文字クラスと読み、`SyntaxError` にします。
入れ子のクラスの `[` の直後も同じです。
parse.yと `Regexp.new` では、Onigmoが `[` の直後の `]` を文字の `]` と読みます。

```ruby
# Prism
/[]a]/                       # => SyntaxError (empty char-class)
/[a[]b]]/                    # => SyntaxError (empty char-class)
/[^]a]/ =~ "]b"              # => 1
# parse.y
/[]a]/ =~ "]"                # => 0
Regexp.new('[]a]') =~ "]"    # => 0
```

これはOnigmoではなく、Prismの正規表現のパーサ (`prism/regexp.c` の `pm_regexp_parse_lbracket`) の挙動です。
`[^` の直後の `]` はエラーにしません。
Rubyのmasterでは、Onigmoと同じ読み方に直されています。

## Narakuの挙動

`[` の直後の `]` (否定なら `[^` の直後) は文字の `]` です ([文字クラス](../classes.md)、テストケース `class_simple`、`class_leading_bracket`)。
入れ子のクラスの `[` の直後も同じです。

## 理由

同じ正規表現リテラルが、Rubyのパーサによってエラーになったりならなかったりするのは、誰も望まないバグです。
Onigmoとparse.yの読み方に合わせます。
