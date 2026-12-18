---
translation: ../../../en/spec/onigmo_quirks/unknown_posix_bracket_names_as_characters.md
translation_sha256: c11000c25b53c247ffce9e788f034ed0158ddb43ec35d9d8e48b5eb4b61e4d01
---
# 文字の並びとして読まれる知らない名前のPOSIXブラケット

## 現在のOnigmo/Rubyの挙動

`[:名前:]` の名前が知らない名前のとき、名前が20文字までで `:` を含まなければエラーですが、21文字以上か、`:` を含むとエラーになりません。
`[` を文字として読み、続く `:` や名前の文字を文字クラスのitemとして読みます。
名前が知っている名前 (`alpha` など) で始まるときは、長さや `:` によらずエラーです。

```ruby
Regexp.new('[[:foo:]]')                            # => RegexpError (invalid POSIX bracket type)
Regexp.new('[[:abcdefghijklmnopqrst:]]')           # => RegexpError (invalid POSIX bracket type)
Regexp.new('[[:abcdefghijklmnopqrstu:]]') =~ "a]"  # => 0 (警告: character class has '[' without escape)
Regexp.new('[[:alphaabcdefghijklmnopqrstu:]]')     # => RegexpError (invalid POSIX bracket type)
Regexp.new('[[:a:b:]]') =~ "a]"                    # => 0 (警告: character class has '[' without escape)
Regexp.new('[[:alpha:b:]]')                        # => RegexpError (invalid POSIX bracket type)
```

`[[:abcdefghijklmnopqrstu:]]` は、`[`、`:`、`a`〜`u` の文字クラスと、それに続く文字の `]` です。
`[[:a:b:]]` は、`[`、`:`、`a`、`b` の文字クラスと、それに続く文字の `]` です。

原因は、Onigmoが知らない名前の終わりを、名前の最初の20文字の中の最初の `:` とし、そのすぐあとに `]` があるときだけエラーにすることです (regparse.c の `parse_posix_bracket`)。

## Narakuの挙動

名前は最初の `:]` の前までで、知らない名前は、長さや `:` によらずエラー `INVALID_POSIX_BRACKET_NAME` です ([文字クラス](../classes.md#posixブラケット)、テストケース `posix_bracket_unknown_name`)。

## 理由

名前の長さや `:` で読み方が変わる理由はありません。
20文字は、Onigmoが `:]` を探す範囲を限るためのものです。
`:]` で閉じた `[:...:]` を文字の並びのつもりで書くことは考えにくく、書き誤りとみるほうが自然です。
文字の並びにしたいときは、`\[` と書けます。
