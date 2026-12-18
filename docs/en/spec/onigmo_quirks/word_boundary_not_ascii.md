---
translation: ../../../ja/spec/onigmo_quirks/word_boundary_not_ascii.md
translation_sha256: 2e6338e844316c77121dde357f4d64c7d9b4ae8e1e4f9675b6292b908a5aa58a
---
# `\b` by default regards non-ASCII characters as word characters

## Current Onigmo/Ruby behavior

By default, the character type `\w` is only the ASCII characters, but `\b` and `\B` also regard non-ASCII characters as word characters.
Therefore, the boundaries written with `\w` and `\b` do not agree.

```ruby
/\w/ =~ "あ"     # => nil
"あ" =~ /\b/     # => 0
/\bあ/ =~ "xあ"  # => nil (x and あ are both word characters)
```

## Naraku's behavior

This is the same as Onigmo ([Assertions](../assertions.md#word-boundaries), test case `word_boundary`).
Under the flag `a`, `\b` also regards only the ASCII characters as word characters.

## Rationale

The current behavior is kept for compatibility with Ruby.
