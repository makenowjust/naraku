---
translation: ../../../en/spec/onigmo_quirks/non_ascii_digit_group_names.md
translation_sha256: e050a3cbeb89eb2ec263fd039a8f8ff86f06f03b5b1d3076e515f6425680996f
---
# ASCIIの外の数字で始まるグループ名を書けない

## 現在のOnigmo/Rubyの挙動

数字で始まるグループ名はエラーです。
この数字には、ASCIIの数字だけでなく、全角の数字 (`１`) やアラビア・インド数字 (`٣`) などのASCIIの外の数字も入ります。

```ruby
Regexp.new('(?<１>x)')   # => RegexpError (invalid group name <１>)
Regexp.new('(?<٣>x)')    # => RegexpError (invalid group name <٣>)
```

## Narakuの挙動

名前の先頭で禁じる数字は、ASCIIの数字 (`0`〜`9`) だけです。
ASCIIの外の数字で始まる名前は書けます ([選択とグループ](../groups.md#キャプチャ)、テストケース `capture_named`)。

## 理由

数字で始まる名前を禁じるのは、`\k<1>` や `\g<1>` の番号と紛れるためです。
参照で番号として読むのはASCIIの数字だけなので、ASCIIの外の数字で始まる名前は番号と紛れません。
いまエラーになる書き方なので、いま動いているパターンは変わりません。
