---
translation: ../../../en/spec/onigmo_bugs/vertical_tab_in_extended_mode.md
translation_sha256: cee181b7029ae2c882649662d4b6f7c5584d0c9a8f7a3dbc5a3361dc3598cdca
---
# `x` フラグのもとで、垂直タブを無視しない

## 現在のOnigmo/Rubyの挙動

`x` フラグのもとで無視する空白は、空白 (0x20)、`\t`、`\n`、`\f`、`\r` です。
垂直タブ (0x0B) は無視せず、文字として読みます。

```ruby
Regexp.new("a\tb", Regexp::EXTENDED).match?("ab")     # => true
Regexp.new("a\vb", Regexp::EXTENDED).match?("ab")     # => false
Regexp.new("a\vb", Regexp::EXTENDED).match?("a\vb")   # => true
```

Rubyのほかの場所では、垂直タブは空白です。
`\s` と `[[:space:]]` は垂直タブに一致し、正規表現の `\u{...}` は垂直タブで区切れます。
`String#split`、`String#strip`、`Integer()`、`%w(...)` と、Rubyのコードの字句解析も、垂直タブを空白として扱います。

原因は、Onigmoの `regparse.c` の `fetch_token` が無視する文字の一覧に、垂直タブがないことです。
Ruby 1.8の `regex.c` の一覧にもありませんでした。

## Narakuの挙動

`x` フラグのもとで、垂直タブもほかの空白と同じく無視します ([フラグとスイッチ](../flags-and-switches.md#空白とコメント)、テストケース `flag_extended`)。

エスケープで書いた `\v` は、`x` フラグのもとでも垂直タブに一致します。
`Regexp.escape` は垂直タブを `\v` にするので、その結果を `x` フラグのパターンに埋め込んでも、垂直タブに一致します。

## 理由

`x` フラグは、パターンの中の空白を無視するフラグです。
`\s` が空白とみなす文字のうち、垂直タブだけを無視しない理由はありません。
Perl、PCRE2、Python、Java、.NETも、同じ機能で垂直タブを無視します。
