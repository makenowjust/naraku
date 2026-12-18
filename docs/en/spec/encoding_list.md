---
translation: ../../ja/spec/encoding_list.md
translation_sha256: 455853b615dcbacba9234a7860aa4fafcbb0a15409e3408d7d8a7edadd793fd7
---
# List of encodings

This file lists the encodings that can be used as the encodings of patterns and strings.
[Encodings](./encoding.md) describes the attributes of encodings and the charsets.

## Unicode encodings

The attributes of characters are decided by the Unicode charset ([Charset](./encoding.md#charset)).

| Encoding | ASCII-compatible |
|---|---|
| UTF-8, UTF8-MAC, CESU-8, WTF-8 | Yes |
| UTF-16LE, UTF-16BE, UTF-32LE, UTF-32BE, WTF-16LE, WTF-16BE | No |

UTF8-MAC is the same as UTF-8.
This is because they differ only in the normalization when converting to UTF-8 and when converting from UTF-8, and the character codes have the same meaning.

## Non-Unicode encodings

A non-Unicode encoding has a compat charset and a consistent charset ([Charset](./encoding.md#charset)).
All of them are ASCII-compatible.

| Family | Encodings |
|---|---|
| ASCII | US-ASCII, ASCII-8BIT |
| UTF-8 with the emoji of mobile carriers | UTF8-DoCoMo, UTF8-KDDI, UTF8-SoftBank |
| Japanese | Shift_JIS, Windows-31J, MacJapanese, SJIS-DoCoMo, SJIS-KDDI, SJIS-SoftBank, Shift_JIS-2004, EUC-JP, eucJP-ms, CP51932, EUC-JIS-2004, stateless-ISO-2022-JP, stateless-ISO-2022-JP-KDDI |
| Chinese | GB2312, GB12345, GBK, GB18030, GB1988, Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW |
| Korean | EUC-KR, CP949 |
| Multilingual | Emacs-Mule |
| ISO-8859 | ISO-8859-1, ISO-8859-2, ISO-8859-3, ISO-8859-4, ISO-8859-5, ISO-8859-6, ISO-8859-7, ISO-8859-8, ISO-8859-9, ISO-8859-10, ISO-8859-11, ISO-8859-13, ISO-8859-14, ISO-8859-15, ISO-8859-16 |
| Windows | Windows-1250, Windows-1251, Windows-1252, Windows-1253, Windows-1254, Windows-1255, Windows-1256, Windows-1257, Windows-1258, Windows-874 |
| Other single-byte | KOI8-R, KOI8-U, TIS-620 |
| IBM code pages | IBM437, IBM720, IBM737, IBM775, CP850, IBM852, CP852, IBM855, CP855, IBM857, IBM860, IBM861, IBM862, IBM863, IBM864, IBM865, IBM866, IBM869 |
| Macintosh | macCentEuro, macCroatian, macCyrillic, macGreek, macIceland, macRoman, macRomania, macThai, macTurkish, macUkraine |

UTF8-DoCoMo, UTF8-KDDI and UTF8-SoftBank read bytes in the same way as UTF-8, and have the same character codes as UTF-8.
However, each mobile carrier represents emoji with code points of the Private Use Area (U+E63E of UTF8-DoCoMo is ☀ (U+2600)).
The compat charset is the same as that of UTF-8, and the code points of the Private Use Area are private-use characters (`\p{Co}`).
In the consistent charset, an emoji of the Private Use Area has the attributes of the Unicode emoji to which it is mapped.
This is the same as the consistent charsets of SJIS-DoCoMo, SJIS-KDDI and SJIS-SoftBank.

## Encodings that cannot be used

Dummy encodings (UTF-16, UTF-32, UTF-7, ISO-2022-JP and so on) cannot be used for either patterns or strings.
