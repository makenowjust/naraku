---
translation: ../../../en/spec/naraku_extensions/code_escapes.md
translation_sha256: beae944c9f3cdfddddf437a4e2d17eae80adce84e25388150e1ca6b29dd98755
---
# エンコーディングでの文字のコードで文字を書く `\x{H...}`

## 現在のOnigmo/Rubyの挙動

ASCII互換のエンコーディングのパターンでは、`\x{...}` はエラーです。
Onigmoは `\x{...}` を読めますが、その前に `re.c` の前処理がエラーにします。
ASCII互換でないエンコーディング (UTF-16など) のパターンでは、前処理がないのでOnigmoが読みます。

一方で、Rubyの `inspect` は正規表現と文字列の中の表示できない文字をこの形で出します。
出した形はパースできません。

```ruby
Regexp.new('\x{41}')                                       # => RegexpError (invalid hex escape)
Regexp.new("\\x{3042}".encode("UTF-16LE")) =~ "あ".encode("UTF-16LE")  # => 0
Regexp.new("\x93\xA1".force_encoding("Windows-31J"))       # => /\x{93A1}/
Regexp.new('\x{93A1}'.encode("Windows-31J"))               # => RegexpError (invalid hex escape)
```

## Narakuの挙動

`\x{H...}` はどのエンコーディングでも、パターンのエンコーディングでの文字のコードで文字を表します ([文字](../characters.md#文字のコード)、テストケース `esc_code`、`enc_code_escapes`)。

- Unicodeのエンコーディングでは符号位置、Shift_JISやEUC-JPではその文字のバイト列を1つの数として読んだ値、ASCII-8BITではバイトの値です。
- `\u{...}` と同じく、空白で区切って複数の文字を書けます。
- 文字クラスの範囲の端にも書けます。

## 理由

Unicodeでないエンコーディングの文字を、バイトのエスケープを並べずに1つの値で書けます。
`inspect` の出す形がそのままパースできるようになります。
ASCII互換のエンコーディングでは `\x{...}` はいまエラーになる書き方なので、いま動いているパターンは変わりません。
