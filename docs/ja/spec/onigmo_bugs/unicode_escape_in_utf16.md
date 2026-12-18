---
translation: ../../../en/spec/onigmo_bugs/unicode_escape_in_utf16.md
translation_sha256: 2414325aa97d8fbc956a5567858313fa7f78f91113a390d229e1907cf9595e3f
---
# UTF-16LEのパターンの `\uHHHH` が、その文字にマッチしない

## 現在のOnigmo/Rubyの挙動

UTF-16LEのパターンに書いた `\u3042` はUTF-16LEの文字列の `あ` にマッチしません。
原因は確かめていません。

```ruby
Regexp.new('\u3042'.encode("UTF-16LE")) =~ "あ".encode("UTF-16LE")   # => nil
Regexp.new('\x42\x30'.encode("UTF-16LE")) =~ "あ".encode("UTF-16LE") # => 0
```

## Narakuの挙動

`\uHHHH` は、Unicodeのエンコーディングならどのエンコーディングでも、その符号位置の文字を表します ([エンコーディング](../encoding.md#unicodeのエスケープ)、テストケース `enc_unicode_escapes`)。

## 理由

`\uHHHH` は符号位置で文字を書く構文なので、パターンのエンコーディングによらず同じ文字を表すべきです。
