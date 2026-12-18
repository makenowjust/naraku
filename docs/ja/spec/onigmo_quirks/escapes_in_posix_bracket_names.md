---
translation: ../../../en/spec/onigmo_quirks/escapes_in_posix_bracket_names.md
translation_sha256: 3abe3e5db635a40d4e75b5f959476873fb029c530d2d4740b77eaef352de612f
---
# POSIXブラケットの名前の中のエスケープ

## 現在のOnigmo/Rubyの挙動

Onigmoは、POSIXブラケットの名前の中のエスケープを文字として読みません。
名前に `\` を含む `[:...:]` は、知らない名前としてエラーです。

```ruby
Regexp.new('[[:\x61lpha:]]')    # => RegexpError (invalid POSIX bracket type)
Regexp.new('[[:\u0061lpha:]]')  # => RegexpError (invalid POSIX bracket type)
/[[:\x61lpha:]]/                # => SyntaxError (invalid POSIX bracket type)
```

## Narakuの挙動

名前の中のエスケープは、名前の外と同じく文字を表し、その文字が名前に入ります。
`[:\x61lpha:]` は `[:alpha:]` です ([文字クラス](../classes.md#posixブラケット)、テストケース `posix_bracket_escape_in_name`)。

## 理由

グループの名前の中のエスケープを文字として読むこと ([`escapes_in_group_names`](../onigmo_bugs/escapes_in_group_names.md)) とそろえます。
名前の中だけエスケープの意味が変わる理由はありません。
