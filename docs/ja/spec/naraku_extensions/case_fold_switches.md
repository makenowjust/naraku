---
translation: ../../../en/spec/naraku_extensions/case_fold_switches.md
translation_sha256: 01311d1f500e2b5e07a253588e46d2bfc45afd508b9ed727041614cc4808ab95
---
# case foldingの種類とロケールを選ぶスイッチ `(*case_fold=値)`、`(*case_fold_locale=値)`

## 現在のOnigmo/Rubyの挙動

`i` のもとのcase foldingは完全なもの (`ß` が `ss` に写る) で、種類もロケールも選べません。
`(*` はエラーです ([`switches`](./switches.md))。

```ruby
Regexp.new('(*case_fold=simple)ss')   # => RegexpError (target of repeat operator is not specified)
```

## Narakuの挙動

スイッチ `(*case_fold=値)` でcase foldingの種類を、`(*case_fold_locale=値)` でロケールを選べます ([大文字・小文字を区別しないマッチ](../case-folding.md#case-folding)、テストケース `fold_switches`)。

- `(*case_fold=値)`: `full` は完全なもの (デフォルト)、`simple` は単純なもの。
- `(*case_fold_locale=値)`: `none` はロケールなし (デフォルト)、`tr` と `az` はトルコ語とアゼルバイジャン語、`lt` はリトアニア語、`ascii` は `A-Z` と `a-z` だけを対応させるもの。

ほかのスイッチと同じく、パターンかグループの先頭に書き、その全体に効きます ([フラグとスイッチ](../flags-and-switches.md#スイッチ))。
値がないときと、上に挙げた値でないときは、エラー `INVALID_SWITCH_VALUE` です。

## 理由

いまエラーになる書き方なので、いま動いているパターンは変わりません。
トルコ語の `i` や、`A-Z` と `a-z` だけを対応させるcase foldingはよく求められます。

インラインのフラグにすると、1文字では何を選ぶのかが読み取れません。
Onigurumaでは `(?S)`、`(?L)`、`(?D)` が別の意味なので、同じ文字を使うと紛らわしくもなります。

ロケールは互いに排他的なので、1つのスイッチの値として選びます。
ASCIIに限ることもロケールの1つとみなすと、選び方が一貫します。
