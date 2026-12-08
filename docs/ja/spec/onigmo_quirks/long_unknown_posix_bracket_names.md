# 21文字以上の知らない名前のPOSIXブラケット

## 現在のOnigmo/Rubyの挙動

`[:名前:]` の名前が知らない名前のとき、名前が20文字まではエラーですが、21文字以上だとエラーになりません。
`[` を文字として読み、続く `:` や名前の文字を文字クラスのitemとして読みます。
名前が知っている名前 (`alpha` など) で始まるときは、長さによらずエラーです。

```ruby
Regexp.new('[[:foo:]]')                            # => RegexpError (invalid POSIX bracket type)
Regexp.new('[[:abcdefghijklmnopqrst:]]')           # => RegexpError (invalid POSIX bracket type)
Regexp.new('[[:abcdefghijklmnopqrstu:]]') =~ "a]"  # => 0 (警告: character class has '[' without escape)
Regexp.new('[[:alphaabcdefghijklmnopqrstu:]]')     # => RegexpError (invalid POSIX bracket type)
```

`[[:abcdefghijklmnopqrstu:]]` は、`[`、`:`、`a`〜`u` の文字クラスと、それに続く文字の `]` です。

原因は、Onigmoが知らない名前のあとの `:]` を、名前の最初の20文字の中でしか探さないことです (regparse.c の `parse_posix_bracket`)。

## Narakuの挙動

知らない名前は、長さによらずエラー `INVALID_POSIX_CHAR_CLASS_NAME` です ([文字クラス](../classes.md#posixブラケット)、テストケース `posix_bracket_unknown_name`)。

## 理由

名前の長さで読み方が変わる理由はありません。
20文字は、Onigmoが `:]` を探す範囲を限るためのものです。
21文字以上の `[:...:]` を文字の並びのつもりで書くことは考えにくく、書き誤りとみるほうが自然です。
文字の並びにしたいときは、`\[` と書けます。
