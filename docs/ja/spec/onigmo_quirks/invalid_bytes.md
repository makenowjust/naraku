---
translation: ../../../en/spec/onigmo_quirks/invalid_bytes.md
translation_sha256: 46524a00207474579292245f4b5d5d5db37b2e0665b24189b85ff47589edaee0
---
# 正しくないバイト列の文字列とパターン

## 現在のOnigmo/Rubyの挙動

Rubyはマッチングの前に文字列の全体を確かめ、そのエンコーディングで正しくないバイト列があれば `ArgumentError` にします。
マッチングが読まない部分にあっても、エラーです。
`String#scan`、`String#gsub`、`StringScanner` も同じです。

パターンに正しくないバイト列があれば、`RegexpError` です。

```ruby
/a/ =~ "a\xFF"          # => ArgumentError (invalid byte sequence in UTF-8)
"a\xFFa".scan(/a/)      # => ArgumentError (invalid byte sequence in UTF-8)
Regexp.new("a\xE3")     # => RegexpError (invalid multibyte character)
```

## Narakuの挙動

正しくないバイト列の文字列でのマッチングの結果と、正しくないバイト列のパターンの結果は、未定義です ([マッチングの規則](../matching.md#文字と位置)、[文字](../characters.md#文字リテラル))。
参考実装は、マッチングが文字列の正しくないバイト列を読んだところでエラー `INVALID_BYTE_SEQUENCE` にします。
マッチングが読まない部分にあれば、エラーにしません。
参考実装は、パターンの正しくないバイト列を、どこにあってもパースでエラー `INVALID_BYTE_SEQUENCE_IN_PATTERN` にします。

## 理由

正しくないバイト列は文字の並びになっていないので、文字の上で決めるマッチングの意味を与えられません。
