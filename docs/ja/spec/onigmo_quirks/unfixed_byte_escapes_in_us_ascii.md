---
translation: ../../../en/spec/onigmo_quirks/unfixed_byte_escapes_in_us_ascii.md
translation_sha256: 0c2fbc571e5759e2d948d841096f0e508c4ca3c675a43d064fc297c23db9d200
---
# US-ASCIIのパターンのASCIIの外のバイトのエスケープが、経路によってエンコーディングを固定しない

## 現在のOnigmo/Rubyの挙動

US-ASCIIのソースの正規表現リテラル `/\x80/` は、ASCII-8BITに固定されます。
一方、US-ASCIIの文字列を `Regexp.new` に渡すと、`\x80` のような0x80以上のバイトのエスケープがあっても、パターンはUS-ASCIIのままで、エンコーディングは固定されません。
バイトのエスケープは、マッチングする文字列のエンコーディングのバイトとして読まれます。

```ruby
r = Regexp.new('\xE3\x81\x82'.force_encoding('US-ASCII'))
r.encoding          # => US-ASCII
r.fixed_encoding?   # => false
r =~ "あ"           # => 0 (UTF-8の文字列のあ)
```

リテラルでも、式展開の文字列で入ったバイトのエスケープは、正規表現の書き方とRubyのパーサ (Prismとparse.y) で結果が違います。

```ruby
# -*- encoding: US-ASCII -*-
/a#{%q"\x80"}/.encoding   # => ASCII-8BIT
/#{%q"\x80"}/.encoding    # => US-ASCII
/#{%q"\x80"}a/.encoding   # => US-ASCII (Prism)、ASCII-8BIT (parse.y)
```

`re.c` は、US-ASCIIのパターンのバイトのエスケープを確かめるだけで、エンコーディングを固定しません。
US-ASCIIのソースのリテラルが固定されるのは、パーサが正規表現の文字列の部分をASCII-8BITに付け替えるためです。
式展開の文字列は付け替えないことがあり、付け替える範囲もparse.yとPrismで違います。

## Narakuの挙動

US-ASCIIのパターンが0x80以上のバイトをバイトのエスケープで書くと、パターンはASCII-8BITのパターンに昇格し、エンコーディングはASCII-8BITに固定されます ([エンコーディング](../encoding.md#ascii-8bitへの昇格)、テストケース `byte_escape_promotes_to_ascii_8bit`)。
リテラルでも、式展開で入ったものでも、`Regexp.new` に渡したUS-ASCIIの文字列でも同じです。

## 理由

同じパターンが、パターンを作る経路でほかのエンコーディングになるのを避けるためです。
US-ASCIIは0x80以上のバイトを持たないので、それを書いたパターンは、バイトをそのまま読むASCII-8BITのパターンと見て、リテラル `/\x80/` に合わせます。
いまのRubyで `Regexp.new` のパターンが文字列のエンコーディングの文字にマッチしていたもの (UTF-8の文字列の `あ` にマッチする `\xE3\x81\x82` など) は、エラー `INCOMPATIBLE_ENCODING` になります。
