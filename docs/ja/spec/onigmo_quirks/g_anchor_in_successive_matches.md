---
translation: ../../../en/spec/onigmo_quirks/g_anchor_in_successive_matches.md
translation_sha256: 26356b457ff0e6d423b6c2b5e2666bfff9f13f3f585ab084fdd8e5afd401e6e7
---
# 連続するマッチで、`\G` が各回の検索の開始位置にマッチする

## 現在のOnigmo/Rubyの挙動

Onigmoの `\G` は検索の開始位置にマッチします。
`String#gsub` や `String#scan` は、範囲が空のマッチのあと、1文字進めた位置を次の検索の開始位置として渡すので、`\G` は前のマッチの終わりでなくその位置にマッチします。

```ruby
"ab".gsub(/\G/, "-")   # => "-a-b-"
```

## Narakuの挙動

連続するマッチでは、`\G` は前のマッチの終わりにマッチします ([マッチングの規則](../matching.md#連続するマッチ)、テストケース `matches_g_anchor`)。
`/\G/` は位置0の空のマッチのあと、マッチしなくなります。

## 理由

`\G` は前のマッチに続くマッチだけを取り出すための構文です。
1文字進めた位置にマッチすると、前のマッチに続かないマッチを取り出します。
Perlの `\G` も前のマッチの終わり (`pos`) にマッチします。
