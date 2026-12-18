---
translation: ../../../en/spec/onigmo_bugs/failed_branch_keeps_captures.md
translation_sha256: c872913c6561d245df026a5142c639865dffdb61ed8c9c1d0bb585fcdbd8c546
---
# 失敗した枝で設定したキャプチャが残る

## 現在のOnigmo/Rubyの挙動

Onigmoは、バックトラックで元に戻す必要のあるグループの値だけをスタックに積みます。
その判定を誤ると、失敗した枝で設定したグループの値がバックトラックしても残ります。

```ruby
/(a(?:a|\1))b/.match("aaab")[0]        # => "aaab" (Perl、PCRE2、Onigurumaは "aab")
m = /(a|b|){2}aa/.match("aa")
[m.begin(1), m.end(1)]                 # => [1, 0]
m[1]                                   # => ArgumentError
```

1つ目は、枝 `a` で閉じたグループ1の終わりが、続く `b` の失敗のあとも戻らず、次の枝の `\1` がまだ閉じていないはずのグループの値 `aa` を読みます。
2つ目は、グループの始めが終わりより後ろになります。

## Narakuの挙動

失敗した枝で行ったキャプチャの変更は、始めも終わりもすべて元に戻ります ([参照](../references.md#後方参照)、テストケース `back_ref_restored_captures`)。

## 理由

同じ問いに、最適化が当てはまるかどうかで違う答えを返すのはバグです。

TruffleRuby 40.1.0は、2つの例のどちらもNarakuと同じ結果です (1つ目は `"aab"`、2つ目のグループ1は `[0, 0]`)。
JRuby 10.1.3.0も、2つ目の例はNarakuと同じ結果です。
