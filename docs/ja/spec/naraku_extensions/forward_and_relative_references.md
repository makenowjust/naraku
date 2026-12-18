---
translation: ../../../en/spec/naraku_extensions/forward_and_relative_references.md
translation_sha256: dbec05c22dfa5e1b51646b559cc3a77b96cd90c54cec7fc9bf5f3946dd0abe62
---
# 右のグループを名前と相対の番号で指す後方参照と、相対の番号の条件分岐

## 現在のOnigmo/Rubyの挙動

後方参照は番号でなら参照より右のグループを指せますが、名前ではエラーです。
相対の番号では、`\k<-1>`、`\g<-1>`、`\g<+1>` は書けますが、`\k<+1>` と、条件分岐の `(?(-1)...)`、`(?(+1)...)` はエラーです。

```ruby
/(?:\1b|(a))+/ =~ "aab"              # => 0
Regexp.new('(?:\k<n>b|(?<n>a))+')    # => RegexpError (undefined name <n> reference)
Regexp.new('(?:\k<+1>b|(a))+')       # => RegexpError (undefined name <+1> reference)
Regexp.new('(a)(?(-1)b|c)')          # => RegexpError (invalid conditional pattern)
```

## Narakuの挙動

後方参照は、番号、相対の番号、名前のどれでも参照より右のグループを指せます。
`\k`、`\g`、条件分岐のどれでも `-n` と `+n` の相対の番号を書けます ([参照](../references.md#グループの指し方)、テストケース `back_ref_forward`、`conditional_relative`)。

## 理由

いまエラーになる書き方なので、いま動いているパターンは変わりません。
番号、相対の番号、名前で、指せるグループと書ける場面が揃います。
