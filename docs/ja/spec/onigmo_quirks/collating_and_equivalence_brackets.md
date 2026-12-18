---
translation: ../../../en/spec/onigmo_quirks/collating_and_equivalence_brackets.md
translation_sha256: e49a1d703d3b73aab4584dab2a95bb10763ef6c3c8c6dc40d803dcc018ce17eb
---
# 入れ子の文字クラスとして読まれる `[.a.]` と `[=a=]`

## 現在のOnigmo/Rubyの挙動

Onigmoは、文字クラスの中の `[.a.]` と `[=a=]` (POSIXのcollating elementとequivalence class) をサポートせず、入れ子の文字クラスとして読みます。

```ruby
Regexp.new('[[.a.]]') =~ "a"  # => 0 (警告: character class has duplicated range)
Regexp.new('[[.a.]]') =~ "."  # => 0
Regexp.new('[[=a=]]') =~ "="  # => 0 (警告: character class has duplicated range)
```

`[[.a.]]` は、`.` と `a` の文字クラスです。

## Narakuの挙動

`[.文字.]` と `[=文字=]` は、エラー `UNSUPPORTED_POSIX_BRACKET` です ([文字クラス](../classes.md#posixブラケット)、テストケース `posix_bracket_unsupported`)。

## 理由

POSIXの正規表現では、`[.a.]` と `[=a=]` は入れ子の文字クラスと別の意味を持つ構文です。
POSIXの意味で書いたパターンが、別の集合として黙って通るより、エラーで知らせるほうが安全です。
入れ子の文字クラスにしたいときは、`[.a]` のように書けます。
