---
translation: ../../../en/spec/onigmo_quirks/group_names_like_numbers.md
translation_sha256: e80d78196b947c2bd5f4eb885651e0b6249582140082d51046b0a9c18a8ebbf9
---
# `+` と数字で始まるグループ名を書ける

## 現在のOnigmo/Rubyの挙動

数字か `-` で始まるグループ名はエラーですが、`+` と数字で始まる名前 (`+1` など) は書けます。
そのグループは名前で呼び出せません。
`\g<+1>` は相対の番号による呼び出しとして読まれるためです。

```ruby
Regexp.new('(?<-1>x)')         # => RegexpError (invalid group name <-1>)
/(?<+1>x)/.names               # => ["+1"]
/(?<+1>x)\k<+1>/ =~ "xx"       # => 0
Regexp.new('(?<+1>x)\g<+1>')   # => RegexpError (numbered backref/call is not allowed. (use name))
```

## Narakuの挙動

`+` と数字で始まる名前も、数字か `-` で始まる名前と同じくエラー `INVALID_GROUP_NAME` です ([選択とグループ](../groups.md#キャプチャ)、テストケース `capture_named`)。

## 理由

`+1` は `-1` と同じく相対の番号の形です。
`\k<+1>` と `\g<+1>` が名前の参照か相対の番号かで紛れます。
`-` で始まる名前と扱いを揃えます。
