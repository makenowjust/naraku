# case foldingの種類と調整を選ぶフラグ `S`、`F`、`A`、`T`、`L`、`D`

## 現在のOnigmo/Rubyの挙動

`i` のもとのcase foldingは完全なもの (`ß` が `ss` に写る) で、種類も調整も選べません。
`(?S)` などはエラーです。

```ruby
Regexp.new('(?iS)ss')   # => RegexpError (undefined group option)
```

## Narakuの挙動

インラインのフラグで、case foldingの種類 (`S` は単純、`F` は完全) と調整 (`A` はASCIIとASCIIの外を互いに写さない、`T` はトルコ語、`L` はリトアニア語、`D` は調整なし) を選べます ([大文字・小文字を区別しないマッチ](../case-folding.md#case-folding)、テストケース `fold_flags`)。
種類と調整はそれぞれ1つを選ぶもので、`a`、`u`、`d` と同じく、最後に書いたものと内側のグループのものが効きます。
`-` で切ることはできません。

## 理由

いまエラーになる書き方なので、いま動いているパターンは変わりません。
トルコ語の `i` や、ASCIIの文字とASCIIの外の文字を互いに写さないcase foldingはよく求められます。
Rubyの字句解析で割り算と見分けるのが難しいので、リテラルのフラグ (`/.../S`) には足しません。
