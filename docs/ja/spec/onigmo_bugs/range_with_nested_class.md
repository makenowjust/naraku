---
translation: ../../../en/spec/onigmo_bugs/range_with_nested_class.md
translation_sha256: 4e9e5b3167ce5b5a52fe0557512c03b32038201e768d0fac8f03b94f38e171e1
---
# 範囲の端に入れ子のクラスを書くと、黙って別の集合になる

## 現在のOnigmo/Rubyの挙動

文字クラスの範囲の端に入れ子のクラスを書くと、エラーにならず、範囲として読まれない別の集合になります。

```ruby
/[a-[b]]/ =~ "a"     # => nil (aにマッチしない)
/[a[xyz]-c]/ =~ "b"  # => 0 (a-cの範囲とxyz)
/[[ab]-c]/ =~ "-"    # => 0 (a、b、-、c)
/[x-y[ab]-c]/ =~ "-" # => 0 (x-y、a、b、-、c。警告: character class has '-' without escape)
```

入れ子のクラスのすぐあとの `-` は、入れ子のクラスの前の状態で読まれます。
前が1文字なら、入れ子のクラスを飛ばして、その文字と `-` の右の文字の範囲になります (`[a[xyz]-c]`)。
前に1文字がなければ (文字クラスの先頭、前が範囲)、文字の `-` になります (`[[ab]-c]`)。

## Narakuの挙動

入れ子のクラスのすぐあとの `-` は、その入れ子のクラスの前に1文字がなければ、Onigmoと同じく文字の `-` です ([範囲と入れ子のクラス](../classes.md#範囲と入れ子のクラス)、テストケース `class_range_after_nested_class`)。
`(*strict_class_ranges)` のもとでは、これもエラー `INVALID_CHAR_CLASS_RANGE` です。

入れ子のクラスの前に1文字があるとき (`[a[xyz]-c]`) と、入れ子のクラスが `-` の右にあるとき (`[a-[b]]`) は、どちらでもエラー `INVALID_CHAR_CLASS_RANGE` です ([文字クラス](../classes.md#文字クラス)、テストケース `class_range_errors`、`class_range_after_nested_class_errors`)。

## 理由

`[a-[b]]` と `[a[xyz]-c]` のいまの意味が、意図されたものとは考えられません。
調べたコーパス (標準ライブラリとgem 206個の正規表現リテラル) に、使用はありませんでした。

前に1文字がないときの `-` は、文字の `-` と解釈でき、kramdown 2.6.1 が `[[[:alnum:]]-_.]` (英数字と `-`、`_`、`.`) の形で使っていました。
Onigmoのバグでも、解釈できる形で動いているものは、デフォルトでは受け入れます。
エラーにしたい場合のために、`(*strict_class_ranges)` を用意します。
