---
translation: ../../../en/spec/onigmo_bugs/compat_charset_fixes.md
translation_sha256: 701d4ab41ed7ca79ebfaa40fab533f82a5be54873fdccabf2c5658ad111099f3
---
# Unicodeでないエンコーディングの文字の性質の誤り

## 現在のOnigmo/Rubyの挙動

Unicodeでないエンコーディングの文字の性質に、同じ問いに経路で違う答えを返すものと、明らかな誤りがあります。

```ruby
# Windows-1252で、× (0xD7) が i のもとで ÷ (0xF7) にマッチする
Regexp.new("\xD7".force_encoding("Windows-1252"), Regexp::IGNORECASE) =~ "\xF7".force_encoding("Windows-1252")  # => 0
# Shift_JISの \p{Katakana} が、半角カタカナにマッチしない
Regexp.new('\p{Katakana}'.encode("Windows-31J")) =~ "ｱ".encode("Windows-31J")   # => nil
# Windows-1256は、ISO-8859-6の表を借りていて、0x81 (پ) が制御文字になる
Regexp.new("[[:cntrl:]]".encode("Windows-1256")) =~ "\x81".force_encoding("Windows-1256")  # => 0
```

ほかに、存在しないcase foldingの対 (ISO-8859-16の `€` と `„` など)、Windows-1250などの0x80〜0x9Fの印字できる文字を制御文字にするもの、ISO-8859-7とWindows-1253に語末の `ς` の対がないもの、EUC-JPの0x8FEDE4〜0x8FEDF3を `\p{Han}` とするものがあります。

## Narakuの挙動

互換のcharsetでも、これらは直します ([エンコーディング](../encoding.md#charset))。
一貫して答えていて、Unicodeと違うだけのもの (EUC-JPの `[[:alpha:]]` が `あ` にマッチしないなど) は、互換のcharsetでは保ち、`(*unicode_consistent)` のもとでだけ変えます。

## 理由

同じ問いに経路で違う答えを返すものと、別の符号表を借りたことによる誤りは、誰も望まない挙動です。
