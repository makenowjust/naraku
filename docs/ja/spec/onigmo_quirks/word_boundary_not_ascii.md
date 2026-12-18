---
translation: ../../../en/spec/onigmo_quirks/word_boundary_not_ascii.md
translation_sha256: 45b2d7445911d64960094e58a936e932083ac93316418884f5a78c18c007c448
---
# デフォルトの `\b` が、ASCIIの外の文字を単語の文字とみなす

## 現在のOnigmo/Rubyの挙動

デフォルトでは、文字タイプ `\w` はASCIIの文字だけですが、`\b` と `\B` はASCIIの外の文字も単語の文字とみなします。
そのため、`\w` で書いた境界と `\b` が一致しません。

```ruby
/\w/ =~ "あ"     # => nil
"あ" =~ /\b/     # => 0
/\bあ/ =~ "xあ"  # => nil (x と あ は、どちらも単語の文字)
```

## Narakuの挙動

Onigmoと同じです ([アサーション](../assertions.md#単語の境界)、テストケース `word_boundary`)。
フラグ `a` のもとでは、`\b` もASCIIの文字だけを単語の文字とみなします。

## 理由

Rubyとの互換のため、いまの挙動を保ちます。
