---
translation: ../../../en/spec/onigmo_bugs/reference_names_cut_at_signs.md
translation_sha256: 1f46ee469a952986ab6de61d3036af5ca316667668c832dea7dd6e6a452cf59b
---
# 後方参照と条件分岐が、名前を最初の `+` か `-` で切る

## 現在のOnigmo/Rubyの挙動

グループの名前には `+` と `-` を書けます (`(?<dec-octet>x)`、`(?<a+>x)`)。
部分式の呼び出し `\g<...>` もその名前で呼べます。
ところが、後方参照 `\k<...>` と条件分岐 `(?(<...>)...)` は、名前の中の最初の `+` か `-` で名前を切り、そこから後ろをレベルとして読みます。
そのため、定義できて呼び出せる名前が、後方参照と条件分岐では「invalid group name」のエラーになります。
名前の中のエスケープを解釈しないので ([`escapes_in_group_names`](./escapes_in_group_names.md))、符号をエスケープしても指せません。

```ruby
/(?<dec-octet>x)\g<dec-octet>/ =~ "xx"         # => 0
Regexp.new('(?<dec-octet>x)\k<dec-octet>')    # => RegexpError (invalid group name <dec-octet>>)
Regexp.new('(?<a+>x)(?(<a+>)y|z)')            # => RegexpError (invalid group name <a+>)y|z)>)
Regexp.new('(?<a-1>x)\k<a\-1>')               # => RegexpError (undefined name <a\> reference)
```

原因は、名前を読む関数が2つあることです。
定義と呼び出しの名前を読む関数は `+` と `-` を名前の文字として読みますが、後方参照と条件分岐の名前を読む関数 (`regparse.c` の `fetch_name_with_level`) は、`+` か `-` が現れたところで名前を終えます。

## Narakuの挙動

後方参照と条件分岐は、名前の末尾が、エスケープを使わずに書いた `+` か `-` と数字のときだけ、そこをレベルとして読みます。
そうでなければ、`+` と `-` を含めて、全体を名前として読みます。
末尾が `+` か `-` と数字の名前は、符号をエスケープして指します ([参照](../references.md#名前の読み方)、テストケース `ref_names_with_signs`)。

## 理由

定義できて呼び出せる名前を、後方参照と条件分岐だけが指せないのは、名前を読む関数が分かれていることから来る食い違いです。
Narakuでは名前の制限を増やさずに、定義できる名前をどれも後方参照と条件分岐で指せるようにします。
いまエラーになる書き方に意味を与えるだけなので、いま動いているパターンは変わりません。
Rubyの標準ライブラリのuriは、RFC 3986の規則の名前 (`dec-octet`、`IP-literal` など) をグループの名前に使い、`\g` で呼んでいます。

読み方は書かれた文字だけで決め、パターンにある名前を見ません。
`(?<a>x)(?<a-1>y)\k<a-1>` は、いまのRubyでも名前 `a` のレベル -1 で、パターンにある名前で読み方を変えると、この意味が変わるためです。
