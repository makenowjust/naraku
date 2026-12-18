---
translation: ../../../ja/spec/onigmo_bugs/extend_flag_after_group.md
translation_sha256: 04e160cf3dc82a2263c3095a6b909eaffd7aa544644aec72101cc068b519c781
---
# Even after `(?x)` in a group, `#` starts a comment

## Current Onigmo/Ruby behavior

When `(?x)` is written in a group, the text from `#` to the end of the line disappears as a comment even after the group is closed.
Whitespace is read as characters after the group is closed.

```ruby
/(?:(?x))a#b/.match("a#b")[0]   # => "a"
/(?:(?x))a b/.match("a b")[0]   # => "a b"
```

This is the behavior not of Onigmo but of the preprocessing of Ruby's `re.c` (`unescape_nonascii0`).
When the preprocessing sees `(?x)`, it replaces the comments from `#` with `(?#)` up to the end of the pattern.
Onigmo reads `(?x)` as lasting to the end of the group that encloses it.

## Naraku's behavior

An inline flag lasts to the end of the group that encloses it ([Flags and switches](../flags-and-switches.md#inline-flags), test case `flag_extended`).
After the group is closed, both whitespace and `#` are read as characters.

## Rationale

The range of one flag being different for whitespace and for comments is a discrepancy between the preprocessing and Onigmo.
