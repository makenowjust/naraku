---
translation: ../../../ja/spec/onigmo_bugs/compat_charset_fixes.md
translation_sha256: 19234f05b8502c5d1f030deb7058afe19831eaaf135f0099a3a17d133fa7ebed
---
# Errors in the attributes of the characters of non-Unicode encodings

## Current Onigmo/Ruby behavior

Among the attributes of the characters of non-Unicode encodings, some return different answers to the same question depending on the path, and some are obvious errors.

```ruby
# In Windows-1252, × (0xD7) matches ÷ (0xF7) under i
Regexp.new("\xD7".force_encoding("Windows-1252"), Regexp::IGNORECASE) =~ "\xF7".force_encoding("Windows-1252")  # => 0
# \p{Katakana} of Shift_JIS does not match halfwidth katakana
Regexp.new('\p{Katakana}'.encode("Windows-31J")) =~ "ｱ".encode("Windows-31J")   # => nil
# Windows-1256 borrows the table of ISO-8859-6, and 0x81 (پ) is a control character
Regexp.new("[[:cntrl:]]".encode("Windows-1256")) =~ "\x81".force_encoding("Windows-1256")  # => 0
```

There are also case folding pairs that do not exist (such as `€` and `„` of ISO-8859-16), ones that make the printable characters of 0x80 to 0x9F control characters in Windows-1250 and others, ones in which ISO-8859-7 and Windows-1253 lack the pair of the word-final `ς`, and one that takes 0x8FEDE4 to 0x8FEDF3 of EUC-JP as `\p{Han}`.

## Naraku's behavior

These are corrected even in the compat charset ([Encodings](../encoding.md#charset)).
The ones that answer consistently and only differ from Unicode (such as `[[:alpha:]]` of EUC-JP not matching `あ`) are kept in the compat charset and are changed only under `(*unicode_consistent)`.

## Rationale

Returning different answers to the same question depending on the path, and errors from borrowing a different code table, are behavior that no one wants.
