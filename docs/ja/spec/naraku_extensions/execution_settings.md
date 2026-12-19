---
translation: ../../../en/spec/naraku_extensions/execution_settings.md
translation_sha256: 6d406f6bb497704c0960f6d42e53f3be98ec1a094b89adab3bd194f866617970
---
# 資源の制限のスイッチ `(*名前=値)` と実装の設定 `(**名前)`

## 現在のOnigmo/Rubyの挙動

パターンの中で資源の制限を変える書き方はありません。
Rubyではマッチングの時間の上限をパターンの外で決めます (`Regexp.timeout` と、`Regexp.new` の `timeout:`)。
`(*` も `(**` もエラーです ([`switches`](./switches.md))。

```ruby
Regexp.new('(*timeout=1)a')   # => RegexpError (target of repeat operator is not specified)
Regexp.new('(**foo)a')        # => RegexpError (target of repeat operator is not specified)
```

## Narakuの挙動

パターン全体の先頭には2つの形の設定を書けます ([フラグとスイッチ](../flags-and-switches.md#資源の制限のスイッチ))。

- `(*名前=値)`: 資源の制限のスイッチです。
  仕様のスイッチなので、どのエンジンも従います。
- `(**名前)`、`(**名前=値)`: 実装の設定です。
  エンジンごとの設定で、エンジンは知らない名前を無視します。

### 共通の規則

どちらの形もパターン全体の先頭のスイッチの並びにだけ書けます。
その並びでは機能のスイッチとどの順にも混ぜられます。
パターン全体の先頭のスイッチの並びの外に書くと、エラー `MISPLACED_SWITCH` です。
Rubyでパターンを埋め込むと (`/x#{re}/`)、埋め込んだパターンはグループ `(?-mix:...)` の中になります。
そのため、埋め込んだパターンの先頭の設定もエラーです。

名前はASCIIの英字、数字、`_` を1文字以上並べて書きます。
エンジンは知らない名前の実装の設定を、警告を出して無視します (テストケース `implementation_setting`、`implementation_setting_name`、`implementation_setting_wrong_form`)。
知らない名前の値は `)` までのどんな文字でもかまいません。
名前のない `(**)` や、名前にほかの文字を含む `(***foo)` は、`(*名前)` のない名前と同じくエラー `UNDEFINED_SWITCH` です。
仕様のスイッチの名前を `(**名前)` と書くと、エラー `WRONG_SWITCH_FORM` です。
エンジンが実装の設定として知っている名前を `(*名前)` と書いたときも、同じエラーです。

値は設定ごとに決まった書き方で書きます (下の表の「値」の列)。
整数とバイト数は、ASCIIの10進数の数字だけで書きます。
値がないとき、値の書き方に合わないとき、取れる値より大きいときは、エラー `INVALID_SWITCH_VALUE` です。
値のない設定に `=値` を書いたときも、同じエラーです。

設定の値は、コンパイルのときの値を最初の値とし、パターンに書いた順に設定を重ねたものです (テストケース `limit_switch_lowers`、`limit_switch_host_limit`、`limit_switch_timeout`、`limit_switch_position`、`limit_switch_value`、`limit_switch_timeout_value`)。
マッチングのときの値があれば、マッチングの上限とマッチングのオプションは、パターンによらずその値を使います。

### 設定の一覧

Narakuが知っている設定を、種類ごとにテーブルにします。
「重ね方」は、それまでの値にパターンの設定を重ねたときの値です。
「デフォルト」は、コンパイルのときの値がないときの最初の値で、公開のヘッダの定数の名前で書きます。

#### 資源の制限のスイッチ

| 書き方 | 値 | 意味 | 重ね方 | デフォルト |
|---|---|---|---|---|
| `(*max_interval_bound=値)` | 整数 (4294967295まで) | 区間の数の上限 ([繰り返し](../quantifiers.md#区間の書き方)) | 小さいほう | `NK_DEFAULT_MAX_INTERVAL_BOUND` |
| `(*max_parse_depth=値)` | 整数 (4294967295まで) | グループと文字クラスの入れ子の深さの上限 (超えるとエラー `PARSE_DEPTH_LIMIT_EXCEEDED`) | 小さいほう | `NK_DEFAULT_MAX_PARSE_DEPTH` |
| `(*timeout=値)` | 秒 | マッチングの時間の上限 (超えるとエラー `MATCH_TIMEOUT`) | 小さいほう。上限なしより、どの値も小さい | `NK_DEFAULT_MATCH_TIMEOUT_NS` (上限なし) |

`(*timeout=値)` の値は、`Regexp.timeout` と同じく小数でも書けます (例: `(*timeout=0.5)`)。
小数点のあとには9桁まで書け、小数点の前とあとには、どちらも数字が要ります。
`(*timeout=0)` はエラー `INVALID_SWITCH_VALUE` です。
ほかの上限では0も正しい値です (例: `(*max_parse_depth=0)` のパターンにはグループを書けません)。

#### パターンを読むときとコンパイルの上限

| 書き方 | 値 | 意味 | 重ね方 | デフォルト |
|---|---|---|---|---|
| `(**max_parse_arena_size=値)` | バイト数 (`SIZE_MAX` まで) | パターンを読むときとコンパイルするときに使うarenaの大きさの上限 (超えるとエラー `ARENA_SIZE_LIMIT_EXCEEDED`) | 小さいほう | `NK_DEFAULT_MAX_PARSE_ARENA_SIZE` |
| `(**max_parse_stack_size=値)` | バイト数 (`SIZE_MAX` まで) | パターンを読むときのスタックの大きさの上限で、パターンを読むときに渡したスタックの基点から数えます (超えるとエラー `STACK_LIMIT_EXCEEDED`) | 小さいほう | `NK_DEFAULT_MAX_PARSE_STACK_SIZE` (調べない) |
| `(**max_nfa_size=値)` | バイト数 (`SIZE_MAX` まで) | NFAの大きさの上限。超えるパターンはバックトラックでマッチングします | 小さいほう | `NK_DEFAULT_MAX_NFA_SIZE` |

`(**no_backtrack)` のパターンでNFAが上限を超えると、コンパイルのエラー `NFA_SIZE_LIMIT_EXCEEDED` です。

#### マッチングの上限

| 書き方 | 値 | 意味 | 重ね方 | デフォルト |
|---|---|---|---|---|
| `(**max_match_stack_size=値)` | バイト数 (`SIZE_MAX` まで) | マッチングのスタックの大きさの上限 (超えるとエラー `MATCH_STACK_LIMIT_EXCEEDED`) | 小さいほう | `NK_DEFAULT_MAX_MATCH_STACK_SIZE` |
| `(**max_memo_table_size=値)` | バイト数 (`SIZE_MAX` まで) | メモ化テーブルの大きさの上限で、非包含演算子のテーブルも含めます | 小さいほう | `NK_DEFAULT_MAX_MEMO_TABLE_SIZE` |

メモ化テーブルが上限を超えたときにどうなるかは、`(**memo_table=値)` で決まります ([マッチングのオプション](#マッチングのオプション))。

#### キャッシュの上限

| 書き方 | 値 | 意味 | 重ね方 | デフォルト |
|---|---|---|---|---|
| `(**max_dfa_cache_size=値)` | バイト数 (`SIZE_MAX` まで) | DFAごとの状態のキャッシュの大きさの上限 | 小さいほう | `NK_DEFAULT_MAX_DFA_CACHE_SIZE` |
| `(**max_pike_cache_size=値)` | バイト数 (`SIZE_MAX` まで) | Pike VMの文字クラスのテーブルの大きさの上限 | 小さいほう | `NK_DEFAULT_MAX_PIKE_CACHE_SIZE` |

キャッシュが上限を超えてもエラーにはならず、エンジンはキャッシュの中身を捨ててマッチングを続けます。

#### コンパイルの条件の設定

| 書き方 | 値 | 意味 | 重ね方 | デフォルト |
|---|---|---|---|---|
| `(**no_backtrack)` | なし | バックトラックしないでマッチングします。バックトラックが要るパターンはコンパイルのエラー `BACKTRACKING_REQUIRED` です | どれかで指定すれば有効 | 無効 |
| `(**must_be_memoizable)` | なし | `Regexp.linear_time?` が真にならないパターンは、コンパイルのエラー `NOT_MEMOIZABLE` です | どれかで指定すれば有効 | 無効 |

`(**no_backtrack)` と `(**must_be_memoizable)` を両方書くと、エラー `CONFLICTING_EXECUTION_SETTINGS` です。
メモ化はバックトラックの上で行うので、2つの設定は両立しません。

#### マッチングのオプション

| 書き方 | 値 | 意味 | 重ね方 | デフォルト |
|---|---|---|---|---|
| `(**memo_table=値)` | `auto`、`keep_all`、`evict`、`none` のどれか | メモ化テーブルの使い方 | 後に書いた値 | `NK_DEFAULT_MEMO_TABLE_STRATEGY` |
| `(**upgrade_len=値)` | バイト数 (`SIZE_MAX` まで) | fast compileでマッチングする文字列の長さの上限 | 後に書いた値 | `NK_DEFAULT_UPGRADE_LEN` |
| `(**upgrade_ticks=値)` | 整数 (`SIZE_MAX` まで) | fast compileで行うマッチングのtickの合計の上限 | 後に書いた値 | `NK_DEFAULT_UPGRADE_TICKS` |

メモ化テーブルは、マッチングが十分な回数バックトラックしてから使います。
`(**memo_table=値)` の値の意味は次のとおりです。

- `keep_all`: メモ化テーブルが `max_memo_table_size` を超えると、エラー `MATCH_MEMO_LIMIT_EXCEEDED` です。
- `evict`: メモ化テーブルが `max_memo_table_size` を超えると、いちばん古い位置の記録を捨てて続けます。
- `auto`: `Regexp.linear_time?` が真のパターンでは `keep_all`、ほかのパターンでは `evict` です。
  ただし、ほかのパターンでは、メモ化テーブルに当たる割合がとても低いときや、記録が `max_memo_table_size` に収まらなくなったときに、メモ化テーブルを使うのをいったんやめます。
  やめたあと、十分な回数バックトラックしてから、空のメモ化テーブルでまた使い始めます。この回数は、やめるたびに倍になります。
- `none`: メモ化テーブルを使いません。

`(**upgrade_len=値)` と `(**upgrade_ticks=値)` は、fast compileからfull compileへupgradeするときを決めます。
エンジンはパターンをまずfast compileでコンパイルし、長い文字列のマッチングやtickの多いマッチングになったときに、full compileへupgradeできます。
ただし、`abc` や `\d+` のように、fast compileのままで線形の時間でマッチングでき、full compileにしても速くならないパターンは、upgradeしません。
どちらかが0なら、始めからfull compileでコンパイルします。
どちらの設定も、マッチの結果を変えません。

## 理由

パターンは信頼できない入力から来ることがあります (例: `Regexp.new(params[:q])`)。
パターンが制限を緩められると、アプリケーションが入れた保護をパターンが外せてしまいます。
そのため、パターンは制限を厳しくできるだけで、緩めることはできません。
`(*timeout=0)` をエラーにするのは、時間の上限の0には意味がなく、上限なしと読み違えやすいからです。
コンパイルの条件の設定も同じく、パターンは条件を足せるだけで、コンパイルのときに付けた条件を外せません。

実装の設定を `(**` の形に分けるのは、エンジンごとの設定をほかのエンジンが無視できるようにするためです。
仕様のスイッチの名前を `(**` の形で書くとエラーにするので、仕様の制限が知らないうちに無視されることはありません。

設定を書けるのをパターン全体の先頭だけにすると、規則が単純になります。
パターンの先頭を読めば設定が決まり、パターンの残りの全体に同じ設定が効きます。
