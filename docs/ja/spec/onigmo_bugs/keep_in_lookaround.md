---
translation: ../../../en/spec/onigmo_bugs/keep_in_lookaround.md
translation_sha256: 489a9aa8d55643a4ebdeecf2a944ef1e6dacc867daefbc8ef2e7af0397a11e6e
---
# 先読み・後読みの中の `\K` が、マッチの開始を動かす

## 現在のOnigmo/Rubyの挙動

先読み・後読みの中に `\K` を書けます。
`\K` はマッチの開始を後読みの中の位置や先読みの中の位置に動かします。
マッチの開始が検索の開始位置の前になったり、マッチが重なり合ったりします。

```ruby
"xab".match(/b(?<=\Kab)/, 2).offset(0)  # => [1, 3] (開始位置2より前から)
"aaaa".scan(/a(?<=\Kaa)/)               # => ["aa", "aa", "aa"]
```

## Narakuの挙動

先読み・後読みの中の `\K` は、部分式の呼び出しで届くものも含めて、エラー `KEEP_IN_LOOKAROUND` です ([アサーション](../assertions.md#先読みと後読み)、テストケース `lookaround_keep`)。

## 理由

マッチの開始がマッチの終わりの後ろや検索の開始位置の前に動くと、マッチの範囲として意味を持ちません。
PCRE2も先読み・後読みの中の `\K` をデフォルトでエラーにします。
