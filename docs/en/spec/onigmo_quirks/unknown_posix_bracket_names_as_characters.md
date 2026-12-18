---
translation: ../../../ja/spec/onigmo_quirks/unknown_posix_bracket_names_as_characters.md
translation_sha256: 4c5022d16fde3172b7ddcad57008a72005b7c380ed93febbf1343dceefcf63d7
---
# POSIX brackets with unknown names read as runs of characters

## Current Onigmo/Ruby behavior

When the name of `[:name:]` is an unknown name, it is an error if the name has up to 20 characters and does not contain `:`, but it is not an error if the name has 21 or more characters or contains `:`.
The `[` is read as a character, and the `:` and the characters of the name that follow are read as items of the character class.
When the name begins with a known name (such as `alpha`), it is an error regardless of the length and `:`.

```ruby
Regexp.new('[[:foo:]]')                            # => RegexpError (invalid POSIX bracket type)
Regexp.new('[[:abcdefghijklmnopqrst:]]')           # => RegexpError (invalid POSIX bracket type)
Regexp.new('[[:abcdefghijklmnopqrstu:]]') =~ "a]"  # => 0 (warning: character class has '[' without escape)
Regexp.new('[[:alphaabcdefghijklmnopqrstu:]]')     # => RegexpError (invalid POSIX bracket type)
Regexp.new('[[:a:b:]]') =~ "a]"                    # => 0 (warning: character class has '[' without escape)
Regexp.new('[[:alpha:b:]]')                        # => RegexpError (invalid POSIX bracket type)
```

`[[:abcdefghijklmnopqrstu:]]` is the character class of `[`, `:` and `a` to `u`, followed by the character `]`.
`[[:a:b:]]` is the character class of `[`, `:`, `a` and `b`, followed by the character `]`.

The cause is that Onigmo takes the end of an unknown name to be the first `:` in the first 20 characters of the name, and makes it an error only when `]` comes right after it (`parse_posix_bracket` of regparse.c).

## Naraku's behavior

The name is up to just before the first `:]`, and an unknown name is error `INVALID_POSIX_BRACKET_NAME` regardless of the length and `:` ([Character classes](../classes.md#posix-brackets), test case `posix_bracket_unknown_name`).

## Rationale

There is no reason for the way of reading to change with the length of the name or with `:`.
The 20 characters are for limiting the range in which Onigmo looks for `:]`.
Writing a `[:...:]` closed by `:]` intending a run of characters is hard to imagine, and it is more natural to see it as a mistake.
When a run of characters is wanted, `\[` can be written.
