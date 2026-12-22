---
translation: ../../../en/spec/onigmo_bugs/literal_line_continuation_in_escapes.md
translation_sha256: 39aabaecd20f06b77fff226af9b680e65f678e80b806e1ff6106d0e451350141
---
# 正規表現リテラルでは、エスケープの途中の行の継続が取り除かれない

## 現在のOnigmo/Rubyの挙動

Rubyの正規表現リテラルは、パターンから行の継続 (`\` と改行) を取り除きます。
ただし、`\C-` と `\c` のすぐあとの行の継続は取り除かれません。
`\` と改行は改行の文字のエスケープと読まれ、その制御文字 (0x0A) になります。
parse.yは、`\u{...}` の中の行の継続も取り除かずにOnigmoに渡し、Onigmoがエラーにします。
Prismは、`\u{...}` の中の行の継続を取り除きます。

```ruby
/\C-\
a/ =~ "\na"                    # => 0 (0x0Aとa)
/\c\
a/ =~ "\x01"                   # => nil
/\u{30\
42}/ =~ "あ"                   # => SyntaxError (parse.y、invalid Unicode list)、0 (Prism)
Regexp.new("\\C-\\\na")        # => RegexpError (unexpected escape sequence)
```

これはOnigmoではなく、Rubyのパーサの挙動です。
`Regexp.new` に渡したパターンでは、どこの行の継続も取り除かれません ([`escapes_differ_by_path`](./escapes_differ_by_path.md))。

## Narakuの挙動

行の継続は、エスケープの途中も含めて、パターンのどこにあっても取り除かれます ([文字](../characters.md#行の継続)、テストケース `esc_line_continuation_in_escapes`)。
`\C-` と行の継続と `a` は、`\C-a` (0x01) です。

## 理由

行の継続は、パターンを複数の行に分けて書くためのもので、パターンの意味を変えません。
エスケープの途中でだけ行の継続が文字になるのは、誰も望まないバグです。
`\u{...}` の中の行の継続は、parse.yとPrismで結果が違います。
