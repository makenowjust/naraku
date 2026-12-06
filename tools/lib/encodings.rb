# frozen_string_literal: true

# The charsets and the encodings of Naraku: the tables that the generators
# (rakelib/generate.rake) generate the sources from.
#
# Each encoding is a source of its own (`src/encoding/generated/encoding_NAME.c`),
# and so is each of its charsets and its case mapping of strings
# (`src/encoding/charset/generated/`), so that a host can build each encoding
# apart from the others (e.g. in a library loaded on demand) and a static link
# takes only the encodings it refers to. `sources.mk` lists the sources of each
# encoding and the common ones. A pointer of the data of a source to the data
# of a source that may be in another library is passed at load time under
# NARAKU_SHARED_DATA_IMPORTED (`imported_pointers`).
#
# The encodings for prism (`PRISM_ENCODINGS`, at the end) are apart from the
# encodings: prism compiles the sources of `prism_sources` (listed in
# prism_sources.mk), without the charsets.

# Compat charsets (the default charsets of the non-Unicode encodings,
# compatible with Onigmo): name => [C symbol, scheme]. They are made from the
# correct data (the UCD and `data/mappings`) and the quirks of Onigmo
# kept for compatibility (`tools/lib/compat_rules.rb`).
COMPAT_CHARSETS = {
  'ascii' => %w[ink_charset_ascii NK_SCHEME_US_ASCII],
  'iso_8859_1' => %w[ink_charset_iso_8859_1_compat NK_SCHEME_SINGLE_BYTE],
  'shift_jis' => %w[ink_charset_shift_jis_compat NK_SCHEME_SHIFT_JIS],
  'euc_jp' => %w[ink_charset_euc_jp_compat NK_SCHEME_EUC_JP],
  'windows_31j' => %w[ink_charset_windows_31j_compat NK_SCHEME_SHIFT_JIS],
  # ---- Korean (EUC-KR, CP949): tools/lib/compat/korean.rb
  'euc_kr' => %w[ink_charset_euc_kr_compat NK_SCHEME_EUC_KR],
  'cp949' => %w[ink_charset_cp949_compat NK_SCHEME_CP949],

  # ---- Simplified Chinese (GB2312, GB12345, GBK, GB18030): tools/lib/compat/simplified_chinese.rb
  'gb2312' => %w[ink_charset_gb2312_compat NK_SCHEME_EUC_KR],
  'gb12345' => %w[ink_charset_gb12345_compat NK_SCHEME_EUC_KR],
  'gbk' => %w[ink_charset_gbk_compat NK_SCHEME_GBK],
  'gb18030' => %w[ink_charset_gb18030_compat NK_SCHEME_GB18030],

  # ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW): tools/lib/compat/traditional_chinese.rb
  'big5' => %w[ink_charset_big5_compat NK_SCHEME_BIG5],
  'big5_hkscs' => %w[ink_charset_big5_hkscs_compat NK_SCHEME_BIG5_HKSCS],
  'big5_uao' => %w[ink_charset_big5_uao_compat NK_SCHEME_BIG5_UAO],
  'euc_tw' => %w[ink_charset_euc_tw_compat NK_SCHEME_EUC_TW],

  # ---- Special (MacJapanese, Emacs-Mule): tools/lib/compat/special.rb
  'emacs_mule' => %w[ink_charset_emacs_mule_compat NK_SCHEME_EMACS_MULE],

  # ---- Single-byte (the remaining single-byte encodings): tools/lib/compat/single_byte.rb

  'iso_8859_2' => %w[ink_charset_iso_8859_2_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_3' => %w[ink_charset_iso_8859_3_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_4' => %w[ink_charset_iso_8859_4_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_5' => %w[ink_charset_iso_8859_5_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_6' => %w[ink_charset_iso_8859_6_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_7' => %w[ink_charset_iso_8859_7_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_8' => %w[ink_charset_iso_8859_8_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_9' => %w[ink_charset_iso_8859_9_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_10' => %w[ink_charset_iso_8859_10_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_11' => %w[ink_charset_iso_8859_11_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_13' => %w[ink_charset_iso_8859_13_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_14' => %w[ink_charset_iso_8859_14_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_15' => %w[ink_charset_iso_8859_15_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_16' => %w[ink_charset_iso_8859_16_compat NK_SCHEME_SINGLE_BYTE],
  'koi8_r' => %w[ink_charset_koi8_r_compat NK_SCHEME_SINGLE_BYTE],
  'koi8_u' => %w[ink_charset_koi8_u_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1250' => %w[ink_charset_windows_1250_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1251' => %w[ink_charset_windows_1251_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1252' => %w[ink_charset_windows_1252_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1253' => %w[ink_charset_windows_1253_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1254' => %w[ink_charset_windows_1254_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1255' => %w[ink_charset_windows_1255_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1256' => %w[ink_charset_windows_1256_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1257' => %w[ink_charset_windows_1257_compat NK_SCHEME_SINGLE_BYTE],
  'windows_874' => %w[ink_charset_windows_874_compat NK_SCHEME_SINGLE_BYTE],
}.freeze

# Consistent charsets of non-Unicode encodings (used under `(*unicode_consistent)`):
# name => [C symbol, scheme]. They are the table from codes to Unicode of the
# correct data and the case folding restricted to the charset.
CONSISTENT_CHARSETS = {
  'iso_8859_1' => %w[ink_charset_iso_8859_1_consistent NK_SCHEME_SINGLE_BYTE],
  'shift_jis' => %w[ink_charset_shift_jis_consistent NK_SCHEME_SHIFT_JIS],
  'euc_jp' => %w[ink_charset_euc_jp_consistent NK_SCHEME_EUC_JP],
  'windows_31j' => %w[ink_charset_windows_31j_consistent NK_SCHEME_SHIFT_JIS],
  'sjis_docomo' => %w[ink_charset_sjis_docomo_consistent NK_SCHEME_SHIFT_JIS],
  'sjis_kddi' => %w[ink_charset_sjis_kddi_consistent NK_SCHEME_SHIFT_JIS],
  'sjis_softbank' => %w[ink_charset_sjis_softbank_consistent NK_SCHEME_SHIFT_JIS],
  'utf8_docomo' => %w[ink_charset_utf8_docomo_consistent NK_SCHEME_UTF_8],
  'utf8_kddi' => %w[ink_charset_utf8_kddi_consistent NK_SCHEME_UTF_8],
  'utf8_softbank' => %w[ink_charset_utf8_softbank_consistent NK_SCHEME_UTF_8],
  'cp51932' => %w[ink_charset_cp51932_consistent NK_SCHEME_EUC_JP],
  'eucjp_ms' => %w[ink_charset_eucjp_ms_consistent NK_SCHEME_EUC_JP],
  'euc_jis_2004' => %w[ink_charset_euc_jis_2004_consistent NK_SCHEME_EUC_JP],
  'shift_jis_2004' => %w[ink_charset_shift_jis_2004_consistent NK_SCHEME_SHIFT_JIS],
  # ---- Korean (EUC-KR, CP949): tools/lib/compat/korean.rb
  'euc_kr' => %w[ink_charset_euc_kr_consistent NK_SCHEME_EUC_KR],
  'cp949' => %w[ink_charset_cp949_consistent NK_SCHEME_CP949],

  # ---- Simplified Chinese (GB2312, GB12345, GBK, GB18030): tools/lib/compat/simplified_chinese.rb
  'gb2312' => %w[ink_charset_gb2312_consistent NK_SCHEME_EUC_KR],
  'gb12345' => %w[ink_charset_gb12345_consistent NK_SCHEME_EUC_KR],
  'gbk' => %w[ink_charset_gbk_consistent NK_SCHEME_GBK],
  'gb18030_2022' => %w[ink_charset_gb18030_consistent NK_SCHEME_GB18030],

  # ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW): tools/lib/compat/traditional_chinese.rb
  'big5' => %w[ink_charset_big5_consistent NK_SCHEME_BIG5],
  'cp950' => %w[ink_charset_cp950_consistent NK_SCHEME_BIG5],
  'big5_hkscs' => %w[ink_charset_big5_hkscs_consistent NK_SCHEME_BIG5_HKSCS],
  'cp951' => %w[ink_charset_cp951_consistent NK_SCHEME_BIG5_HKSCS],
  'big5_uao' => %w[ink_charset_big5_uao_consistent NK_SCHEME_BIG5_UAO],
  'euc_tw' => %w[ink_charset_euc_tw_consistent NK_SCHEME_EUC_TW],

  # ---- Special (MacJapanese, Emacs-Mule): tools/lib/compat/special.rb
  'mac_japanese' => %w[ink_charset_mac_japanese_consistent NK_SCHEME_SHIFT_JIS],
  'emacs_mule' => %w[ink_charset_emacs_mule_consistent NK_SCHEME_EMACS_MULE],
  'stateless_iso_2022_jp' => %w[ink_charset_stateless_iso_2022_jp_consistent NK_SCHEME_EMACS_MULE],
  'stateless_iso_2022_jp_kddi' => %w[ink_charset_stateless_iso_2022_jp_kddi_consistent NK_SCHEME_EMACS_MULE],

  # ---- Single-byte (the remaining single-byte encodings): tools/lib/compat/single_byte.rb

  'iso_8859_2' => %w[ink_charset_iso_8859_2_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_3' => %w[ink_charset_iso_8859_3_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_4' => %w[ink_charset_iso_8859_4_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_5' => %w[ink_charset_iso_8859_5_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_6' => %w[ink_charset_iso_8859_6_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_7' => %w[ink_charset_iso_8859_7_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_8' => %w[ink_charset_iso_8859_8_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_9' => %w[ink_charset_iso_8859_9_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_10' => %w[ink_charset_iso_8859_10_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_11' => %w[ink_charset_iso_8859_11_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_13' => %w[ink_charset_iso_8859_13_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_14' => %w[ink_charset_iso_8859_14_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_15' => %w[ink_charset_iso_8859_15_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_16' => %w[ink_charset_iso_8859_16_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1250' => %w[ink_charset_windows_1250_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1251' => %w[ink_charset_windows_1251_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1252' => %w[ink_charset_windows_1252_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1253' => %w[ink_charset_windows_1253_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1254' => %w[ink_charset_windows_1254_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1255' => %w[ink_charset_windows_1255_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1256' => %w[ink_charset_windows_1256_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1257' => %w[ink_charset_windows_1257_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1258' => %w[ink_charset_windows_1258_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_874' => %w[ink_charset_windows_874_consistent NK_SCHEME_SINGLE_BYTE],
  'koi8_r' => %w[ink_charset_koi8_r_consistent NK_SCHEME_SINGLE_BYTE],
  'koi8_u' => %w[ink_charset_koi8_u_consistent NK_SCHEME_SINGLE_BYTE],
  'tis_620' => %w[ink_charset_tis_620_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm437' => %w[ink_charset_ibm437_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm720' => %w[ink_charset_ibm720_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm737' => %w[ink_charset_ibm737_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm775' => %w[ink_charset_ibm775_consistent NK_SCHEME_SINGLE_BYTE],
  'cp850' => %w[ink_charset_cp850_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm852' => %w[ink_charset_ibm852_consistent NK_SCHEME_SINGLE_BYTE],
  'cp852' => %w[ink_charset_cp852_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm855' => %w[ink_charset_ibm855_consistent NK_SCHEME_SINGLE_BYTE],
  'cp855' => %w[ink_charset_cp855_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm857' => %w[ink_charset_ibm857_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm860' => %w[ink_charset_ibm860_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm861' => %w[ink_charset_ibm861_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm862' => %w[ink_charset_ibm862_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm863' => %w[ink_charset_ibm863_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm864' => %w[ink_charset_ibm864_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm865' => %w[ink_charset_ibm865_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm866' => %w[ink_charset_ibm866_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm869' => %w[ink_charset_ibm869_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_cent_euro' => %w[ink_charset_mac_cent_euro_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_croatian' => %w[ink_charset_mac_croatian_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_cyrillic' => %w[ink_charset_mac_cyrillic_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_greek' => %w[ink_charset_mac_greek_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_iceland' => %w[ink_charset_mac_iceland_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_roman' => %w[ink_charset_mac_roman_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_romania' => %w[ink_charset_mac_romania_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_thai' => %w[ink_charset_mac_thai_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_turkish' => %w[ink_charset_mac_turkish_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_ukraine' => %w[ink_charset_mac_ukraine_consistent NK_SCHEME_SINGLE_BYTE],
  'gb1988' => %w[ink_charset_gb1988_consistent NK_SCHEME_SINGLE_BYTE],
}.freeze

# The charsets in the common sources (not of an encoding): the Unicode
# charsets (`src/encoding/charset/unicode_ctype.c`), and the compat charset of
# ASCII with its case mapping of strings, which the operations of every
# encoding use (the case folding with `NK_CASE_FOLD_LOCALE_ASCII`).
COMMON_CHARSETS = %w[ink_charset_unicode ink_charset_unicode_ascii ink_charset_ascii].freeze

# The encodings (`nk_encoding_NAME`, include/naraku/encoding.h): NAME => [the
# name in Ruby, scheme, compat charset, consistent charset, the compat charset
# whose case mapping of strings it has (`-`: none; the charsets that map
# through Unicode)]. The charsets are their symbols without `ink_charset_`.
#
# A replica in Ruby has the compat charset (and the case mapping of strings) of
# the encoding it replicates, as Onigmo, and its own consistent charset.
ENCODINGS = {
  # The consistent charset of US-ASCII and ASCII-8BIT is the Unicode charset
  # limited to 0x00..0x7F (the bytes 0x80..0xFF of ASCII-8BIT are Cn).
  'ascii_8bit' => %w[ASCII-8BIT NK_SCHEME_SINGLE_BYTE ascii unicode_ascii ascii],
  'us_ascii' => %w[US-ASCII NK_SCHEME_US_ASCII ascii unicode_ascii ascii],
  'utf_8' => %w[UTF-8 NK_SCHEME_UTF_8 unicode unicode -],
  'iso_8859_1' => %w[ISO-8859-1 NK_SCHEME_SINGLE_BYTE iso_8859_1_compat iso_8859_1_consistent iso_8859_1_compat],
  'shift_jis' => %w[Shift_JIS NK_SCHEME_SHIFT_JIS shift_jis_compat shift_jis_consistent shift_jis_compat],
  'euc_jp' => %w[EUC-JP NK_SCHEME_EUC_JP euc_jp_compat euc_jp_consistent euc_jp_compat],
  'windows_31j' => %w[Windows-31J NK_SCHEME_SHIFT_JIS windows_31j_compat windows_31j_consistent windows_31j_compat],
  # The replicas of Windows-31J in Ruby (the Shift_JIS of the Japanese mobile
  # carriers): their own consistent charsets with their emoji.
  'sjis_docomo' => %w[SJIS-DoCoMo NK_SCHEME_SHIFT_JIS windows_31j_compat sjis_docomo_consistent windows_31j_compat],
  'sjis_kddi' => %w[SJIS-KDDI NK_SCHEME_SHIFT_JIS windows_31j_compat sjis_kddi_consistent windows_31j_compat],
  'sjis_softbank' => %w[SJIS-SoftBank NK_SCHEME_SHIFT_JIS windows_31j_compat sjis_softbank_consistent windows_31j_compat],
  # The replicas of EUC-JP in Ruby.
  'cp51932' => %w[CP51932 NK_SCHEME_EUC_JP euc_jp_compat cp51932_consistent euc_jp_compat],
  'eucjp_ms' => %w[eucJP-ms NK_SCHEME_EUC_JP euc_jp_compat eucjp_ms_consistent euc_jp_compat],
  'euc_jis_2004' => %w[EUC-JIS-2004 NK_SCHEME_EUC_JP euc_jp_compat euc_jis_2004_consistent euc_jp_compat],
  # Shift_JIS-2004 (the Shift_JIS scheme with JIS X 0201 katakana and JIS X 0213
  # planes 1 and 2, sharing the charset components of EUC-JIS-2004, so that the
  # characters of JIS X 0213 have an encoding of the Shift_JIS form) is not in
  # Ruby: it has no Onigmo behavior to keep, so its compat charset is the
  # consistent one.
  'shift_jis_2004' => %w[Shift_JIS-2004 NK_SCHEME_SHIFT_JIS shift_jis_2004_consistent shift_jis_2004_consistent -],
  'utf_16le' => %w[UTF-16LE NK_SCHEME_UTF_16LE unicode unicode -],
  'utf_16be' => %w[UTF-16BE NK_SCHEME_UTF_16BE unicode unicode -],
  'utf_32le' => %w[UTF-32LE NK_SCHEME_UTF_32LE unicode unicode -],
  'utf_32be' => %w[UTF-32BE NK_SCHEME_UTF_32BE unicode unicode -],
  'cesu_8' => %w[CESU-8 NK_SCHEME_CESU_8 unicode unicode -],
  'wtf_8' => %w[WTF-8 NK_SCHEME_WTF_8 unicode unicode -],
  'wtf_16le' => %w[WTF-16LE NK_SCHEME_WTF_16LE unicode unicode -],
  'wtf_16be' => %w[WTF-16BE NK_SCHEME_WTF_16BE unicode unicode -],
  # UTF8-MAC (a replica of UTF-8 in Ruby, which differs only in the conversion
  # from and to UTF-8: NFD and NFC) is UTF-8.
  'utf8_mac' => %w[UTF8-MAC NK_SCHEME_UTF_8 unicode unicode -],
  # The UTF-8 of the Japanese mobile carriers (replicas of UTF-8 in Ruby): the
  # compat charset of UTF-8 (the private use characters of the emoji are Co),
  # and their own consistent charsets, which map the private use characters of
  # their emoji as the consistent charsets of their Shift_JIS.
  'utf8_docomo' => %w[UTF8-DoCoMo NK_SCHEME_UTF_8 unicode utf8_docomo_consistent -],
  'utf8_kddi' => %w[UTF8-KDDI NK_SCHEME_UTF_8 unicode utf8_kddi_consistent -],
  'utf8_softbank' => %w[UTF8-SoftBank NK_SCHEME_UTF_8 unicode utf8_softbank_consistent -],

  # ---- Korean (EUC-KR, CP949)
  # EUC-KR: KS X 1001 in the EUC form (KSX1001.TXT, with the alignments
  # euc-kr-0xa2e6-euro-sign and euc-kr-0xa2e7-registered-sign).
  'euc_kr' => %w[EUC-KR NK_SCHEME_EUC_KR euc_kr_compat euc_kr_consistent euc_kr_compat],
  # CP949 (Unified Hangul Code): Microsoft's CP949.TXT. The single byte 0x80 is
  # a valid character without a Unicode mapping.
  'cp949' => %w[CP949 NK_SCHEME_CP949 cp949_compat cp949_consistent cp949_compat],

  # ---- Simplified Chinese (GB2312, GB12345, GBK, GB18030)
  # GB2312 (EUC-CN) and GB12345: replicas of EUC-KR in Ruby (the EUC-KR
  # scheme, and the compat charset of the CJK quirk on it); their consistent
  # charsets are from GB2312.TXT and GB12345.TXT.
  'gb2312' => %w[GB2312 NK_SCHEME_EUC_KR gb2312_compat gb2312_consistent gb2312_compat],
  'gb12345' => %w[GB12345 NK_SCHEME_EUC_KR gb12345_compat gb12345_consistent gb12345_compat],
  # GBK (CP936): CP936.TXT, separate from GB18030 (as Ruby's GBK converter).
  'gbk' => %w[GBK NK_SCHEME_GBK gbk_compat gbk_consistent gbk_compat],
  # GB18030: GB 18030-2022 with the UTC recommendation L2/23-003; the
  # four-byte codes by the linear ranges.
  'gb18030' => %w[GB18030 NK_SCHEME_GB18030 gb18030_compat gb18030_consistent gb18030_compat],

  # ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW)
  'big5' => %w[Big5 NK_SCHEME_BIG5 big5_compat big5_consistent big5_compat],
  # CP950 (a replica of Big5 in Ruby): its own consistent charset (Microsoft's CP950).
  'cp950' => %w[CP950 NK_SCHEME_BIG5 big5_compat cp950_consistent big5_compat],
  'big5_hkscs' => %w[Big5-HKSCS NK_SCHEME_BIG5_HKSCS big5_hkscs_compat big5_hkscs_consistent big5_hkscs_compat],
  # CP951 (a replica of Big5-HKSCS in Ruby): its own consistent charset (CP950
  # with the characters of HKSCS-2001 that ISO/IEC 10646-1:2000 has).
  'cp951' => %w[CP951 NK_SCHEME_BIG5_HKSCS big5_hkscs_compat cp951_consistent big5_hkscs_compat],
  'big5_uao' => %w[Big5-UAO NK_SCHEME_BIG5_UAO big5_uao_compat big5_uao_consistent big5_uao_compat],
  'euc_tw' => %w[EUC-TW NK_SCHEME_EUC_TW euc_tw_compat euc_tw_consistent euc_tw_compat],

  # ---- Special (MacJapanese, Emacs-Mule)
  # MacJapanese (a replica of Shift_JIS in Ruby): its own consistent charset
  # from Apple's JAPANESE.TXT (MacJapanese has no converter in Ruby;
  # tools/lib/compat/special.rb).
  'mac_japanese' => %w[MacJapanese NK_SCHEME_SHIFT_JIS shift_jis_compat mac_japanese_consistent shift_jis_compat],
  # Emacs-Mule: the compat charset (emacs-mule-multibyte-word-graph-print-only),
  # and the consistent charset of the slots of its leading codes, filled with
  # the charset components of the other encodings (Emacs-Mule has no mapping
  # table of its own: a leading code tells the character set of the bytes after it).
  'emacs_mule' => %w[Emacs-Mule NK_SCHEME_EMACS_MULE emacs_mule_compat emacs_mule_consistent emacs_mule_compat],
  # stateless-ISO-2022-JP (a replica of Emacs-Mule in Ruby): its own consistent
  # charset (ASCII and JIS X 0208, as Ruby's converters).
  'stateless_iso_2022_jp' => %w[
    stateless-ISO-2022-JP NK_SCHEME_EMACS_MULE emacs_mule_compat stateless_iso_2022_jp_consistent emacs_mule_compat
  ],
  # stateless-ISO-2022-JP-KDDI (a replica of stateless-ISO-2022-JP in Ruby): its
  # own consistent charset (SJIS-KDDI in the JIS form, with the emoji of KDDI at
  # the JIS rows 85..91 by KDDI's list).
  'stateless_iso_2022_jp_kddi' => %w[
    stateless-ISO-2022-JP-KDDI NK_SCHEME_EMACS_MULE emacs_mule_compat stateless_iso_2022_jp_kddi_consistent emacs_mule_compat
  ],

  # ---- Single-byte (the remaining single-byte encodings)
  # - The encodings with Onigmo's own tables (ISO-8859-*, Windows-125*, KOI8-*)
  #   have their compat charsets (tools/lib/compat/single_byte.rb).
  #   Windows-1255, Windows-1256 and Windows-874 have their own ones too (in
  #   Ruby they borrow the tables of ISO-8859-8, ISO-8859-6 and ISO-8859-11,
  #   which disagree with their characters), and TIS-620 has the one of
  #   ISO-8859-11 (a replica in Ruby).
  # - The replicas of ASCII-8BIT in Ruby (IBM*, CP85*, mac*, Windows-1258,
  #   GB1988) have the compat charset of ASCII-8BIT (no property above 0x7F, as
  #   in Ruby).
  # - Every encoding has its consistent charset from its original table.
  **{
    'iso_8859_2' => 'ISO-8859-2', 'iso_8859_3' => 'ISO-8859-3', 'iso_8859_4' => 'ISO-8859-4',
    'iso_8859_5' => 'ISO-8859-5', 'iso_8859_6' => 'ISO-8859-6', 'iso_8859_7' => 'ISO-8859-7',
    'iso_8859_8' => 'ISO-8859-8', 'iso_8859_9' => 'ISO-8859-9', 'iso_8859_10' => 'ISO-8859-10',
    'iso_8859_11' => 'ISO-8859-11', 'iso_8859_13' => 'ISO-8859-13', 'iso_8859_14' => 'ISO-8859-14',
    'iso_8859_15' => 'ISO-8859-15', 'iso_8859_16' => 'ISO-8859-16', 'windows_1250' => 'Windows-1250',
    'windows_1251' => 'Windows-1251', 'windows_1252' => 'Windows-1252', 'windows_1253' => 'Windows-1253',
    'windows_1254' => 'Windows-1254', 'windows_1255' => 'Windows-1255', 'windows_1256' => 'Windows-1256',
    'windows_1257' => 'Windows-1257', 'windows_1258' => 'Windows-1258', 'windows_874' => 'Windows-874',
    'koi8_r' => 'KOI8-R', 'koi8_u' => 'KOI8-U', 'tis_620' => 'TIS-620', 'ibm437' => 'IBM437',
    'ibm720' => 'IBM720', 'ibm737' => 'IBM737', 'ibm775' => 'IBM775', 'cp850' => 'CP850', 'ibm852' => 'IBM852',
    'cp852' => 'CP852', 'ibm855' => 'IBM855', 'cp855' => 'CP855', 'ibm857' => 'IBM857', 'ibm860' => 'IBM860',
    'ibm861' => 'IBM861', 'ibm862' => 'IBM862', 'ibm863' => 'IBM863', 'ibm864' => 'IBM864', 'ibm865' => 'IBM865',
    'ibm866' => 'IBM866', 'ibm869' => 'IBM869', 'mac_cent_euro' => 'macCentEuro', 'mac_croatian' => 'macCroatian',
    'mac_cyrillic' => 'macCyrillic', 'mac_greek' => 'macGreek', 'mac_iceland' => 'macIceland',
    'mac_roman' => 'macRoman', 'mac_romania' => 'macRomania', 'mac_thai' => 'macThai',
    'mac_turkish' => 'macTurkish', 'mac_ukraine' => 'macUkraine', 'gb1988' => 'GB1988'
  }.to_h do |name, ruby_name|
    compat = { 'tis_620' => 'iso_8859_11_compat' }.fetch(name) do
      COMPAT_CHARSETS.key?(name) ? "#{name}_compat" : 'ascii'
    end
    [name, [ruby_name, 'NK_SCHEME_SINGLE_BYTE', compat, "#{name}_consistent", compat]]
  end,
}.freeze

# The path of the generated file `file` (e.g. `charset_ascii.c`) of the
# directory `dir` (e.g. `src/encoding/charset`), in its subdirectory
# `generated`: every generated file of src/ is named by it (the rules of
# rakelib/generate.rake, the sources below, and the lists of sources.mk and
# prism_sources.mk). The directory alone tells a generated source from a
# written one (the Makefile does not format the files of `generated`).
def generated_source(dir, file) = "#{dir}/generated/#{file}"

# The source that defines a charset (`ink_charset_NAME`) or the case mapping of
# strings of a compat charset (`ink_charset_NAME_case_maps`), or nil for the
# Unicode charsets (`src/encoding/charset/unicode_ctype.c`, a common source).
def charset_source(charset)
  return nil if charset.start_with?('unicode')

  generated_source('src/encoding/charset', "charset_#{charset}.c")
end

def case_maps_source(charset) = generated_source('src/encoding/charset', "case_maps_#{charset}.c")

# Whether `charset` (a symbol without `ink_charset_`) is a compat charset.
def compat_charset?(charset) = COMPAT_CHARSETS.any? { |_, (symbol, _)| symbol == "ink_charset_#{charset}" }

def encoding_source(name) = generated_source('src/encoding', "encoding_#{name}.c")

# The encoding whose definition is the source `source`, or nil.
def source_encoding(source)
  @source_encodings ||= ENCODINGS.keys.to_h { [encoding_source(it), it] }.freeze
  @source_encodings[source]
end

# The sources of the encoding NAME besides the common ones: its definition,
# its charsets, and its case mapping of strings (not the common ones). A
# charset has its set of the codes that begin a constant name in its source.
def encoding_sources(name)
  _, _, compat, consistent, case_maps = ENCODINGS.fetch(name)
  charsets = [compat, consistent].uniq.reject { COMMON_CHARSETS.include?("ink_charset_#{it}") }
  [
    encoding_source(name),
    *charsets.map { charset_source(it) },
    *(case_maps_source(case_maps) unless case_maps == '-' || COMMON_CHARSETS.include?("ink_charset_#{case_maps}")),
  ]
end

# The encodings that take each source of an encoding (`encoding_sources`).
def encodings_by_source
  @encodings_by_source ||= ENCODINGS.keys.each_with_object({}) do |name, users|
    encoding_sources(name).each { (users[it] ||= []) << name }
  end.freeze
end

# Whether the source `source` of an encoding is shared: several encodings take
# it (`NARAKU_ENCODING_NAME_SHARED_SOURCES` of sources.mk), the compat charset
# of an encoding that Ruby replicates and its case mapping of strings.
def shared_source?(source) = encodings_by_source.fetch(source).size > 1

# The base of the encoding NAME (`NARAKU_ENCODING_NAME_BASE` of sources.mk):
# for an encoding that shares its compat charset with others (a replica in
# Ruby, e.g. MacJapanese of Shift_JIS), the encoding whose compat charset it
# is (`shift_jis` of `shift_jis_compat`); itself for the others. A host builds
# the encodings of a base into one library, as Ruby defines the replicas in
# the library of the encoding they replicate.
def base_encoding(name)
  compat = ENCODINGS.fetch(name)[2]
  return name unless encodings_by_source.fetch(charset_source(compat), []).size > 1

  base = compat.delete_suffix('_compat')
  raise "#{name}: no encoding has the compat charset #{compat} as its own" unless ENCODINGS.dig(base, 2) == compat

  base
end

# A pointer of the data of a source to the data of another source: the field
# `field` of `object` (a `type`) points to `target` (a `target_type`), defined
# in `target_source` (nil for the Unicode charsets, of the common sources).
DataPointer = Data.define(:object, :type, :field, :target, :target_type, :target_source)

# The pointers of the data of the source `source` of an encoding to the data
# of other sources: an encoding points to its charsets and its case mapping of
# strings. (A charset and a case mapping of strings point only to the tables
# of their own source.)
def data_pointers(source)
  name = source_encoding(source) or return []
  _, _, compat, consistent, case_maps = ENCODINGS.fetch(name)
  pointer = lambda do |field, charset, type, target_source|
    DataPointer.new("nk_encoding_#{name}", 'nk_encoding_t', field, "ink_charset_#{charset}", type, target_source)
  end
  [
    pointer.call('compat_charset', compat, 'ink_charset_t', charset_source(compat)),
    pointer.call('consistent_charset', consistent, 'ink_charset_t', charset_source(consistent)),
    *(pointer.call('case_map_table', "#{case_maps}_case_maps", 'ink_case_map_table_t', case_maps_source(case_maps)) unless case_maps == '-'),
  ]
end

# The pointers of `data_pointers(source)` that a host which builds the sources
# into several libraries passes when it loads the library of `source`, under
# NARAKU_SHARED_DATA_IMPORTED (naraku/internal/charset.h): those to the data
# of a source that may be in another library. The common sources are in one
# library, and the sources of the encodings of a base in one library, which
# may be the one of the common sources (sources.mk): only the pointers to the
# data of the common sources may cross. (The common sources point only to each
# other.)
def imported_pointers(source)
  users = encodings_by_source[source] or return []

  base = base_encoding(users.first)
  data_pointers(source).reject do |pointer|
    encodings_by_source.fetch(pointer.target_source, []).then { |targets| !targets.empty? && targets.all? { base_encoding(it) == base } }
  end
end

# The function that passes the pointers of `imported_pointers(source)` (the
# definition of the encoding NAME: `ink_encoding_NAME_init`).
def init_function(source) = "ink_encoding_#{source_encoding(source)}_init"

# The parameters of `init_function(source)`: a parameter per target of the
# pointers, in the order of the fields, named as the target without
# `ink_charset_`.
def init_parameters(pointers)
  pointers.uniq(&:target).map { [it.target_type, it.target.delete_prefix('ink_charset_'), it.target] }
end

# The initializer of the field of `pointer`: its address, or under
# NARAKU_SHARED_DATA_IMPORTED none (NULL), for an imported pointer.
def pointer_initializer(pointer, imported)
  imported.include?(pointer) ? "INK_ADDRESS_UNLESS_IMPORTED(&#{pointer.target})" : "&#{pointer.target}"
end

# The qualifier of the definition of an object: `const`, or
# NARAKU_CONST_UNLESS_IMPORTED for an object with imported pointers.
def object_qualifier(object, imported) = imported.any? { it.object == object } ? 'NARAKU_CONST_UNLESS_IMPORTED' : 'const'

# The encodings for prism (`nk_prism_encoding_NAME`, include/naraku_prism.h):
# NAME => [scheme, compat charset]. They are the encodings of Naraku that Ruby
# can read a source in (ASCII-compatible ones), each with the scheme and the
# compat charset of `nk_encoding_NAME` (the tests in C check that they agree).
# Shift_JIS-2004 is not one of them: Ruby has no such encoding.
PRISM_ENCODINGS = {
  'ascii_8bit' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'us_ascii' => %w[NK_SCHEME_US_ASCII ink_charset_ascii],
  'utf_8' => %w[NK_SCHEME_UTF_8 ink_charset_unicode],
  'iso_8859_1' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_1_compat],
  'shift_jis' => %w[NK_SCHEME_SHIFT_JIS ink_charset_shift_jis_compat],
  'euc_jp' => %w[NK_SCHEME_EUC_JP ink_charset_euc_jp_compat],
  'windows_31j' => %w[NK_SCHEME_SHIFT_JIS ink_charset_windows_31j_compat],
  'sjis_docomo' => %w[NK_SCHEME_SHIFT_JIS ink_charset_windows_31j_compat],
  'sjis_kddi' => %w[NK_SCHEME_SHIFT_JIS ink_charset_windows_31j_compat],
  'sjis_softbank' => %w[NK_SCHEME_SHIFT_JIS ink_charset_windows_31j_compat],
  'cp51932' => %w[NK_SCHEME_EUC_JP ink_charset_euc_jp_compat],
  'eucjp_ms' => %w[NK_SCHEME_EUC_JP ink_charset_euc_jp_compat],
  'euc_jis_2004' => %w[NK_SCHEME_EUC_JP ink_charset_euc_jp_compat],
  'cesu_8' => %w[NK_SCHEME_CESU_8 ink_charset_unicode],
  'utf8_mac' => %w[NK_SCHEME_UTF_8 ink_charset_unicode],
  'utf8_docomo' => %w[NK_SCHEME_UTF_8 ink_charset_unicode],
  'utf8_kddi' => %w[NK_SCHEME_UTF_8 ink_charset_unicode],
  'utf8_softbank' => %w[NK_SCHEME_UTF_8 ink_charset_unicode],
  'euc_kr' => %w[NK_SCHEME_EUC_KR ink_charset_euc_kr_compat],
  'cp949' => %w[NK_SCHEME_CP949 ink_charset_cp949_compat],
  'gb2312' => %w[NK_SCHEME_EUC_KR ink_charset_gb2312_compat],
  'gb12345' => %w[NK_SCHEME_EUC_KR ink_charset_gb12345_compat],
  'gbk' => %w[NK_SCHEME_GBK ink_charset_gbk_compat],
  'gb18030' => %w[NK_SCHEME_GB18030 ink_charset_gb18030_compat],
  'iso_8859_2' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_2_compat],
  'iso_8859_3' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_3_compat],
  'iso_8859_4' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_4_compat],
  'iso_8859_5' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_5_compat],
  'iso_8859_6' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_6_compat],
  'iso_8859_7' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_7_compat],
  'iso_8859_8' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_8_compat],
  'iso_8859_9' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_9_compat],
  'iso_8859_10' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_10_compat],
  'iso_8859_11' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_11_compat],
  'iso_8859_13' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_13_compat],
  'iso_8859_14' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_14_compat],
  'iso_8859_15' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_15_compat],
  'iso_8859_16' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_16_compat],
  'windows_1250' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_windows_1250_compat],
  'windows_1251' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_windows_1251_compat],
  'windows_1252' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_windows_1252_compat],
  'windows_1253' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_windows_1253_compat],
  'windows_1254' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_windows_1254_compat],
  'windows_1255' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_windows_1255_compat],
  'windows_1256' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_windows_1256_compat],
  'windows_1257' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_windows_1257_compat],
  'windows_1258' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'windows_874' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_windows_874_compat],
  'koi8_r' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_koi8_r_compat],
  'koi8_u' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_koi8_u_compat],
  'tis_620' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_iso_8859_11_compat],
  'ibm437' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'ibm720' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'ibm737' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'ibm775' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'cp850' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'ibm852' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'cp852' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'ibm855' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'cp855' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'ibm857' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'ibm860' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'ibm861' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'ibm862' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'ibm863' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'ibm864' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'ibm865' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'ibm866' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'ibm869' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'mac_cent_euro' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'mac_croatian' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'mac_cyrillic' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'mac_greek' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'mac_iceland' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'mac_roman' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'mac_romania' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'mac_thai' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'mac_turkish' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'mac_ukraine' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'gb1988' => %w[NK_SCHEME_SINGLE_BYTE ink_charset_ascii],
  'mac_japanese' => %w[NK_SCHEME_SHIFT_JIS ink_charset_shift_jis_compat],
  'emacs_mule' => %w[NK_SCHEME_EMACS_MULE ink_charset_emacs_mule_compat],
  'stateless_iso_2022_jp' => %w[NK_SCHEME_EMACS_MULE ink_charset_emacs_mule_compat],
  'stateless_iso_2022_jp_kddi' => %w[NK_SCHEME_EMACS_MULE ink_charset_emacs_mule_compat],
  'big5' => %w[NK_SCHEME_BIG5 ink_charset_big5_compat],
  'cp950' => %w[NK_SCHEME_BIG5 ink_charset_big5_compat],
  'big5_hkscs' => %w[NK_SCHEME_BIG5_HKSCS ink_charset_big5_hkscs_compat],
  'cp951' => %w[NK_SCHEME_BIG5_HKSCS ink_charset_big5_hkscs_compat],
  'big5_uao' => %w[NK_SCHEME_BIG5_UAO ink_charset_big5_uao_compat],
  'euc_tw' => %w[NK_SCHEME_EUC_TW ink_charset_euc_tw_compat],
}.freeze

# The encodings of prism's minimal build (PRISM_ENCODING_EXCLUDE_FULL: the
# encodings to read Ruby code without an encoding comment), in
# src/prism/prism.c; the others are in src/prism/others.c.
PRISM_MINIMAL_ENCODINGS = %w[utf_8 us_ascii ascii_8bit euc_jp windows_31j].freeze

# The source of the copy for the encodings for prism of the set of the codes
# that begin a constant name of a compat charset (`ink_prism_NAME_constant_start`,
# from the data of the charset): the charset has its own set, in its own source.
def constant_start_source(charset)
  generated_source('src/prism', "constant_start_#{charset.delete_prefix('ink_charset_')}.c")
end

# The symbol of the copy of the set of `charset` (`constant_start_source`).
def prism_constant_start(charset) = "#{charset.sub('ink_charset_', 'ink_prism_')}_constant_start"

# The sources that compile the given encodings for prism (listed in
# prism_sources.mk for all the encodings for prism and for those of the minimal
# build): reading a character of the schemes, the lookup of a set, the
# uppercase and titlecase letters of Unicode (by the version of Unicode), the
# definitions of the encodings, and the copies of the sets of the codes that
# begin a constant name of their compat charsets;
# and the parse of the regexp literals (`nk_prism_parse_regexp`): the light
# parser, the lexer, the state of a parser, the table of the captures, the
# buffers of the bytes, the arena, and the information and the encoding of the
# schemes.
#
# Not in them: `nk_encoding_t` and its operations, the charsets (their
# properties and case folding), the case mapping of strings, the other
# operations of the schemes, the tables of the properties of Unicode, the
# names of the properties and the characters, and the parser that builds the
# tree.
def prism_sources(names)
  charsets = names.map { |name| PRISM_ENCODINGS.fetch(name)[1] }.uniq - ['ink_charset_unicode']
  [
    'src/encoding/scheme/next.c',
    'src/encoding/scheme/info.c',
    'src/encoding/scheme/encode.c',
    'src/encoding/charset/constant_start.c',
    'src/encoding/charset/unicode_upper_or_title.c',
    'src/prism/prism.c',
    *('src/prism/others.c' unless (names - PRISM_MINIMAL_ENCODINGS).empty?),
    *charsets.map { |charset| constant_start_source(charset) },
    'src/prism/regexp.c',
    'src/prism/error.c',
    'src/syntax/parse_light.c',
    'src/syntax/lex.c',
    'src/syntax/parser_state.c',
    'src/syntax/captures.c',
    'src/syntax/pbuf.c',
    'src/arena.c',
  ].freeze
end
