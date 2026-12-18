---
translation: ../../../en/spec/naraku_extensions/switches.md
translation_sha256: e52fcc87fe004d63730cf62988aefea822d7ee20b90f38eef86d7694744c94f4
---
# 機能のスイッチ `(*名前)`

## 現在のOnigmo/Rubyの挙動

`(*` は `(` のあとに量指定子 `*` が続く形で、エラーです。

```ruby
Regexp.new('(*class_sets)a')   # => RegexpError (target of repeat operator is not specified)
```

## Narakuの挙動

パターンかグループの先頭の `(*名前)` は、その部分式の全体で機能を切り替えます ([フラグとスイッチ](../flags-and-switches.md))。
デフォルトに戻すのは `(*名前=off)` です。

- `(*class_sets)`: 文字クラスを文字と文字列の集合として扱います ([文字クラス](../classes.md))。
- `(*string_escapes)`: 複数の文字を書いたエスケープを文字列にし、文字クラスに文字列のitemを書けるようにします ([`string_escapes`](./string_escapes.md))。
- `(*unicode_consistent)`: Unicodeでないエンコーディングで、一貫したcharsetを使います ([エンコーディング](../encoding.md))。
- `(*strict_escapes)`: 英数字の未知のエスケープをエラーにします ([文字](../characters.md#未知のエスケープ))。
- `(*grapheme_cluster_boundaries)`: `\y` と `\Y` を書記素クラスタの境界のアサーションにします ([`grapheme_boundary_escapes`](./grapheme_boundary_escapes.md))。
- `(*strict_assertion_quantifiers)`: アンカーと先読み・後読みに付けた量指定子をエラーにします ([`quantified_assertion`](../onigmo_quirks/quantified_assertion.md))。
- `(*character_names)`: `\N{名前}` を文字の名前にします ([`character_names`](./character_names.md))。
- `(*possessive_intervals)`: 区間 (`{n,m}` の形) のあとの `+` をpossessiveの印にします ([`possessive_interval`](../onigmo_quirks/possessive_interval.md))。
- `(*strict_class_ranges)`: 文字クラスの入れ子のクラスのすぐあとの `-` をエラーにします ([`range_with_nested_class`](../onigmo_bugs/range_with_nested_class.md))。

値を選ぶスイッチは `(*名前=値)` と書きます。

- `(*case_fold=値)`、`(*case_fold_locale=値)`: case foldingの種類とロケールを選びます ([`case_fold_switches`](./case_fold_switches.md))。

資源の制限を下げるスイッチも `(*名前=値)` と書きます。
エンジンごとの設定は、実装の設定 `(**名前)` と書きます。
どちらもパターン全体の先頭にだけ書けます。

- `(*max_parse_depth=値)`、`(*timeout=値)` など: 資源の制限を下げます ([`execution_settings`](./execution_settings.md))。
- `(**名前)`、`(**名前=値)`: 実装の設定です。
  エンジンは知らない名前を、警告を出して無視します ([`execution_settings`](./execution_settings.md))。

## 理由

いまのRubyと違う挙動のうち、デフォルトで変えられないものを機能ごとに選べるようにするためです。
`(*` はいまエラーになる書き方なので、いま動いているパターンは変わりません。
