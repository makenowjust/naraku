---
translation: ../../../en/spec/onigmo_quirks/escaped_backslash_as_byte.md
translation_sha256: 3c4d6420a36843508a88057b28c1ae4255e46286f8dd5db20d9511d8c7207e4a
---
# バイトのエスケープの連なりの中の `\\` がバイトになる

## 現在のOnigmo/Rubyの挙動

Rubyはバイトのエスケープの連なりの途中にある `\\` を、バイト0x5Cとして読みます。
制御文字のエスケープ (`\n` など) は連なりに入らず、エラーになります。

```ruby
sjis = Encoding::Windows_31J
Regexp.new('\x95\\\\'.encode(sjis)) =~ "表".encode(sjis)   # => 0 (0x95 0x5C)
Regexp.new('\x95\n'.encode(sjis))                          # => RegexpError (invalid multibyte escape)
```

## Narakuの挙動

バイトのエスケープは `\x`、8進数、`\c`、`\C-`、`\M-` だけです。
`\\` は文字 `\` を表すので、バイトのエスケープの連なりは `\\` で終わります。
そのため `\x95\\` はエラー `INCOMPLETE_ESCAPED_BYTE_SEQUENCE` です ([文字](../characters.md#バイトのエスケープ)、テストケース `esc_byte_sequences`)。
2バイト目の0x5Cは `\x95\x5C` のように書きます。

## 理由

バイトのエスケープを決まった形だけにすると、規則が単純になるためです。
`\\` をバイトとしても読むと、UTF-16のようなASCII互換でないエンコーディングの `\\` を文字として読む規則と分ける必要があります。
