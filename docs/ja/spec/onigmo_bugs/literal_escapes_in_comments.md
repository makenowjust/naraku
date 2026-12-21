---
translation: ../../../en/spec/onigmo_bugs/literal_escapes_in_comments.md
translation_sha256: 9c0df54f0b25b56bcb0047aa0902171c9208b29c7848c6ed9578b83713333c3a
---
# 正規表現リテラルでは、コメントの中のエスケープも解釈される

## 現在のOnigmo/Rubyの挙動

Rubyの正規表現リテラルは、Rubyのパーサがエスケープを前処理してからOnigmoに渡します。
パーサはパターンのコメント (`(?#...)` と、`x` フラグのもとの `#` から行の終わりまで) を区別しないので、コメントの中のエスケープも解釈します。
そのため、コメントの中の正しくないエスケープは `SyntaxError` になり、エスケープを置き換えた結果でコメントの終わりが変わることもあります。

```ruby
/a(?#\x)b/                       # => SyntaxError (parse.y、invalid hex escape)、SyntaxError (Prism、invalid hex escape sequence)
/a(?#\c)b/                       # => SyntaxError (end pattern in group: /a(?#\x09b/)
/a(?#\u{110000})b/ =~ "ab"       # => 0 (parse.y)、SyntaxError (Prism、invalid Unicode escape sequence)
/a # \c
b/x.match("ab")[0]               # => "a"
Regexp.new('a(?#\x)b') =~ "ab"   # => 0
```

`(?#\c)` の `\c)` は `)` の制御文字 (0x09) と読まれて `\x09` に置き換えられ、コメントを閉じる `)` がなくなります。
`x` フラグのもとのコメントの `\c` と改行は、改行の制御文字 (0x0A) と読まれて `\x0A` に置き換えられ、コメントを終わらせる改行がなくなります。
parse.yは `\u{...}` の中を解釈せずにOnigmoに渡しますが、Prismは解釈し、Unicodeの範囲の外の符号位置をエラーにします。
`Regexp.new` に渡したパターンでは、Onigmoはコメントの中のエスケープを解釈しません。

## Narakuの挙動

コメントの中では、`\` を次の文字と組にして読み飛ばし、エスケープとしては解釈しません ([フラグとスイッチ](../flags-and-switches.md#空白とコメント)、テストケース `flag_comment_escapes`)。
結果は、正規表現リテラルと `Regexp.new` のどちらの経路でも同じです。

## 理由

コメントは、パターンの意味を変えずに説明を書くためのものです。
コメントの中身でパターンがエラーになったり、コメントの終わりが変わったりするのは、誰も望まないバグです。
`Regexp.new` に渡したパターンでは、いまのRubyもコメントの中のエスケープを解釈しません。
