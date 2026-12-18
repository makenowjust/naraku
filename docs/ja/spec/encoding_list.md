---
translation: ../../en/spec/encoding_list.md
translation_sha256: f81cdd66986dc65093fc04f73e2237114c6e8741e6ee0b6090e87e615243b8d0
---
# エンコーディングの一覧

このファイルは、パターンと文字列のエンコーディングに使えるエンコーディングを挙げます。
エンコーディングの性質とcharsetは[エンコーディング](./encoding.md)で説明します。

## Unicodeのエンコーディング

文字の性質はUnicodeのcharsetで決まります ([charset](./encoding.md#charset))。

| エンコーディング | ASCII互換 |
|---|---|
| UTF-8、UTF8-MAC、CESU-8、WTF-8 | はい |
| UTF-16LE、UTF-16BE、UTF-32LE、UTF-32BE、WTF-16LE、WTF-16BE | いいえ |

UTF8-MACはUTF-8と同じです。
UTF-8に変換するときとUTF-8から変換するときの正規化が違うだけで、文字のコードは同じ意味だからです。

## Unicodeでないエンコーディング

Unicodeでないエンコーディングは、互換のcharsetと一貫したcharsetを持ちます ([charset](./encoding.md#charset))。
どれもASCII互換です。

| まとまり | エンコーディング |
|---|---|
| ASCII | US-ASCII、ASCII-8BIT |
| 携帯の絵文字のあるUTF-8 | UTF8-DoCoMo、UTF8-KDDI、UTF8-SoftBank |
| 日本語 | Shift_JIS、Windows-31J、MacJapanese、SJIS-DoCoMo、SJIS-KDDI、SJIS-SoftBank、Shift_JIS-2004、EUC-JP、eucJP-ms、CP51932、EUC-JIS-2004、stateless-ISO-2022-JP、stateless-ISO-2022-JP-KDDI |
| 中国語 | GB2312、GB12345、GBK、GB18030、GB1988、Big5、CP950、Big5-HKSCS、CP951、Big5-UAO、EUC-TW |
| 韓国語 | EUC-KR、CP949 |
| 多言語 | Emacs-Mule |
| ISO-8859 | ISO-8859-1、ISO-8859-2、ISO-8859-3、ISO-8859-4、ISO-8859-5、ISO-8859-6、ISO-8859-7、ISO-8859-8、ISO-8859-9、ISO-8859-10、ISO-8859-11、ISO-8859-13、ISO-8859-14、ISO-8859-15、ISO-8859-16 |
| Windows | Windows-1250、Windows-1251、Windows-1252、Windows-1253、Windows-1254、Windows-1255、Windows-1256、Windows-1257、Windows-1258、Windows-874 |
| そのほかの1バイト | KOI8-R、KOI8-U、TIS-620 |
| IBMのコードページ | IBM437、IBM720、IBM737、IBM775、CP850、IBM852、CP852、IBM855、CP855、IBM857、IBM860、IBM861、IBM862、IBM863、IBM864、IBM865、IBM866、IBM869 |
| Macintosh | macCentEuro、macCroatian、macCyrillic、macGreek、macIceland、macRoman、macRomania、macThai、macTurkish、macUkraine |

UTF8-DoCoMo、UTF8-KDDI、UTF8-SoftBankは、バイトの読み方と文字のコードがUTF-8と同じです。
ただし、携帯の会社ごとに、私用領域の符号で絵文字を表します (UTF8-DoCoMoのU+E63Eは、☀ (U+2600) です)。
互換のcharsetはUTF-8と同じで、私用領域の符号は私用の文字 (`\p{Co}`) です。
一貫したcharsetでは、私用領域の絵文字は写した先のUnicodeの絵文字の性質を持ちます。
SJIS-DoCoMo、SJIS-KDDI、SJIS-SoftBankの一貫したcharsetと同じです。

## 使えないエンコーディング

ダミーのエンコーディング (UTF-16、UTF-32、UTF-7、ISO-2022-JPなど) は、パターンにも文字列にも使えません。
