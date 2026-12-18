# Translating the documents

The documents in `docs/ja/` are the originals, in Japanese.
The documents in `docs/en/` are their English translations.
This file is the guide and the glossary for the translators.

## Files

- Translate `docs/ja/<kind>/<path>.md` into `docs/en/<kind>/<path>.md`, at the same path (e.g., `docs/ja/spec/onigmo_bugs/keep_in_lookaround.md` into `docs/en/spec/onigmo_bugs/keep_in_lookaround.md`).
  Keep the file names, including the IDs of the entries of `onigmo_bugs/`, `onigmo_quirks/` and `naraku_extensions/`.
- Do not change the files of `docs/ja/`.
  If the Japanese looks wrong, translate it as it is and report it.
- Do not write the frontmatter (`translation`, `translation_sha256`), and do not copy it from the Japanese file.
  `rake "translations:stamp[docs/en/spec/<path>.md]"` writes it into both files of the pair.
- `rake translations` checks the pairs: the frontmatter, the test cases and the links.
  Before the files are stamped, it reports the missing frontmatter; the other failures are the translator's to fix.

## What to keep as it is

### Test cases

A test case is a blockquote.
Translate only its heading and its description.

```markdown
> **テストケース**: `match_priority`
>
> * `/a|ab/ =~ "ab"` => MATCH `[(0, 1)]`
>
> 結果は最長のマッチではなく、優先順位で最初に読めたマッチです。
```

becomes

```markdown
> **Test case**: `match_priority`
>
> * `/a|ab/ =~ "ab"` => MATCH `[(0, 1)]`
>
> The result is not the longest match but the first match in the order of the priority.
```

- The heading is `> **Test case**: ` with an ASCII colon, followed by the name.
- Do not change the name, or a single character of a line that begins with `> * ` (the patterns, the strings, the results, the `onigmo=` results and the Ruby error messages in them).
  `rake translations` compares these lines with the Japanese file, and their order too.
- Keep the empty `>` lines where the Japanese has them.

### Lines

The handwritten documents have one sentence per line, and so does the English.
Translate sentence by sentence, in the order of the Japanese.
Where the English needs two sentences for one Japanese sentence, put them on two lines.
Keep the list items, the tables, the blank lines and the indentation of the continued lines of a list item.

### Code

- Keep the code blocks, except the Japanese comments in them, which you translate (`# 止まらない` becomes `# does not stop`).
- Keep the code spans, except the Japanese placeholders in the syntax written in prose:
  `名前` becomes `name`, `値` becomes `value`, `条件` becomes `cond`, `フラグ` becomes `flags`, `文字` becomes `char`, `版` becomes `version`, and `(開始, 終了)` becomes `(start, end)`.
  For example, `(*名前=値)` becomes `(*name=value)`, `(?<名前>X)` becomes `(?<name>X)`, `(?(条件)X|Y)` becomes `(?(cond)X|Y)` and `[.文字.]` becomes `[.char.]`.
  The lines of the test cases have no such placeholders; do not touch them.
- Keep the error codes (`INVALID_GROUP_NAME`), the names of the switches (`(*class_sets)`) and the quoted messages of Ruby (`"invalid pattern in look-behind"`).

### Links

- Keep the links to files and to the entries (``[`keep_skips_next_match`](./onigmo_bugs/keep_skips_next_match.md)``).
  The relative paths are the same in `docs/en/`.
- Rewrite the anchors of the headings to the anchors of the English headings (`./matching.md#連続するマッチ` becomes `./matching.md#successive-matches`).
  The [headings](#headings) below give the English heading of every heading of the main files, and its anchor.
  Use them, also for the headings of your own file, so that the links from the other files find them.
- Translate the text of a link as any other text (`[連続するマッチ](./matching.md#連続するマッチ)` becomes `[successive matches](./matching.md#successive-matches)`).
  A link whose text is the title of a file (`[文字クラス](./classes.md)`) takes the English title (`[Character classes](./classes.md)`).
- An anchor is the heading in lower case, without the characters other than letters, digits, `_`, `-` and spaces, and with the spaces as `-`.
  The backquotes go, and their contents stay: ``String items (`(*string_escapes)`)`` gives `string-items-string_escapes`.
  A heading that repeats an earlier heading of the file gets `-1`, `-2` and so on.

## Style

- This is a specification.
  Keep each claim of the Japanese and how strongly it is made.
  Add nothing (no explanations, no examples, no hedges) and leave nothing out (no qualification such as デフォルトでは, ただし or `i` のもとで).
- A plain statement in Japanese (〜します, 〜です) is a plain statement in the present tense in English: "`(?~X)` reads the ranges that ...", not "will read" or "should read".
  〜べきです is "should", 〜できます is "can", 〜しうる is "may", 〜ことがあります is "may" or "sometimes".
  Past tense stays past: "Onigmoではエラーでした" is "This was an error in Onigmo".
- Where the Japanese says 実装は or 参考実装は, it states what the reference implementation (Kagura) does, not what the specification requires.
  Keep that subject: "the implementation" or "the reference implementation", not "Naraku" and not a sentence without a subject.
  Naraku is the name of both the specification and the implementation; translate "Naraku" as "Naraku".
- Write plain English, as in `README.md` and `kagura/README.md`: short sentences, the words of the glossary, no figures of speech.
  American spelling (behavior), no contractions (does not), no comma before the last item of a list (`gsub`, `scan` and `split`), "e.g.," for 例:.
- Japanese punctuation: 、 is a comma, 「...」 is "...", 〜 between two values is "to" (`\1` to `\9`, U+D800 to U+DFFF).
- In a test case, 1つ目, 2つ目 and 最後の2つ refer to the lines of the test case: "The first", "The second", "The last two".
- Headings and titles are short noun phrases, with only the first word capitalized (Character classes, Back references with levels).
  The titles of the entries (the first line of a file of `onigmo_bugs/` and so on) are sentences in Japanese; translate them as they are, without a period.

### Sentences that recur

| Japanese | English |
|---|---|
| (テストケース `x`)、(テストケース `x`、`y`) | (test case `x`), (test cases `x` and `y`) |
| スイッチ `(*名前)` は、Narakuの拡張です (``[`switches`](...)``)。 | The switches `(*name)` are an extension of Naraku (``[`switches`](...)``). |
| いまエラーになる書き方なので、いま動いているパターンは変わりません。 | This syntax is an error now, so no pattern that works now changes. |
| Onigmoと同じです (...)。 | This is the same as Onigmo (...). |
| …は、誰も望まない挙動です。 | … is behavior that no one wants. |
| マッチングの結果は変わりません。 | The matching result does not change. |
| 調べたコーパス (標準ライブラリとgem 206個の正規表現リテラル) | the surveyed corpus (the regexp literals of the standard library and 206 gems) |
| TruffleRuby 40.1.0は、Narakuと同じく、… | TruffleRuby 40.1.0, like Naraku, … |
| デフォルトではいまのRubyと同じに読み、…をスイッチで選べるようにします。 | By default, it is read as the current Ruby reads it, and a switch chooses … |

## Glossary

One Japanese term has one English term.
Use the English of this glossary even where another word would read better in a sentence.
A term that is not here takes the English of the code and the documents of the repository (`docs/api/`, `include/naraku/*.h`, `lib/naraku/`, `kagura/`), then of Onigmo (`doc/RE`) and Ruby (`doc/_regexp.rdoc`), then of Unicode (UTS #18, UAX #29, UAX #44).
Report the terms you add.

### General

| Japanese | English | Note |
|---|---|---|
| 仕様 | specification | |
| 仕様の本文 | body of the specification | The main files, as opposed to the entries. |
| 項目 (`onigmo_bugs/` などの) | entry | Not "item", which is an item of a character class. |
| バグ | bug | |
| 直感的でない挙動 | unintuitive behavior | What `onigmo_quirks/` has. |
| 拡張 | extension | "an extension of Naraku" |
| 挙動 | behavior | |
| いまのRuby | the current Ruby | |
| 現在のOnigmo/Ruby | the current Onigmo/Ruby | |
| 実装 | implementation | |
| 参考実装 | reference implementation | Kagura. |
| エンジン | engine | |
| テストケース | test case | |
| パターン | pattern | |
| 正規表現 | regular expression | |
| 正規表現リテラル | regexp literal | As Ruby calls it. |
| 不具合 | defect | Kept apart from バグ (bug). |
| 本家のOnigmo、本家のOniguruma | the upstream Onigmo, the upstream Oniguruma | |
| 表す | stand for | |
| 中身 | contents | Of a lookbehind, an absence operator, a cache or a string. |
| 決まった形 | defined form | Not "fixed", which is for encodings. |
| 文字列リテラル | string literal | |
| 式展開 | interpolation | `/x#{re}/` |
| 埋め込む | embed | |
| パーサ、パースする | parser, parse | |
| 構文木 | syntax tree | |
| 構文 | construct | "how each construct is read" |
| 書き方 | syntax | "the same syntax as Perl", "This syntax is an error now" |
| 形 | form | "the form of an interval" |
| コンパイルする | compile | |
| 警告 | warning | The parser "returns" a warning (返す); Onigmo and Ruby "emit" one (出す). |
| エラー | error | "error `UNKNOWN_ESCAPE`", without "the": "is error `UNDEFINED_GROUP`". |
| 未定義 | undefined | |
| 経路 | path | The way a pattern takes to the engine (a regexp literal or `Regexp.new`). |
| 前処理 | preprocessing | Of `re.c` and of the Ruby parser. |
| 互換 | compatibility | "for compatibility"; 互換のcharset is below. |
| 修正する、直す | correct | Not "fix", which is 固定する. |
| コーパス | corpus | |
| 最適化 | optimization | |
| 展開する | expand | |
| 書き換え | rewriting | |
| 保守的に | conservatively | |
| 見積もる | estimate | |
| 引く (名前で) | look up | |
| 解決する | resolve | |

### Matching

| Japanese | English | Note |
|---|---|---|
| マッチング | matching | The procedure that tries the pattern from a position: "a matching", "the matching". Never "match". |
| マッチ、マッチする | match | A result of a matching, and the verb. Never "matching", except in the title 大文字・小文字を区別しないマッチ. |
| マッチングの規則 | rules of matching | |
| マッチングの入力 | matching input | |
| マッチングの状態、状態 | matching state, state | |
| マッチングの結果 | matching result | |
| マッチ結果 | match result | |
| マッチの範囲 | range of the match | |
| マッチの開始 | start of the match | The part of the state that `\K` moves. |
| 開始位置 | start position | "the start position of the search" |
| 前のマッチの終わり | end of the previous match | Where `\G` matches; `NK_ASSERTION_TYPE_END_OF_PREVIOUS_MATCH`. |
| 位置 | position | "position 0" |
| いまの位置 | current position | |
| 文字の境界、文字の境目 | character boundary | |
| 候補 | candidate | |
| 優先順位 | priority | "in the order of the priority" |
| バックトラック | backtracking; backtrack | Noun; verb. |
| 続き | what follows | "when what follows fails" |
| 読む | read | Not "consume". |
| 読み方 | way of reading | "the first way of reading that succeeds" |
| 道 | way | A way of calls back to a group. |
| 前向き、後ろ向き | forward, backward | |
| 向き | direction | |
| 読む向き | direction of reading | |
| 連接 | concatenation | |
| 検索 | search | |
| 後ろ向きの検索 | backward search | |
| 連続するマッチ | successive matches | |
| 取り出す (マッチを) | take | "the matches that `String#gsub` takes" |
| 空のマッチ | empty match | |
| 何も読まない | read nothing | |
| 読み飛ばす | skip | |
| 成功する、失敗する | succeed, fail | |
| 成り立つ | hold | A condition or an assertion holds. |
| 残る | stay | "the captures made in `X` stay". Not "remain". |
| 確かめる | check | |
| 打ち切る | abort | |
| 前提にする | assume | |

### Characters and escapes

| Japanese | English | Note |
|---|---|---|
| 文字 | character | |
| 文字リテラル | literal | |
| 特別な意味を持つ文字 | special character | |
| 文字の並び | run of characters | Characters written in a row: literals and escapes of characters. |
| 並び | run | "the run of switches at the head of the pattern" |
| 連なり | series | "a series of byte escapes" |
| 文字列 | string | Also an element of a character class with two or more characters. |
| 文字の列 | sequence of characters | The characters of a named sequence, and the characters that a construct reads. An element of a character class is a 文字列 (string). |
| エスケープ | escape | |
| エスケープシーケンス | escape sequence | |
| 未知のエスケープ | unknown escape | |
| 行の継続 | line continuation | |
| 制御文字 | control character | |
| バイトのエスケープ | byte escape | |
| メタ文字 | meta character | Of `\M-X` only. |
| Unicodeのエスケープ | Unicode escape | |
| 符号位置 | code point | |
| 文字のコード | character code | The value that `\x{...}` writes, in the encoding. |
| コード | code | |
| 文字の名前 | character name | |
| 名前の付いた文字の列 | named character sequence | |
| ドット | dot | |
| 改行 | newline | |
| 書記素クラスタ | grapheme cluster | |
| 拡張書記素クラスタ | extended grapheme cluster | |
| 書記素クラスタの境界 | grapheme cluster boundary | |
| 地域指示子 | regional indicator | |
| サロゲート、上位サロゲート、サロゲートペア | surrogate, high surrogate, surrogate pair | |
| 16進数、8進数、10進数 | hexadecimal, octal, decimal | |
| 数字 | digit | |
| 数 | number | |
| 全角の数字 | fullwidth digit | |
| 英字、英数字 | letter, alphanumeric | |
| 記号 | symbol | |
| 符号 (`+`、`-`) | sign | |
| 区切り、区切る | separator, split | "split the bytes into characters" |
| 空白 | whitespace | "space" where it means U+0020 (空白 (0x20)). |
| 正しい、正しくない | valid, invalid | |
| 正しくないバイト列 | invalid byte sequence | |

### Character classes

| Japanese | English | Note |
|---|---|---|
| 文字クラス | character class | |
| item | item | An item of a character class. |
| 文字タイプ | character type | `\w`, `\d`, `\s`, `\h`. Not "shorthand class". |
| POSIXブラケット | POSIX bracket | `[:alpha:]` |
| プロパティ | property | `\p{...}` |
| 一般カテゴリ | general category | |
| スクリプト、スクリプト拡張 | script, script extensions | |
| ブロック | block | |
| 二値のプロパティ | binary property | |
| 文字列のプロパティ | property of strings | |
| 文字列のitem | string item | |
| 文字列の選択 | string disjunction | `\q{...}`. Not "alternation". |
| 範囲 | range | Of a class, of a match, of a switch. |
| 範囲の端 | end of a range | |
| 入れ子のクラス、入れ子の文字クラス | nested class, nested character class | |
| 入れ子 | nesting; nested | |
| 集合 | set | |
| 和集合、積集合、差集合、対称差、補集合 | union, intersection, difference, symmetric difference, complement | |
| 否定 | negation; negated | `[^...]`, `\P{...}` |
| 集合演算 | set operation | |
| 演算子 | operator | |
| 側 (`&&` などの) | operand | "an empty operand" |
| 結びつく | bind | "binds more loosely than the other items" |
| 重なったitem | overlapping item | |
| 文字列を含む集合 | set containing strings | |
| ASCIIとして定義されたitem | item defined as ASCII | |
| 広げる | widen | By case folding. |
| 閉じる (case foldingで) | close | "close each item under case folding", "a closed item" |
| 書かれた文字 | characters as written | "on the characters as written" |

### Repetition

| Japanese | English | Note |
|---|---|---|
| 繰り返し | repetition | |
| 量指定子 | quantifier | |
| アトム | atom | |
| ループ | iteration | One pass of the body of a repetition. Not "loop". |
| 本体 | body | |
| 下限、上限 | lower bound, upper bound | Of the number of iterations. 上限 of a resource is "limit". |
| greedy、reluctant、possessive | greedy, reluctant, possessive | The Japanese writes them in English. As `NK_QUANTIFIER_TYPE_RELUCTANT` and Onigmo; not "lazy". |
| 印 | marker | "the possessive marker" |
| 区間 | interval | `{n,m}` |
| 繰り返しの繰り返し | repetition of a repetition | |
| 回数つきの繰り返し | counted repetition | |
| 回数が決まっている | with an exact number of times | |
| 空のループ | empty iteration | |
| 下限までのループ | iteration up to the lower bound | |
| 任意のループ | optional iteration | An iteration beyond the lower bound. |
| 前進 | progress | "the iteration is a progress" |

### Groups and references

| Japanese | English | Note |
|---|---|---|
| 選択 | alternation | `X\|Y` |
| 選択肢 | alternative | |
| 枝 | branch | |
| グループ | group | |
| キャプチャ、キャプチャする | capture | |
| キャプチャのグループ | capture group | |
| 名前の付いたグループ、名前の付いたキャプチャ | named group, named capture | |
| 名前のないグループ | unnamed group | |
| 非キャプチャのグループ | non-capturing group | |
| アトミックなグループ、アトミックグループ | atomic group | |
| アトミック | atomic | |
| 非包含演算子 | absence operator | `(?~...)` |
| 番号 | number | "group number" |
| 相対の番号 | relative number | |
| グループの値 | value of a group | |
| 値がある、値がない | has a value, has no value | |
| 未設定 | unset | |
| 設定する | set | |
| 値を消す | clear the value | |
| 参照 | reference | |
| 後方参照 | back reference | Two words, as the headers. |
| 部分式 | subexpression | |
| 部分式の呼び出し | subexpression call | |
| 呼び出し、呼ぶ | call | |
| 再帰 | recursion | |
| 同じ位置での再帰 | recursion at the same position | |
| 呼び出しの深さ | call depth | |
| 深さ | depth | |
| レベル | level | |
| レベル付きの後方参照 | back reference with a level | |
| 条件分岐 | conditional | |
| 条件 | condition | |
| 届く | reach | |

### Assertions

| Japanese | English | Note |
|---|---|---|
| アサーション | assertion | |
| アンカー | anchor | |
| 行の始め、行の終わり | beginning of a line, end of a line | |
| 文字列の始め、文字列の終わり | beginning of the string, end of the string | |
| 始め、終わり、末尾 | beginning, end, end | |
| 先頭 | head | "the head of the pattern", "the head of a group", "the head of the string" |
| 単語の境界 | word boundary | |
| 単語の文字 | word character | |
| 先読み | lookahead | |
| 後読み | lookbehind | |
| 先読み・後読み | lookaround | |
| 肯定の、否定の | positive, negative | |
| 固定長 | fixed-length | |
| 長さに制限のない後読み | unrestricted lookbehind | |

### Flags, switches and settings

| Japanese | English | Note |
|---|---|---|
| オプション | option | Only an input of the API (`nk_match_options_t`, `match_options:`); the flags and the switches are not options. |
| マッチングのオプション | matching options | `nk_match_options_t` |
| フラグ | flag | "the `i` flag", "under `i`" |
| インラインのフラグ、インラインフラグ | inline flag | |
| フラグを付けたグループ | group with flags | `(?i:...)` |
| エンコーディングのフラグ | encoding flag | `u`, `e`, `s`, `n` of a regexp literal |
| 切り替える、切り替わり | change | Not "switch", which is スイッチ. |
| スイッチ | switch | `(*name)` |
| 機能のスイッチ | feature switch | |
| 値を選ぶスイッチ | switch with a value | |
| 仕様のスイッチ | switch of the specification | |
| 資源の制限 | resource limit | |
| 資源の制限のスイッチ | resource limit switch | |
| 実装の設定 | implementation setting | `(**name)`. The code calls the two forms together "execution settings"; that is not a translation of either. |
| 設定 | setting | |
| 効く | apply; in effect | "the switch that applies", "the settings in effect at that place" |
| スイッチが効く範囲 | scope of a switch | |
| 〜のもと (`i` のもと、スイッチのもと) | under | "under `i`", "under `(*class_sets)`" |
| 〜のないところ (スイッチのないところ) | without | "without the switch" |
| ありなし | with or without | |
| フリーフォーマット | extended mode | `x` |
| コメント | comment | |
| 時間の上限 | timeout | `(*timeout=...)` |
| 上限 (資源の) | limit | "the limit on the numbers of intervals" |
| 下げる、緩める、厳しくする | lower, relax, tighten | Of a limit. |
| コンパイルのときの値、マッチングのときの値 | value at compile time, value at match time | |
| 重ね方 | how it combines | The column of the table of `execution_settings`. |
| メモ化 | memoization | |
| メモ化テーブル | memo table | |
| メモ化地点 | memo location | As the compiler calls it; not in `docs/ja/spec/` yet. |
| 前検索 | prefilter | As the code calls it; not in `docs/ja/spec/` yet. |
| fast compile、full compile | fast compile, full compile | The Japanese writes them in English, as `include/naraku/engine.h` and `include/naraku/match_options.h` do. |
| upgrade | upgrade | From the fast compile to the full compile. |
| tick | tick | `(**upgrade_ticks=value)` |
| キャッシュ | cache | |

### Case folding

| Japanese | English | Note |
|---|---|---|
| 大文字・小文字を区別しないマッチ | case-insensitive matching | The title of `case-folding.md`. |
| 大文字・小文字を区別しない | case-insensitive | |
| 大文字、小文字 | uppercase, lowercase | |
| case folding | case folding | |
| 単純なcase folding、完全なcase folding | simple case folding, full case folding | `(*case_fold=simple)`, `(*case_fold=full)` |
| ロケール | locale | |
| 写す、写る | map | "case folding maps `A` to `a`" |
| 対応 | mapping | "the mapping to Unicode", "the Turkish and Azerbaijani mappings" |

### Encodings

| Japanese | English | Note |
|---|---|---|
| エンコーディング | encoding | |
| パターンのエンコーディング | pattern encoding | |
| 文字列のエンコーディング | string encoding | |
| マッチングのエンコーディング、マッチングするエンコーディング | matching encoding | |
| ソースのエンコーディング | source encoding | |
| 固定する、固定される | fix | Of an encoding only: "fixed encoding", `Regexp#fixed_encoding?`. |
| エンコーディングが固定されていないパターン | pattern whose encoding is not fixed | |
| エンコーディングの自動の固定 | automatic fixing of the encoding | |
| 付け替える (文字列のエンコーディングを) | relabel | Changing the encoding without changing the bytes. |
| 昇格、昇格する | promotion, be promoted | "The pattern is promoted to a UTF-8 pattern." Not "switch". |
| ASCII互換 | ASCII-compatible | |
| Unicodeのエンコーディング | Unicode encoding | |
| Unicodeでないエンコーディング | non-Unicode encoding | |
| ASCIIの外の文字 | non-ASCII character | |
| ASCIIの文字だけの文字列 | ASCII-only string | |
| charset | charset | |
| 互換のcharset | compat charset | |
| 一貫したcharset | consistent charset | |
| 性質 | attribute | "the attributes of characters", "attributes of encodings". Not "property", which is プロパティ. |
| Unicodeの文字データベース | Unicode Character Database | |
| 版 | version | |
| ダミーのエンコーディング | dummy encoding | |
| 私用領域 | Private Use Area | |
| 携帯の会社 | mobile carrier | |
| 正規化 | normalization | |
| まとまり | family | The column of the table of `encoding_list.md` (Family). |

## Headings

The English headings of the main files, with their anchors.
The anchors of the Japanese headings in the links become these.

### `README.md`

| Japanese | English | Anchor |
|---|---|---|
| Narakuの正規表現の仕様 | Specification of the regular expressions of Naraku | `specification-of-the-regular-expressions-of-naraku` |
| 目次 | Contents | `contents` |
| ファイルのフォーマット | File format | `file-format` |
| Onigmoとの違いの説明 | Descriptions of the differences from Onigmo | `descriptions-of-the-differences-from-onigmo` |

### `matching.md`

| Japanese | English | Anchor |
|---|---|---|
| マッチングの規則 | Rules of matching | `rules-of-matching` |
| マッチングの入力 | Matching input | `matching-input` |
| 文字と位置 | Characters and positions | `characters-and-positions` |
| マッチングの状態 | Matching state | `matching-state` |
| バックトラック | Backtracking | `backtracking` |
| 読む向き | Direction of reading | `direction-of-reading` |
| マッチングの結果 | Matching result | `matching-result` |
| 検索 | Search | `search` |
| 連続するマッチ | Successive matches | `successive-matches` |

### `characters.md`

| Japanese | English | Anchor |
|---|---|---|
| 文字 | Characters | `characters` |
| 文字リテラル | Literals | `literals` |
| エスケープシーケンス | Escape sequences | `escape-sequences` |
| 特別な意味を持つ文字 | Special characters | `special-characters` |
| 行の継続 | Line continuation | `line-continuation` |
| 未知のエスケープ | Unknown escapes | `unknown-escapes` |
| 制御文字 | Control characters | `control-characters` |
| バイトのエスケープ | Byte escapes | `byte-escapes` |
| Unicodeのエスケープ | Unicode escapes | `unicode-escapes` |
| 文字のコード | Character codes | `character-codes` |
| 文字の名前 | Character names | `character-names` |
| ドット | Dot | `dot` |
| 改行 | Newline | `newline` |
| 書記素クラスタ | Grapheme clusters | `grapheme-clusters` |

### `classes.md`

| Japanese | English | Anchor |
|---|---|---|
| 文字クラス (`#`) | Character classes | `character-classes` |
| 文字クラス (`##`) | Character classes | `character-classes-1` |
| 範囲と入れ子のクラス | Ranges and nested classes | `ranges-and-nested-classes` |
| 重なったitemの警告 | Warning for overlapping items | `warning-for-overlapping-items` |
| 文字タイプ | Character types | `character-types` |
| POSIXブラケット | POSIX brackets | `posix-brackets` |
| プロパティ | Properties | `properties` |
| 文字列のitem (`(*string_escapes)`) | String items (`(*string_escapes)`) | `string-items-string_escapes` |
| 文字列の選択 (`\q`) | String disjunctions (`\q`) | `string-disjunctions-q` |
| 範囲、否定、集合演算 | Ranges, negation and set operations | `ranges-negation-and-set-operations` |
| 文字列を含む集合 (`(*class_sets)`) | Sets containing strings (`(*class_sets)`) | `sets-containing-strings-class_sets` |

The links `classes.md#文字クラス` lead to the first of the two headings, as in Japanese.

### `quantifiers.md`

| Japanese | English | Anchor |
|---|---|---|
| 繰り返し | Repetition | `repetition` |
| 量指定子 | Quantifiers | `quantifiers` |
| 入れ子の繰り返しの警告 | Warning for nested repetitions | `warning-for-nested-repetitions` |
| 区間の書き方 | Interval syntax | `interval-syntax` |
| 繰り返せないもの | What cannot be repeated | `what-cannot-be-repeated` |
| アサーションの繰り返し | Repetition of assertions | `repetition-of-assertions` |
| 空のループ | Empty iterations | `empty-iterations` |

### `groups.md`

| Japanese | English | Anchor |
|---|---|---|
| 選択とグループ | Alternation and groups | `alternation-and-groups` |
| 選択 | Alternation | `alternation` |
| キャプチャ | Captures | `captures` |
| 非キャプチャのグループ | Non-capturing groups | `non-capturing-groups` |
| アトミックなグループ | Atomic groups | `atomic-groups` |
| 非包含演算子 | Absence operator | `absence-operator` |

### `assertions.md`

| Japanese | English | Anchor |
|---|---|---|
| アサーション | Assertions | `assertions` |
| 行と文字列のアンカー | Anchors of lines and strings | `anchors-of-lines-and-strings` |
| 単語の境界 | Word boundaries | `word-boundaries` |
| 書記素クラスタの境界 | Grapheme cluster boundaries | `grapheme-cluster-boundaries` |
| 先読みと後読み | Lookahead and lookbehind | `lookahead-and-lookbehind` |

### `references.md`

| Japanese | English | Anchor |
|---|---|---|
| 参照 | References | `references` |
| グループの指し方 | Referring to groups | `referring-to-groups` |
| 名前の読み方 | How names are read | `how-names-are-read` |
| 後方参照 | Back references | `back-references` |
| 部分式の呼び出し | Subexpression calls | `subexpression-calls` |
| 同じ位置での再帰 | Recursion at the same position | `recursion-at-the-same-position` |
| レベル付きの後方参照 | Back references with levels | `back-references-with-levels` |
| 条件分岐 | Conditionals | `conditionals` |

### `flags-and-switches.md`

| Japanese | English | Anchor |
|---|---|---|
| フラグとスイッチ | Flags and switches | `flags-and-switches` |
| フラグ | Flags | `flags` |
| インラインのフラグ | Inline flags | `inline-flags` |
| スイッチ | Switches | `switches` |
| 資源の制限のスイッチ | Resource limit switches | `resource-limit-switches` |
| 実装の設定 | Implementation settings | `implementation-settings` |
| 空白とコメント | Whitespace and comments | `whitespace-and-comments` |

### `case-folding.md`

| Japanese | English | Anchor |
|---|---|---|
| 大文字・小文字を区別しないマッチ | Case-insensitive matching | `case-insensitive-matching` |
| case folding | Case folding | `case-folding` |
| 文字の並び | Runs of characters | `runs-of-characters` |
| 後方参照 | Back references | `back-references` |
| 文字クラス | Character classes | `character-classes` |
| デフォルト | Default | `default` |
| `(*class_sets)` のもと | Under `(*class_sets)` | `under-class_sets` |

### `encoding.md`

| Japanese | English | Anchor |
|---|---|---|
| エンコーディング | Encodings | `encodings` |
| エンコーディングの性質 | Attributes of encodings | `attributes-of-encodings` |
| パターンのエンコーディング | Pattern encoding | `pattern-encoding` |
| エンコーディングの自動の固定 | Automatic fixing of the encoding | `automatic-fixing-of-the-encoding` |
| UTF-8への昇格 | Promotion to UTF-8 | `promotion-to-utf-8` |
| ASCII-8BITへの昇格 | Promotion to ASCII-8BIT | `promotion-to-ascii-8bit` |
| 文字列のエンコーディング | String encoding | `string-encoding` |
| マッチングのエンコーディング | Matching encoding | `matching-encoding` |
| charset | Charset | `charset` |
| エンコーディングで変わる規則 | Rules that change with the encoding | `rules-that-change-with-the-encoding` |
| 文字 | Characters | `characters` |
| バイトのエスケープ | Byte escapes | `byte-escapes` |
| Unicodeのエスケープ | Unicode escapes | `unicode-escapes` |
| 文字のコード | Character codes | `character-codes` |
| 文字の名前 | Character names | `character-names` |
| 文字クラス | Character classes | `character-classes` |
| 改行と書記素クラスタ | Newlines and grapheme clusters | `newlines-and-grapheme-clusters` |

### `encoding_list.md`

| Japanese | English | Anchor |
|---|---|---|
| エンコーディングの一覧 | List of encodings | `list-of-encodings` |
| Unicodeのエンコーディング | Unicode encodings | `unicode-encodings` |
| Unicodeでないエンコーディング | Non-Unicode encodings | `non-unicode-encodings` |
| 使えないエンコーディング | Encodings that cannot be used | `encodings-that-cannot-be-used` |

### The entries

Every file of `onigmo_bugs/`, `onigmo_quirks/` and `naraku_extensions/` has these headings.

| Japanese | English | Anchor |
|---|---|---|
| 現在のOnigmo/Rubyの挙動 | Current Onigmo/Ruby behavior | `current-onigmoruby-behavior` |
| Narakuの挙動 | Naraku's behavior | `narakus-behavior` |
| 理由 | Rationale | `rationale` |

`naraku_extensions/execution_settings.md` also has these.

| Japanese | English | Anchor |
|---|---|---|
| 共通の規則 | Common rules | `common-rules` |
| 設定の一覧 | List of settings | `list-of-settings` |
| 資源の制限のスイッチ | Resource limit switches | `resource-limit-switches` |
| パターンを読むときとコンパイルの上限 | Limits of parsing and compiling | `limits-of-parsing-and-compiling` |
| マッチングの上限 | Matching limits | `matching-limits` |
| キャッシュの上限 | Cache limits | `cache-limits` |
| コンパイルの条件の設定 | Settings of the conditions of compiling | `settings-of-the-conditions-of-compiling` |
| マッチングのオプション | Matching options | `matching-options` |

Its table columns 書き方, 値, 意味, 重ね方 and デフォルト are Syntax, Value, Meaning, How it combines and Default.
