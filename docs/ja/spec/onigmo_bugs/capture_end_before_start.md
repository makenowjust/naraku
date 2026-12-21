---
translation: ../../../en/spec/onigmo_bugs/capture_end_before_start.md
translation_sha256: 250d2262d1c4315aa88e3afd9bf22e47faf690d940d04f638e8373705bde778e
---
# 回数が固定の繰り返しで、キャプチャの終わりが始まりより前になる

## 現在のOnigmo/Rubyの挙動

回数が固定の繰り返し (`{3}`、`{3,3}`) の中のグループは、あとのループが失敗して前のループに戻っても、グループの始まりが元に戻らないことがあります。
終わりは前のループの値のままなので、キャプチャの始まりが終わりより後ろになります。
そのキャプチャの文字列を取り出す操作は、`ArgumentError` になります。

```ruby
m = "1b".match(/(1|^){3}/)
m.begin(1)                # => 1
m.end(1)                  # => 0
m.to_a                    # => ArgumentError (negative string size (or size too big))
"1b".scan(/(1|^){3}/)     # => ArgumentError
```

起きるのは、本体が空文字列にも一致しうる (`^`、`\b`、`\B`、`(?<!\w)` など) ときです。
回数が可変の繰り返し (`{1,3}`) や、グループを後方参照するパターン (`/(1|^){3}(?:\1)?/`) では起きません。

```ruby
"1b".scan(/(1|^){1,3}/)   # => [["1"]]
```

`MatchData#to_a`、`captures`、`[]` と、`scan`、`split` が、この `ArgumentError` になります。`begin` と `end` は、食い違った値を返します。

## Narakuの挙動

キャプチャの始まりが終わりより後ろになることはありません ([繰り返し](../quantifiers.md#空のループ)、テストケース `quant_capture_of_fixed_count`)。

## 理由

始まりが終わりより後ろのキャプチャは、文字列として取り出せません。
同じパターンが、回数が固定かどうかや、後方参照があるかどうかで、例外になったりならなかったりするのは、誰も望まない挙動です。
