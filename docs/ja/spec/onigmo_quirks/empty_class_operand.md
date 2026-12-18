---
translation: ../../../en/spec/onigmo_quirks/empty_class_operand.md
translation_sha256: c6f81c03fde5016fe1d6cf2c5aaade5dd9ed7022fa8cc1e4fa9ff96bf61204df
---
# 文字クラスの `&&` の空の側

## 現在のOnigmo/Rubyの挙動

文字クラスの `&&` の片側が空 (`[a&&]`、`[&&a]`、`[a&&&&b]`) のとき、その側は空の集合として読まれます。
そのため `[a&&]` は何にもマッチせず、`[^a&&]` はどの文字にもマッチします。

```ruby
/[a&&]/ =~ "a"    # => nil
/[&&a]/ =~ "a"    # => nil
/[^a&&]/ =~ "a"   # => 0
```

## Narakuの挙動

空の側はエラー `EMPTY_CHAR_CLASS_OPERAND` です ([文字クラス](../classes.md#文字クラス)、テストケース `class_nested_and_intersection`)。

## 理由

何にもマッチしない文字クラスを `&&` の空の側で書く意図は考えにくく、書き誤りとみるほうが自然です。
使われている例も見つかっていません。
