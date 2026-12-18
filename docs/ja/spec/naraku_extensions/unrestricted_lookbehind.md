---
translation: ../../../en/spec/naraku_extensions/unrestricted_lookbehind.md
translation_sha256: 19620a90742b562169a3ec6873869cd7acb5ec44a8e21ec4bcb2963225fe7739
---
# 長さに制限のない後読み

## 現在のOnigmo/Rubyの挙動

Onigmoの後読みは、中身が固定長の選択肢に分解できる場合だけ書けます。
どこまで書けるかは実装に依存していて、分かりにくいです。

```ruby
/(?<=foo|bar|buzz)x/      # 書ける
Regexp.new('(?<=fo+)x')   # => RegexpError (invalid pattern in look-behind)
Regexp.new('(?<=\X)x')    # => RegexpError (invalid pattern in look-behind)
/(?<a>ab|cd)(?<=a\g<a>a|bb)/            # 書ける
Regexp.new('(?<a>ab|c)(?<=a\g<a>a|bb)') # => RegexpError
```

## Narakuの挙動

後読みは中身を後読みの位置から後ろ向きに読みます ([マッチングの規則](../matching.md#読む向き))。
中身の長さに制限はなく、`\X`、繰り返し、後方参照、部分式の呼び出しも書けます ([文字](../characters.md#書記素クラスタ)、テストケース `gc_backward`)。

## 理由

いまエラーになる書き方なので、いま動いているパターンは変わりません。
JavaScriptなど、長さに制限のない後読みを持つ実装も多くあります。
