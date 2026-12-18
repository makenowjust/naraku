---
translation: ../../../en/spec/naraku_extensions/grapheme_boundary_escapes.md
translation_sha256: 7502491c7b4994eb03a0ca800bcc32489b262ea857e5a57bc248592e0dcff6e0
---
# 書記素クラスタの境界 `\y` と `\Y`

## 現在のOnigmo/Rubyの挙動

`\y` と `\Y` は未知のエスケープで、文字 `y` と `Y` にマッチします (`-w` のときだけ警告が出ます)。

```ruby
/\y/ =~ "y"  # => 0
/\Y/ =~ "Y"  # => 0
```

## Narakuの挙動

`(*grapheme_cluster_boundaries)` のもとでは、`\y` は書記素クラスタの境界に、`\Y` は境界でない位置にマッチします ([アサーション](../assertions.md#書記素クラスタの境界)、テストケース `grapheme_boundary`)。
スイッチのないところでは、いまのRubyと同じく未知のエスケープで、文字 `y` と `Y` にマッチします。

## 理由

書記素クラスタの境界を確かめる方法がいまはありません。
`\y` と `\Y` はOnigurumaとSwiftと同じ書き方です。

いまのRubyでは、英字のエスケープは意味が定義されていなければ文字そのものにマッチし、Rubyのテスト (ruby/spec) もそれを確かめています。
そのため、デフォルトの意味は変えず、スイッチで選べるようにします。
