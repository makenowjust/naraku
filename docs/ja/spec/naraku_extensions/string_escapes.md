---
translation: ../../../en/spec/naraku_extensions/string_escapes.md
translation_sha256: 93082ee52fcf850d863e45a7ffca4e28b8a7594716047ded13510cc0a92b6cc2
---
# 文字列を書くエスケープのスイッチ `(*string_escapes)`

## 現在のOnigmo/Rubyの挙動

`\u{61 62}` は `\u{61}\u{62}` と同じで、2つの文字を続けて書いたものです。
量指定子は最後の文字だけに付き、文字クラスの中ではそれぞれの文字が1つのitemです。
`re.c` は、パターンをOnigmoに渡す前に `\u{...}` を書き換えます。
ASCIIの文字は `\x61\x62` のようなバイトのエスケープに、ASCIIの外の文字はそのバイト列になります。
そのため、Onigmoは複数の文字を書いた `\u{...}` を1つのエスケープとして見ません。

一方で、Rubyの文字列リテラルでは `"\u{61 62}"` は文字列 `ab` です。

文字クラスに文字列を書く方法はありません。
`\q` は未知のエスケープで、`q` にマッチします。
`(*` はエラーです ([`switches`](./switches.md))。

```ruby
Regexp.new('\A\u{61 62}+\z') =~ "abb"      # => 0
Regexp.new('\A\u{61 62}+\z') =~ "abab"     # => nil
Regexp.new('[\u{61 62}-z]') =~ "c"         # => 0
Regexp.new('[\q{ab}]+').match("q{ab}")     # => #<MatchData "q{ab}">
"\u{61 62}"                                # => "ab"
Regexp.new('(*string_escapes)\u{61 62}')   # => RegexpError (target of repeat operator is not specified)
```

## Narakuの挙動

`(*string_escapes)` のもとでは、複数の文字を書いたエスケープは文字列を表します ([文字](../characters.md#unicodeのエスケープ)、[文字クラス](../classes.md#文字列のitem-string_escapes)、テストケース `string_escapes_unicode`、`string_escapes_named_sequences`、`string_escapes_class`、`string_escapes_disjunction`、`string_escapes_unknown_q`、`string_escapes_operators`、`string_escapes_errors`、`string_escapes_fold_runs`、`string_escapes_fold_class`)。

- 複数の文字を書いた `\u{...}` と `\x{...}` は文字列です。
  文字クラスの外では、量指定子が文字列の全体に付きます (`\u{61 62}+` は `(?:ab)+`)。
  文字クラスの中では文字列の1つのitemです。
- 名前の付いた文字の列 (`(*character_names)` のもとの `\N{...}`) も文字列です。
  `(*class_sets)` は要りません。
- 文字クラスの中の `\q{...|...}` は文字列の選択です。
- 文字列を含む文字クラスは、`(*class_sets)` のないところでは1文字を先に試し、そのあと短い文字列から試します。
  `(*class_sets)` のもとでは長い文字列から試します。
- 文字列のプロパティ (`\p{RGI_Emoji}` など) には、`(*string_escapes)` と `(*class_sets)` の両方が要ります。

スイッチのないところでは、いまのRubyと同じく `\u{61 62}` は `\u{61}\u{62}` と同じです (テストケース `esc_unicode`)。
`\q` は未知のエスケープです。
文字クラスの外の `\q` はスイッチのもとでも未知のエスケープです。
スイッチのないところに書いた名前の付いた文字の列と文字列のプロパティは、エラー `STRING_ESCAPES_REQUIRED` です。

## 理由

Rubyの文字列リテラルでは `"\u{61 62}"` は文字列 `ab` です。
パターンの中で同じ書き方が2つの文字に分かれるのは、`re.c` がOnigmoの前にエスケープを書き換えた結果で、選んだ意味ではありません。
文字列として読めば、量指定子は全体に付き、文字クラスに文字列を書けます。

それでも、いまの意味に頼るパターンとテストがあるかもしれません。
使われていないように見えても、デフォルトで変えると、いま動いているパターンの意味が変わります。
実際に、net-imapのstringprepの表は、`[\u{00ad 034f 1806 2060 feff}\u{180b}-\u{180d}]` のように、文字クラスに文字を並べるのにこの書き方を使います。
否定の文字クラス (`[^\u{05be 05c0 ...}]`) にも使います。
そのため、デフォルトの意味は変えず、文字列として読むかをスイッチで選べるようにします。

名前の付いた文字の列も、複数の文字を書いた `\u{...}` と同じくパターンに書いた1つの文字列です。
そのため、`(*class_sets)` ではなく `(*string_escapes)` のもとで使えるようにします。

文字列のプロパティには `(*class_sets)` も要ります。
`(*class_sets)` のないところでは1文字を先に試すので、絵文字の列の先頭の1文字だけにマッチするためです。

`\q{...}` はJavaScriptの `v` フラグと同じ書き方です。
