---
translation: ../../../en/spec/naraku_extensions/character_names.md
translation_sha256: 188bdc9a256c84e9739328203e379aad9394ff330bd9d88af6f38d98ec633534
---
# 文字の名前で文字を書く `\N{名前}`

## 現在のOnigmo/Rubyの挙動

`\N` は未知のエスケープで、`N` にマッチします。
`\N{LATIN SMALL LETTER A}` は `N{LATIN SMALL LETTER A}` という文字の並びにマッチします。

```ruby
Regexp.new('\N{LATIN SMALL LETTER A}') =~ "a"                        # => nil
Regexp.new('\N{LATIN SMALL LETTER A}') =~ "N{LATIN SMALL LETTER A}"  # => 0
```

## Narakuの挙動

`(*character_names)` のもとでは、`\N{名前}` はUnicodeの文字の名前で文字を表します ([文字](../characters.md#文字の名前)、テストケース `esc_char_name`、`enc_char_names`)。

- 名前はUAX #44 のUAX44-LM2の規則で比べます。
- 複数の文字は `\N{...}` を並べて書きます。
- 名前の付いた文字の列は `(*string_escapes)` のもとでだけ使えます ([`string_escapes`](./string_escapes.md))。
- `{` の続かない `\N` はいまと同じく未知のエスケープです。

スイッチのないところでは、`\N` はいまのRubyと同じく未知のエスケープで、`{...}` はそのあとの文字の並びです (テストケース `esc_char_name_without_switch`)。

## 理由

名前を使うと、符号位置より読みやすいパターンを書けます。
`\N{名前}` はPerl、Python、Javaと同じ書き方です。

英数字の未知のエスケープを使うパターンは、調べたコーパス (標準ライブラリとgem 206個の正規表現リテラル) にありませんでした。
それでも、`\N{...}` をデフォルトで文字の名前にすると、いまのRubyで動くパターンの意味が変わります。
そのため、デフォルトではいまのRubyと同じに読み、文字の名前として読むかをスイッチで選べるようにします。

16進数の符号位置は `\N{...}` には書けません。
`BED`、`FF`、`DC1` のように、16進数の数字だけでできた文字の名前があるためです。
符号位置は `\u{...}`、エンコーディングでのコードは `\x{...}` で書きます ([`code_escapes`](./code_escapes.md))。
