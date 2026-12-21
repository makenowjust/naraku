---
translation: ../../../en/spec/onigmo_bugs/escapes_differ_by_path.md
translation_sha256: b427756a2751662f49b0644ad884025b985bd81a6b96773a0e3cb70cd1593f48
---
# エスケープの意味が、正規表現リテラルと `Regexp.new` で違う

## 現在のOnigmo/Rubyの挙動

Rubyの正規表現リテラルは、Rubyのパーサがエスケープの一部を前処理してからOnigmoに渡します。
`Regexp.new` に渡した文字列は、Rubyの `re.c` が前処理し、残りをOnigmoが読みます。
同じエスケープを2つの経路が別々に解釈するので、結果が違うことがあります。

```ruby
/\c?/ =~ "\x7F"                          # => 0 (0x7F)
Regexp.new('\c?') =~ "\x7F"              # => nil (0x1F)
/\xE3\C-\x81\M-\C-B/ =~ "あ"              # => 0
Regexp.new('\xE3\C-\x81\M-\C-B')         # => RegexpError (invalid multibyte escape)
/a\
b/ =~ "ab"                               # => 0 (行の継続を取り除く)
Regexp.new("a\\\nb") =~ "ab"             # => nil (改行の文字と読む)
```

## Narakuの挙動

エスケープは、Narakuのパーサだけが1か所で解釈します。
結果はどちらの経路でも同じで、上の例ではRubyの正規表現リテラルと同じです ([文字](../characters.md#バイトのエスケープ)、テストケース `esc_bytes`、`esc_byte_sequences`)。
行の継続 (`\` と改行) も、どちらの経路でも取り除きます ([文字](../characters.md#行の継続)、テストケース `esc_line_continuation`)。
正規表現リテラルだけのバグは、[`literal_escapes_in_comments`](./literal_escapes_in_comments.md) と [`literal_line_continuation_in_escapes`](./literal_line_continuation_in_escapes.md) で説明します。

## 理由

同じパターンの意味が書き方の経路で変わるのは、誰も望まないバグです。
文字列リテラルと揃えるため、リテラルの解釈に合わせます。

TruffleRuby 40.1.0では、`Regexp.new('\c?')` も、Narakuと同じく0x7Fにマッチします。
`\C-` と `\M-` の例は、いまのRubyと同じ結果です。
