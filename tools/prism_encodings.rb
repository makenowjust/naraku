# frozen_string_literal: true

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
  "src/prism/generated/constant_start_#{charset.delete_prefix('ink_charset_')}.gen.c"
end

# The symbol of the copy of the set of `charset` (`constant_start_source`).
def prism_constant_start(charset) = "#{charset.sub('ink_charset_', 'ink_prism_')}_constant_start"

# The sources that compile the given encodings for prism: reading a character
# of the schemes, the lookup of a set, the uppercase and titlecase letters of
# Unicode (by the version of Unicode), the definitions of the encodings, and
# the copies of the sets of the codes that begin a constant name of their
# compat charsets;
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

# The sources of Naraku that prism compiles (include/naraku_prism.h), relative
# to the root of Naraku: all the encodings for prism, and only those of the
# minimal build.
PRISM_SOURCES = prism_sources(PRISM_ENCODINGS.keys)
PRISM_MINIMAL_SOURCES = prism_sources(PRISM_ENCODINGS.keys & PRISM_MINIMAL_ENCODINGS)

# Prints the sources, a path per line, for the builds of prism:
#
#   ruby tools/prism_encodings.rb --sources
#   ruby tools/prism_encodings.rb --minimal-sources
#
# It runs with `ruby` alone (no gems), also with the older versions of Ruby
# that prism builds with.
if __FILE__ == $PROGRAM_NAME
  case ARGV
  when ['--sources'] then puts PRISM_SOURCES
  when ['--minimal-sources'] then puts PRISM_MINIMAL_SOURCES
  else abort 'usage: prism_encodings.rb --sources|--minimal-sources'
  end
end
