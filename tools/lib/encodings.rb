# frozen_string_literal: true

# The charsets and the encodings of Naraku. Each encoding, each of its
# charsets and its case mapping of strings is a source of its own, so that a
# static link takes only the encodings it refers to.

# The default charsets of the non-Unicode encodings, compatible with Onigmo.
COMPAT_CHARSETS = {
  'ascii' => %w[ink_charset_ascii NK_SCHEME_US_ASCII],
  'iso_8859_1' => %w[ink_charset_iso_8859_1_compat NK_SCHEME_SINGLE_BYTE],
  'shift_jis' => %w[ink_charset_shift_jis_compat NK_SCHEME_SHIFT_JIS],
  'euc_jp' => %w[ink_charset_euc_jp_compat NK_SCHEME_EUC_JP],
  'windows_31j' => %w[ink_charset_windows_31j_compat NK_SCHEME_SHIFT_JIS],
  # ---- Korean
  'euc_kr' => %w[ink_charset_euc_kr_compat NK_SCHEME_EUC_KR],
  'cp949' => %w[ink_charset_cp949_compat NK_SCHEME_CP949],

  # ---- Simplified Chinese
  'gb2312' => %w[ink_charset_gb2312_compat NK_SCHEME_EUC_KR],
  'gb12345' => %w[ink_charset_gb12345_compat NK_SCHEME_EUC_KR],
  'gbk' => %w[ink_charset_gbk_compat NK_SCHEME_GBK],
  'gb18030' => %w[ink_charset_gb18030_compat NK_SCHEME_GB18030],

  # ---- Traditional Chinese
  'big5' => %w[ink_charset_big5_compat NK_SCHEME_BIG5],
  'big5_hkscs' => %w[ink_charset_big5_hkscs_compat NK_SCHEME_BIG5_HKSCS],
  'big5_uao' => %w[ink_charset_big5_uao_compat NK_SCHEME_BIG5_UAO],
  'euc_tw' => %w[ink_charset_euc_tw_compat NK_SCHEME_EUC_TW],

  # ---- Special
  'emacs_mule' => %w[ink_charset_emacs_mule_compat NK_SCHEME_EMACS_MULE],

  # ---- Single-byte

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

# The charsets of the non-Unicode encodings under `(*unicode_consistent)`.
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
  # ---- Korean
  'euc_kr' => %w[ink_charset_euc_kr_consistent NK_SCHEME_EUC_KR],
  'cp949' => %w[ink_charset_cp949_consistent NK_SCHEME_CP949],

  # ---- Simplified Chinese
  'gb2312' => %w[ink_charset_gb2312_consistent NK_SCHEME_EUC_KR],
  'gb12345' => %w[ink_charset_gb12345_consistent NK_SCHEME_EUC_KR],
  'gbk' => %w[ink_charset_gbk_consistent NK_SCHEME_GBK],
  'gb18030_2022' => %w[ink_charset_gb18030_consistent NK_SCHEME_GB18030],

  # ---- Traditional Chinese
  'big5' => %w[ink_charset_big5_consistent NK_SCHEME_BIG5],
  'cp950' => %w[ink_charset_cp950_consistent NK_SCHEME_BIG5],
  'big5_hkscs' => %w[ink_charset_big5_hkscs_consistent NK_SCHEME_BIG5_HKSCS],
  'cp951' => %w[ink_charset_cp951_consistent NK_SCHEME_BIG5_HKSCS],
  'big5_uao' => %w[ink_charset_big5_uao_consistent NK_SCHEME_BIG5_UAO],
  'euc_tw' => %w[ink_charset_euc_tw_consistent NK_SCHEME_EUC_TW],

  # ---- Special
  'mac_japanese' => %w[ink_charset_mac_japanese_consistent NK_SCHEME_SHIFT_JIS],
  'emacs_mule' => %w[ink_charset_emacs_mule_consistent NK_SCHEME_EMACS_MULE],
  'stateless_iso_2022_jp' => %w[ink_charset_stateless_iso_2022_jp_consistent NK_SCHEME_EMACS_MULE],
  'stateless_iso_2022_jp_kddi' => %w[ink_charset_stateless_iso_2022_jp_kddi_consistent NK_SCHEME_EMACS_MULE],

  # ---- Single-byte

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

# Every encoding uses the compat charset of ASCII for the ASCII case folding.
COMMON_CHARSETS = %w[ink_charset_unicode ink_charset_unicode_ascii ink_charset_ascii].freeze

# NAME => [the name in Ruby, scheme, compat charset, consistent charset, the
# compat charset whose case mapping of strings it has (`-`: none)], without
# `ink_charset_`. A replica in Ruby has the compat charset of the encoding it
# replicates, as in Onigmo.
ENCODINGS = {
  # The bytes 0x80..0xFF of ASCII-8BIT are Cn in the consistent charset.
  'ascii_8bit' => %w[ASCII-8BIT NK_SCHEME_SINGLE_BYTE ascii unicode_ascii ascii],
  'us_ascii' => %w[US-ASCII NK_SCHEME_US_ASCII ascii unicode_ascii ascii],
  'utf_8' => %w[UTF-8 NK_SCHEME_UTF_8 unicode unicode -],
  'iso_8859_1' => %w[ISO-8859-1 NK_SCHEME_SINGLE_BYTE iso_8859_1_compat iso_8859_1_consistent iso_8859_1_compat],
  'shift_jis' => %w[Shift_JIS NK_SCHEME_SHIFT_JIS shift_jis_compat shift_jis_consistent shift_jis_compat],
  'euc_jp' => %w[EUC-JP NK_SCHEME_EUC_JP euc_jp_compat euc_jp_consistent euc_jp_compat],
  'windows_31j' => %w[Windows-31J NK_SCHEME_SHIFT_JIS windows_31j_compat windows_31j_consistent windows_31j_compat],
  'sjis_docomo' => %w[SJIS-DoCoMo NK_SCHEME_SHIFT_JIS windows_31j_compat sjis_docomo_consistent windows_31j_compat],
  'sjis_kddi' => %w[SJIS-KDDI NK_SCHEME_SHIFT_JIS windows_31j_compat sjis_kddi_consistent windows_31j_compat],
  'sjis_softbank' => %w[SJIS-SoftBank NK_SCHEME_SHIFT_JIS windows_31j_compat sjis_softbank_consistent windows_31j_compat],
  'cp51932' => %w[CP51932 NK_SCHEME_EUC_JP euc_jp_compat cp51932_consistent euc_jp_compat],
  'eucjp_ms' => %w[eucJP-ms NK_SCHEME_EUC_JP euc_jp_compat eucjp_ms_consistent euc_jp_compat],
  'euc_jis_2004' => %w[EUC-JIS-2004 NK_SCHEME_EUC_JP euc_jp_compat euc_jis_2004_consistent euc_jp_compat],
  # Not in Ruby, so no Onigmo behavior to keep.
  'shift_jis_2004' => %w[Shift_JIS-2004 NK_SCHEME_SHIFT_JIS shift_jis_2004_consistent shift_jis_2004_consistent -],
  'utf_16le' => %w[UTF-16LE NK_SCHEME_UTF_16LE unicode unicode -],
  'utf_16be' => %w[UTF-16BE NK_SCHEME_UTF_16BE unicode unicode -],
  'utf_32le' => %w[UTF-32LE NK_SCHEME_UTF_32LE unicode unicode -],
  'utf_32be' => %w[UTF-32BE NK_SCHEME_UTF_32BE unicode unicode -],
  'cesu_8' => %w[CESU-8 NK_SCHEME_CESU_8 unicode unicode -],
  'wtf_8' => %w[WTF-8 NK_SCHEME_WTF_8 unicode unicode -],
  'wtf_16le' => %w[WTF-16LE NK_SCHEME_WTF_16LE unicode unicode -],
  'wtf_16be' => %w[WTF-16BE NK_SCHEME_WTF_16BE unicode unicode -],
  # UTF8-MAC differs from UTF-8 only in the conversion.
  'utf8_mac' => %w[UTF8-MAC NK_SCHEME_UTF_8 unicode unicode -],
  # Their consistent charsets map the private use characters of their emoji.
  'utf8_docomo' => %w[UTF8-DoCoMo NK_SCHEME_UTF_8 unicode utf8_docomo_consistent -],
  'utf8_kddi' => %w[UTF8-KDDI NK_SCHEME_UTF_8 unicode utf8_kddi_consistent -],
  'utf8_softbank' => %w[UTF8-SoftBank NK_SCHEME_UTF_8 unicode utf8_softbank_consistent -],

  # ---- Korean
  'euc_kr' => %w[EUC-KR NK_SCHEME_EUC_KR euc_kr_compat euc_kr_consistent euc_kr_compat],
  'cp949' => %w[CP949 NK_SCHEME_CP949 cp949_compat cp949_consistent cp949_compat],

  # ---- Simplified Chinese
  'gb2312' => %w[GB2312 NK_SCHEME_EUC_KR gb2312_compat gb2312_consistent gb2312_compat],
  'gb12345' => %w[GB12345 NK_SCHEME_EUC_KR gb12345_compat gb12345_consistent gb12345_compat],
  # Separate from GB18030, as Ruby's GBK converter.
  'gbk' => %w[GBK NK_SCHEME_GBK gbk_compat gbk_consistent gbk_compat],
  'gb18030' => %w[GB18030 NK_SCHEME_GB18030 gb18030_compat gb18030_consistent gb18030_compat],

  # ---- Traditional Chinese
  'big5' => %w[Big5 NK_SCHEME_BIG5 big5_compat big5_consistent big5_compat],
  'cp950' => %w[CP950 NK_SCHEME_BIG5 big5_compat cp950_consistent big5_compat],
  'big5_hkscs' => %w[Big5-HKSCS NK_SCHEME_BIG5_HKSCS big5_hkscs_compat big5_hkscs_consistent big5_hkscs_compat],
  'cp951' => %w[CP951 NK_SCHEME_BIG5_HKSCS big5_hkscs_compat cp951_consistent big5_hkscs_compat],
  'big5_uao' => %w[Big5-UAO NK_SCHEME_BIG5_UAO big5_uao_compat big5_uao_consistent big5_uao_compat],
  'euc_tw' => %w[EUC-TW NK_SCHEME_EUC_TW euc_tw_compat euc_tw_consistent euc_tw_compat],

  # ---- Special
  'mac_japanese' => %w[MacJapanese NK_SCHEME_SHIFT_JIS shift_jis_compat mac_japanese_consistent shift_jis_compat],
  'emacs_mule' => %w[Emacs-Mule NK_SCHEME_EMACS_MULE emacs_mule_compat emacs_mule_consistent emacs_mule_compat],
  'stateless_iso_2022_jp' => %w[
    stateless-ISO-2022-JP NK_SCHEME_EMACS_MULE emacs_mule_compat stateless_iso_2022_jp_consistent emacs_mule_compat
  ],
  'stateless_iso_2022_jp_kddi' => %w[
    stateless-ISO-2022-JP-KDDI NK_SCHEME_EMACS_MULE emacs_mule_compat stateless_iso_2022_jp_kddi_consistent emacs_mule_compat
  ],

  # ---- Single-byte
  # The replicas of ASCII-8BIT in Ruby have the compat charset of ASCII.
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

# The directory alone tells a generated source from a written one.
def generated_source(dir, file) = "#{dir}/generated/#{file}"

def charset_source(charset)
  return nil if charset.start_with?('unicode')

  generated_source('src/encoding/charset', "charset_#{charset}.c")
end

def case_maps_source(charset) = generated_source('src/encoding/charset', "case_maps_#{charset}.c")

def compat_charset?(charset) = COMPAT_CHARSETS.any? { |_, (symbol, _)| symbol == "ink_charset_#{charset}" }

def encoding_source(name) = generated_source('src/encoding', "encoding_#{name}.c")

def source_encoding(source)
  @source_encodings ||= ENCODINGS.keys.to_h { [encoding_source(it), it] }.freeze
  @source_encodings[source]
end

def encoding_sources(name)
  _, _, compat, consistent, case_maps = ENCODINGS.fetch(name)
  charsets = [compat, consistent].uniq.reject { COMMON_CHARSETS.include?("ink_charset_#{it}") }
  [
    encoding_source(name),
    *charsets.map { charset_source(it) },
    *(case_maps_source(case_maps) unless case_maps == '-' || COMMON_CHARSETS.include?("ink_charset_#{case_maps}")),
  ]
end

def encodings_by_source
  @encodings_by_source ||= ENCODINGS.keys.each_with_object({}) do |name, users|
    encoding_sources(name).each { (users[it] ||= []) << name }
  end.freeze
end

def shared_source?(source) = encodings_by_source.fetch(source).size > 1

# For a replica in Ruby, the encoding whose compat charset it shares. A host
# builds the encodings of a base into one library, as Ruby does.
def base_encoding(name)
  compat = ENCODINGS.fetch(name)[2]
  return name unless encodings_by_source.fetch(charset_source(compat), []).size > 1

  base = compat.delete_suffix('_compat')
  raise "#{name}: no encoding has the compat charset #{compat} as its own" unless ENCODINGS.dig(base, 2) == compat

  base
end

# `target_source` is nil for the Unicode charsets.
DataPointer = Data.define(:object, :type, :field, :target, :target_type, :target_source)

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

# The pointers to the data of a source that may be in another library, which
# a host passes at load time under NARAKU_SHARED_DATA_IMPORTED.
def imported_pointers(source)
  users = encodings_by_source[source] or return []

  base = base_encoding(users.first)
  data_pointers(source).reject do |pointer|
    encodings_by_source.fetch(pointer.target_source, []).then { |targets| !targets.empty? && targets.all? { base_encoding(it) == base } }
  end
end

def init_function(source) = "ink_encoding_#{source_encoding(source)}_init"

def init_parameters(pointers)
  pointers.uniq(&:target).map { [it.target_type, it.target.delete_prefix('ink_charset_'), it.target] }
end

def pointer_initializer(pointer, imported)
  imported.include?(pointer) ? "INK_ADDRESS_UNLESS_IMPORTED(&#{pointer.target})" : "&#{pointer.target}"
end

def object_qualifier(object, imported) = imported.any? { it.object == object } ? 'NARAKU_CONST_UNLESS_IMPORTED' : 'const'

# The encodings that the API of Onigmo declares (`OnigEncodingSYMBOL` of
# naraku_onigmo.h), by the encoding of Naraku: the SYMBOL and the name. Those
# of the other encodings are by the name of the encoding.
ONIGMO_DECLARED_ENCODINGS = {
  'ascii_8bit' => %w[ASCII ASCII-8BIT],
  'gb2312' => %w[EUC_CN EUC-CN],
  'big5' => %w[BIG5 Big5],
  **%w[
    iso_8859_1 iso_8859_2 iso_8859_3 iso_8859_4 iso_8859_5 iso_8859_6 iso_8859_7 iso_8859_8 iso_8859_9 iso_8859_10
    iso_8859_11 iso_8859_13 iso_8859_14 iso_8859_15 iso_8859_16 utf_8 utf_16be utf_16le utf_32be utf_32le euc_jp
    euc_tw euc_kr shift_jis windows_31j koi8_r koi8_u windows_1250 windows_1251 windows_1252 windows_1253
    windows_1254 windows_1257 gb18030
  ].to_h { [it, nil] },
}.freeze

# The minimum and the maximum lengths of a character of each scheme
# (src/encoding/scheme/info.c).
SCHEME_CHAR_LENGTHS = {
  'NK_SCHEME_SINGLE_BYTE' => [1, 1],
  'NK_SCHEME_US_ASCII' => [1, 1],
  'NK_SCHEME_UTF_8' => [1, 4],
  'NK_SCHEME_WTF_8' => [1, 4],
  'NK_SCHEME_CESU_8' => [1, 6],
  'NK_SCHEME_UTF_16LE' => [2, 4],
  'NK_SCHEME_UTF_16BE' => [2, 4],
  'NK_SCHEME_WTF_16LE' => [2, 4],
  'NK_SCHEME_WTF_16BE' => [2, 4],
  'NK_SCHEME_UTF_32LE' => [4, 4],
  'NK_SCHEME_UTF_32BE' => [4, 4],
  'NK_SCHEME_SHIFT_JIS' => [1, 2],
  'NK_SCHEME_EUC_JP' => [1, 3],
  'NK_SCHEME_EUC_KR' => [1, 2],
  'NK_SCHEME_EUC_TW' => [1, 4],
  'NK_SCHEME_BIG5' => [1, 2],
  'NK_SCHEME_BIG5_HKSCS' => [1, 2],
  'NK_SCHEME_BIG5_UAO' => [1, 2],
  'NK_SCHEME_GBK' => [1, 2],
  'NK_SCHEME_CP949' => [1, 2],
  'NK_SCHEME_GB18030' => [1, 4],
  'NK_SCHEME_EMACS_MULE' => [1, 4],
}.freeze

# The schemes whose codes are Unicode (NK_SCHEME_FLAG_UNICODE_CODES).
UNICODE_SCHEMES = %w[
  NK_SCHEME_UTF_8 NK_SCHEME_WTF_8 NK_SCHEME_CESU_8 NK_SCHEME_UTF_16LE NK_SCHEME_UTF_16BE NK_SCHEME_WTF_16LE
  NK_SCHEME_WTF_16BE NK_SCHEME_UTF_32LE NK_SCHEME_UTF_32BE
].freeze

# The encodings whose case mapping of Onigmo maps only ASCII, as Onigmo's.
ONIGMO_ASCII_ONLY_CASE_MAP_ENCODINGS = %w[ascii_8bit us_ascii].freeze

OnigmoEncoding = Data.define(:symbol, :name, :max_len, :min_len, :case_map, :flags)

# The structure of the API of Onigmo of an encoding of Naraku.
def onigmo_encoding(name)
  ruby_name, scheme, = ENCODINGS.fetch(name)
  symbol, onigmo_name = ONIGMO_DECLARED_ENCODINGS[name] || [ruby_name.gsub(/[^A-Za-z0-9]/, '_'), ruby_name]
  min_len, max_len = SCHEME_CHAR_LENGTHS.fetch(scheme)
  case_map = ONIGMO_ASCII_ONLY_CASE_MAP_ENCODINGS.include?(name) ? 'onigenc_ascii_only_case_map' : 'ink_onigmo_case_map'
  flags = UNICODE_SCHEMES.include?(scheme) ? 'ONIGENC_FLAG_UNICODE' : 'ONIGENC_FLAG_NONE'
  OnigmoEncoding.new(symbol:, name: onigmo_name, max_len:, min_len:, case_map:, flags:)
end

def onigmo_encoding_source(name) = generated_source('src/onigmo', "encoding_#{name}.c")

def onigmo_encoding_sources(name) = [onigmo_encoding_source(name)]

# The encodings that Ruby can read a source in.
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

# The encodings to read Ruby code without an encoding comment, in
# src/prism/prism.c.
PRISM_MINIMAL_ENCODINGS = %w[utf_8 us_ascii ascii_8bit euc_jp windows_31j].freeze

def constant_start_source(charset)
  generated_source('src/prism', "constant_start_#{charset.delete_prefix('ink_charset_')}.c")
end

def prism_constant_start(charset) = "#{charset.sub('ink_charset_', 'ink_prism_')}_constant_start"

# The sources of the light parser besides those of the schemes and the messages
# of the errors.
LIGHT_PARSER_SOURCES = %w[
  src/syntax/parse_light.c
  src/syntax/fragments.c
  src/syntax/lex.c
  src/syntax/lex_char_class.c
  src/syntax/lex_cursor.c
  src/syntax/lex_escape.c
  src/syntax/lex_group.c
  src/syntax/lex_switch.c
  src/syntax/parser_state.c
  src/syntax/captures.c
  src/syntax/pbuf.c
  src/arena.c
].freeze

# The sources for prism of the given encodings, without the charsets, the case
# mapping, or the parser that builds the tree.
def prism_sources(names)
  charsets = names.map { |name| PRISM_ENCODINGS.fetch(name)[1] }.uniq - ['ink_charset_unicode']
  [
    'src/encoding/scheme/next.c',
    'src/encoding/scheme/info.c',
    'src/encoding/scheme/encode.c',
    'src/encoding/charset/constant_start.c',
    'src/encoding/charset/unicode_upper_or_title.c',
    'src/encoding/char_name_ascii.c',
    'src/prism/prism.c',
    *('src/prism/others.c' unless (names - PRISM_MINIMAL_ENCODINGS).empty?),
    *charsets.map { |charset| constant_start_source(charset) },
    'src/prism/regexp.c',
    'src/prism/error.c',
    *LIGHT_PARSER_SOURCES,
  ].freeze
end
