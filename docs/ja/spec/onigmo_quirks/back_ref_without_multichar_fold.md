---
translation: ../../../en/spec/onigmo_quirks/back_ref_without_multichar_fold.md
translation_sha256: cf0be322a1c2395ee1a396c2c354c96d570264002ea16dbb1f665aabb7b26db1
---
# `i` のもとの後方参照が、1文字を複数の文字に写すcase foldingを使わない

## 現在のOnigmo/Rubyの挙動

`i` のもとの文字の並びは `ß` と `ss` を等しいとみなしますが、後方参照は等しいとみなしません。

```ruby
/ß/i =~ "ss"        # => 0
/(ß)\1/i =~ "ßss"   # => nil
/(ss)\1/i =~ "ssß"  # => nil
/(ß)\1/i =~ "ßẞ"    # => 0
```

## Narakuの挙動

後方参照も文字の並びと同じく、グループの値をcase foldingした結果と等しい文字列を読みます ([大文字・小文字を区別しないマッチ](../case-folding.md#後方参照)、テストケース `fold_back_ref`)。

## 理由

同じ `i` のもとで、パターンに書いた文字列とグループの値とで等しいとみなす規則が違うのは、直感に反します。
