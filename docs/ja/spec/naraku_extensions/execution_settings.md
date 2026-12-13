# 資源の制限のスイッチ `(*名前=値)` と実装の設定 `(**名前)`

## 現在のOnigmo/Rubyの挙動

パターンの中で資源の制限を変える書き方はありません。
Rubyではマッチングの時間の上限をホストの側で決めます (`Regexp.timeout` と、`Regexp.new` の `timeout:`)。
`(*` も `(**` もエラーです ([`switches`](./switches.md))。

```ruby
Regexp.new('(*timeout=1)a')   # => RegexpError (target of repeat operator is not specified)
Regexp.new('(**foo)a')        # => RegexpError (target of repeat operator is not specified)
```

## Narakuの挙動

パターン全体の先頭には2つの形の設定を書けます ([オプション](../options.md#資源の制限のスイッチ))。

- `(*名前=値)`: 資源の制限のスイッチです。仕様のスイッチなので、どのエンジンも従います。
- `(**名前)`、`(**名前=値)`: 実装の設定です。エンジンごとの設定で、エンジンは知らない名前を無視します。

資源の制限のスイッチは資源の制限を下げます (テストケース `limit_switch_lowers`、`limit_switch_host_limit`、`limit_switch_timeout`、`limit_switch_position`、`limit_switch_value`、`limit_switch_timeout_value`)。
名前は制限の名前で、値はASCIIの10進数の数字だけで書きます (例: `(*max_parse_depth=10)`)。
`(*timeout=値)` はマッチングの時間の上限で、値は秒です。
`Regexp.timeout` と同じく小数でも書け、小数点のあとに9桁まで書けます (例: `(*timeout=0.5)`)。

パターンを読むときとコンパイルするときは、ホスト (Rubyなど) の制限とスイッチの値の小さいほうが制限になります。
ホストの制限より大きい値はエラーにならず、制限はホストの制限のままです。
マッチングのときにホストが時間の上限を渡すと、`(*timeout=値)` の値より大きくても、ホストが渡した値を使います。
渡さないときはコンパイルのときに決めた値を使います。

値がないとき、数字でない文字を含むとき、制限の取れる値より大きいときは、エラー `INVALID_SWITCH_VALUE` です。
`(*timeout=0)` もエラーです。
ほかの制限の0は正しい値です (例: `(*max_parse_depth=0)` のパターンにはグループを書けません)。

エンジンは知らない名前の実装の設定を、警告を出して無視します (テストケース `implementation_setting`、`implementation_setting_name`、`implementation_setting_wrong_form`)。
Narakuが知っている実装の設定は、コンパイルの手間の設定 ([コンパイルの手間の設定](#コンパイルの手間の設定)) です。
知らない名前の値は `)` までのどんな文字でもかまいません。
名前はASCIIの英字、数字、`_` を1文字以上並べて書きます。
名前のない `(**)` や、名前にほかの文字を含む `(***foo)` は、`(*名前)` のない名前と同じくエラー `UNDEFINED_SWITCH` です。
仕様のスイッチの名前を `(**名前)` と書くと、エラー `WRONG_SWITCH_FORM` です。
エンジンが実装の設定として知っている名前を `(*名前)` と書いたときも、同じエラーです。

どちらの形もパターン全体の先頭のスイッチの並びにだけ書けます。
その並びでは機能のスイッチとどの順にも混ぜられます。
グループの先頭に書くとエラー `MISPLACED_SWITCH` で、同じ設定を2回書くとエラー `DUPLICATE_EXECUTION_SETTING` です。
Rubyでパターンを埋め込むと (`/x#{re}/`)、埋め込んだパターンはグループ `(?-mix:...)` の中になります。
そのため、埋め込んだパターンの先頭の設定もエラーです。

### コンパイルの手間の設定

実装の設定 `(**upgrade_len=値)` と `(**upgrade_ticks=値)` は、コンパイルの手間をどこまで省くかを決めます。
エンジンはパターンをまず手間を省いてコンパイルし、長い文字列のマッチングや手間のかかるマッチングになったときに、すべてをコンパイルし直せます。
`upgrade_len` は手間を省いた形でマッチングする文字列の長さ (バイト数) の上限、`upgrade_ticks` は手間を省いた形で行うマッチングの手間の合計の上限です。
どちらかが0なら、始めからすべてをコンパイルします。

どちらの設定も、マッチの結果を変えません。
値はASCIIの10進数の数字だけで書き、0以上です。
値がないとき、数字でない文字を含むとき、取れる値より大きいときは、エラー `INVALID_SWITCH_VALUE` です。
パターンの先頭の設定は、ホストが渡したその項目の値だけを置き換えます。
資源の制限と違い、ホストの値より大きい値も使います。

> **テストケース**: `implementation_setting_upgrade`
>
> * `/(**upgrade_len=0)(a|b)*c/ =~ "abac"` => MATCH `[(0, 4), (2, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**upgrade_ticks=0)(a|b)*c/ =~ "abac"` => MATCH `[(0, 4), (2, 3)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**upgrade_len=1)(**upgrade_ticks=1)(a|b)*c/ =~ "xabac"` => MATCH `[(1, 5), (3, 4)]` (onigmo=ERROR `"target of repeat operator is not specified"`)
> * `/(**upgrade_len=18446744073709551616)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE`
> * `/(**upgrade_ticks=1.5)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE`
> * `/(**upgrade_len)a/ =~ "a"` => ERROR `INVALID_SWITCH_VALUE`
> * `/(**upgrade_len=1)(**upgrade_len=2)a/ =~ "a"` => ERROR `DUPLICATE_EXECUTION_SETTING`
> * `/(*upgrade_ticks=1)a/ =~ "a"` => ERROR `WRONG_SWITCH_FORM`
>
> 0は始めからすべてをコンパイルし、ほかの値でもマッチの結果は同じです。

## 理由

パターンは信頼できない入力から来ることがあります (例: `Regexp.new(params[:q])`)。
パターンが制限を緩められると、アプリケーションが入れた保護をパターンが外せてしまいます。
そのため、パターンは制限を厳しくできるだけで、緩めることはできません。
`(*timeout=0)` をエラーにするのは、時間の上限の0には意味がなく、上限なしと読み違えやすいからです。

実装の設定を `(**` の形に分けるのは、エンジンごとの設定をほかのエンジンが無視できるようにするためです。
仕様のスイッチの名前を `(**` の形で書くとエラーにするので、仕様の制限が知らないうちに無視されることはありません。

設定を書けるのをパターン全体の先頭だけにすると、規則が単純になります。
パターンの先頭を読めば設定が決まり、パターンの残りの全体に同じ設定が効きます。
