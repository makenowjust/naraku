# Mapping tables

The mapping tables of coded character sets that the compat charsets use as
correct data (`tools/compat_rules.rb`). They are taken from their original
sources outside Ruby, so that Naraku does not depend on Ruby's data.

| File | Source | Retrieved | SHA-256 |
|---|---|---|---|
| `JIS0208.TXT` | https://www.unicode.org/Public/MAPPINGS/OBSOLETE/EASTASIA/JIS/JIS0208.TXT | 2026-11-25T19:34Z | `1c571870457f19c97720631fa83ee491549a96ba1436da1296786a67d8632e87` |
| `JIS0201.TXT` | https://www.unicode.org/Public/MAPPINGS/OBSOLETE/EASTASIA/JIS/JIS0201.TXT | 2026-11-25T19:34Z | `3f26a4c8c083cb6303dcdfcac2b73e8119c1cc1a7da1736fc7435f6efbd037de` |
| `8859-1.TXT` | https://www.unicode.org/Public/MAPPINGS/ISO8859/8859-1.TXT | 2026-11-25T19:34Z | `2a06a462bf74ae65a77b700f235ac05156ac20f4aaefe39f09cc20d50628bb5e` |
| `JIS0212.TXT` | https://www.unicode.org/Public/MAPPINGS/OBSOLETE/EASTASIA/JIS/JIS0212.TXT | 2026-11-26T02:49Z | `477820bb3055bbcc90880d788cd95607d221dc94457bae249231adecf13c12e6` |
| `CP932.TXT` | https://www.unicode.org/Public/MAPPINGS/VENDORS/MICSFT/WINDOWS/CP932.TXT | 2026-11-26T02:49Z | `c9bc0b0cd42e0fbcb82a09635bb5abed86afbdd4abc9e76fa5716638217cb59f` |
| `euc-jis-2004-std.txt` | https://x0213.org/codetable/euc-jis-2004-std.txt | 2026-11-26T02:49Z | `efcf5545f25abc359796ecebededdfb13b44d3cfe4f9c82aa42e3b9aae80c281` |
| `sjis-0213-2004-std.txt` | https://x0213.org/codetable/sjis-0213-2004-std.txt | 2026-11-26T02:49Z | `0def02d3e7a05b126318338a4b71cf30d281816ef6b340c74bd3e906df1ee21a` |

The files of unicode.org are © Unicode, Inc. See the terms of use noted in each
file (https://www.unicode.org/terms_of_use.html). The files of x0213.org are
distributed under the terms noted in each file.

The names of the original tables do not match the names of Ruby's encodings
(e.g. WHATWG's `shift_jis` is Windows-31J). The tables for each Ruby encoding:

| Ruby encoding | Compat charset | Tables |
|---|---|---|
| US-ASCII, ASCII-8BIT | `ascii` | none (ASCII: U+0000..U+007F) |
| ISO-8859-1 | `iso_8859_1` | `8859-1.TXT` |
| Windows-31J | `windows_31j` | `CP932.TXT` (its lines without a mapping, such as the lead bytes, are not entries), and the user-defined area 0xF040..0xF9FC mapped to U+E000..U+E757 in order (windows-31j-user-defined-area-to-private-use, as Ruby's converter and Microsoft's) |
| EUC-JP | `euc_jp` | ASCII for 0x00..0x7F, the katakana part of `JIS0201.TXT` after 0x8E (SS2), `JIS0208.TXT` (its second column is the JIS code; the EUC code is it with 0x8080) for the double-byte characters, and `JIS0212.TXT` after 0x8F (SS3) for the triple-byte ones, with the alignments euc-jp-* |
| Shift_JIS (the JIS flavor: 0x8160 is U+301C) | `shift_jis` | ASCII for 0x00..0x7F, the katakana part of `JIS0201.TXT` for 0xA1..0xDF, `JIS0208.TXT` (its first column is the Shift_JIS code) for the double-byte characters, and the alignments shift-jis-0x815c-em-dash and shift-jis-0x815f-fullwidth-reverse-solidus |

- `JIS0201.TXT`: only the katakana part (0xA1..0xDF) is used. Its Roman part
  maps 0x5C to YEN SIGN and 0x7E to OVERLINE, but in Naraku 0x00..0x7F are
  always ASCII in every charset (sources-for-encodings-without-converters), as Ruby's encodings treat them.
- Double-byte codes of the Shift_JIS structure that `JIS0208.TXT` does not map
  are valid characters without a Unicode mapping.

Where the original tables and Ruby's converters disagree, Naraku follows Ruby's
converter by the alignments in `tools/compat_rules.rb` (`CONVERTER_ALIGNMENTS`),
each with its source in Ruby's conversion tables:

| Id | Code | Original table | Ruby's converter |
|---|---|---|---|
| shift-jis-0x815c-em-dash | Shift_JIS 0x815C | U+2015 HORIZONTAL BAR | U+2014 EM DASH |
| shift-jis-0x815f-fullwidth-reverse-solidus | Shift_JIS 0x815F | U+005C REVERSE SOLIDUS | U+FF3C FULLWIDTH REVERSE SOLIDUS |
