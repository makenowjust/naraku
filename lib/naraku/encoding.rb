# frozen_string_literal: true

module Naraku
  # An encoding: a scheme (how to read bytes) and its charsets (properties of
  # codes). See `include/naraku/scheme.h` and `include/naraku/encoding.h`.
  # The encodings are the constants of this class (e.g.,
  # `Naraku::Encoding::UTF_8`), each of an encoding of the C API (a
  # `Naraku::C::Encoding`, `#c_encoding`): there are no other encodings.
  #
  # The methods take a text as a String of its bytes (its encoding is
  # ignored), and a character as its code, an Integer: a code point of Unicode
  # in a Unicode scheme, and the bytes of the character as a big-endian
  # integer in the others (e.g. `0x82A0` for U+3042 in Shift_JIS). The methods
  # of the charsets take the charset (`nk_charset_mode_t`) as `mode:`:
  # `:compat`, the compat charset (the default), or `:consistent`, the
  # consistent charset (as under `(*unicode_consistent)`); `ArgumentError`
  # for another value.
  class Encoding
    # The names of the schemes (`nk_scheme_t`) by their values.
    # rubocop:disable Naming/VariableNumber
    SCHEMES = {
      C::SCHEME_SINGLE_BYTE => :single_byte, C::SCHEME_US_ASCII => :us_ascii, C::SCHEME_UTF_8 => :utf_8,
      C::SCHEME_WTF_8 => :wtf_8, C::SCHEME_CESU_8 => :cesu_8, C::SCHEME_UTF_16LE => :utf_16le,
      C::SCHEME_UTF_16BE => :utf_16be, C::SCHEME_WTF_16LE => :wtf_16le, C::SCHEME_WTF_16BE => :wtf_16be,
      C::SCHEME_UTF_32LE => :utf_32le, C::SCHEME_UTF_32BE => :utf_32be, C::SCHEME_SHIFT_JIS => :shift_jis,
      C::SCHEME_EUC_JP => :euc_jp, C::SCHEME_EUC_KR => :euc_kr, C::SCHEME_EUC_TW => :euc_tw, C::SCHEME_BIG5 => :big5,
      C::SCHEME_BIG5_HKSCS => :big5_hkscs, C::SCHEME_BIG5_UAO => :big5_uao, C::SCHEME_GBK => :gbk,
      C::SCHEME_CP949 => :cp949, C::SCHEME_GB18030 => :gb18030, C::SCHEME_EMACS_MULE => :emacs_mule
    }.then { |names| Array.new(C::SCHEME_COUNT) { names.fetch(it) } }.freeze
    # rubocop:enable Naming/VariableNumber

    # The statuses of a character (`nk_char_status_t`) by their values.
    CHAR_STATUSES = {
      C::CHAR_VALID => :valid, C::CHAR_INVALID => :invalid, C::CHAR_INCOMPLETE => :incomplete
    }.then { |names| Array.new(names.size) { names.fetch(it) } }.freeze

    # The kinds of a text (`nk_range_kind_t`) by their values.
    RANGE_KINDS = {
      C::RANGE_7BIT => :seven_bit, C::RANGE_VALID => :valid, C::RANGE_BROKEN => :broken
    }.then { |names| Array.new(names.size) { names.fetch(it) } }.freeze

    # The statuses of encoding a code (`nk_encode_status_t`) by their values.
    ENCODE_STATUSES = {
      C::ENCODE_OK => :ok, C::ENCODE_INVALID_CODE => :invalid_code, C::ENCODE_OUT_OF_RANGE => :out_of_range,
      C::ENCODE_NO_ROOM => :no_room
    }.then { |names| Array.new(names.size) { names.fetch(it) } }.freeze

    # How a charset has a property (`nk_prop_kind_t`) by their values.
    PROP_KINDS = {
      C::PROP_UNSUPPORTED => :unsupported, C::PROP_STATIC => :static, C::PROP_DERIVED => :derived
    }.then { |names| Array.new(names.size) { names.fetch(it) } }.freeze

    # The charsets of an encoding (`nk_charset_mode_t`) by their names, the
    # values of `mode:`.
    MODES = { compat: C::CHARSET_COMPAT, consistent: C::CHARSET_CONSISTENT }.freeze

    # The operations of case mapping (`nk_case_map_op_t`) by their names.
    CASE_MAP_OPS = {
      upcase: C::CASE_MAP_UPCASE, downcase: C::CASE_MAP_DOWNCASE, capitalize: C::CASE_MAP_CAPITALIZE,
      swapcase: C::CASE_MAP_SWAPCASE, fold: C::CASE_MAP_FOLD
    }.freeze

    # The locales of case mapping (`nk_case_map_locale_t`) by their names.
    CASE_MAP_LOCALES = {
      none: C::CASE_MAP_LOCALE_NONE, turkic: C::CASE_MAP_LOCALE_TURKIC, lithuanian: C::CASE_MAP_LOCALE_LITHUANIAN,
      ascii: C::CASE_MAP_LOCALE_ASCII
    }.freeze

    # The normalization forms of Unicode (`nk_normalization_form_t`) by their
    # names.
    NORMALIZATION_FORMS = {
      nfc: C::NORMALIZATION_NFC, nfd: C::NORMALIZATION_NFD, nfkc: C::NORMALIZATION_NFKC, nfkd: C::NORMALIZATION_NFKD
    }.freeze

    # The information of the schemes (`nk_scheme_info_t`) by their values.
    SCHEME_INFOS = SCHEMES.each_index.map { C.scheme_info(it).freeze }.freeze

    private_constant :SCHEMES, :CHAR_STATUSES, :RANGE_KINDS, :ENCODE_STATUSES, :PROP_KINDS, :MODES, :CASE_MAP_OPS,
                     :CASE_MAP_LOCALES, :NORMALIZATION_FORMS, :SCHEME_INFOS

    # The version of Unicode of the Unicode charset (`NK_UNICODE_VERSION`), as
    # `(major << 16) | (minor << 8) | update`.
    UNICODE_VERSION = C::UNICODE_VERSION

    # The oldest version of Unicode that `Encoding.unicode_upper_or_titlecase?`
    # and `starts_constant?` answer for (`NK_UNICODE_OLDEST_VERSION`), in the
    # form of `UNICODE_VERSION`.
    UNICODE_OLDEST_VERSION = C::UNICODE_OLDEST_VERSION

    # A character that `Naraku::Encoding#next_char` reads at the head of a
    # text (`nk_char_t`).
    Char = Data.define(:status, :len, :code, :missing)

    class Char
      ##
      # :attr_reader: status
      #
      # The status of the character (`nk_char_status_t`): `:valid`,
      # `:invalid`, or `:incomplete` (the bytes end in the middle of a
      # character that is valid so far).

      ##
      # :attr_reader: len
      #
      # The number of the bytes to advance: at least 1, and at most the number
      # of the bytes of the text. For an invalid or incomplete character, the
      # minimum unit of the scheme (1 byte in an ASCII-compatible scheme).

      ##
      # :attr_reader: code
      #
      # The code of the character, and 0 unless the status is `:valid`.

      ##
      # :attr_reader: missing
      #
      # The number of the missing bytes of an `:incomplete` character, and 0
      # for the other statuses.
    end

    # What `Naraku::Encoding#scan` tells of a text (`nk_scan_t`).
    ScanResult = Data.define(:kind, :first_invalid)

    class ScanResult
      ##
      # :attr_reader: kind
      #
      # The kind of the text (`nk_range_kind_t`): `:seven_bit` (all the bytes
      # are ASCII characters, only in an ASCII-compatible scheme), `:valid`
      # (all the characters are valid), or `:broken` (a character is invalid
      # or incomplete).

      ##
      # :attr_reader: first_invalid
      #
      # The offset of the first invalid or incomplete character of a `:broken`
      # text, in bytes, and the length of the text for the other kinds.
    end

    # The result of `Naraku::Encoding#encode_with_status` (`nk_encode_t`).
    EncodeResult = Data.define(:status, :len, :bytes)

    class EncodeResult
      ##
      # :attr_reader: status
      #
      # The status (`nk_encode_status_t`): `:ok`, `:invalid_code` (the code is
      # not a character of the scheme, e.g. a surrogate in UTF-8),
      # `:out_of_range` (the code is out of the range of the scheme, e.g.
      # above U+10FFFF in UTF-8), or `:no_room` (the capacity is smaller than
      # the length; nothing is written).

      ##
      # :attr_reader: len
      #
      # The number of the written bytes, 0 unless the status is `:ok`; without
      # a capacity, the number of the bytes that the code would take.

      ##
      # :attr_reader: bytes
      #
      # The written bytes, as a String (ASCII-8BIT), empty unless the status
      # is `:ok`; `nil` without a capacity.
    end

    # A property that a name of `\p{...}` names, which
    # `Naraku::Encoding.prop_name_lookup` finds (`nk_prop_name_t`).
    PropName = Data.define(:kind, :char_prop, :string_prop)

    class PropName
      ##
      # :attr_reader: kind
      #
      # Whether it is a property of characters (`:char`) or a property of
      # strings (`:string`).

      ##
      # :attr_reader: char_prop
      #
      # The number of the property of characters (`nk_char_prop_t`), as
      # `Naraku::Encoding.prop_lookup` gives it; `nil` for a property of
      # strings.

      ##
      # :attr_reader: string_prop
      #
      # The number of the property of strings (`nk_string_prop_t`), as
      # `Naraku::Encoding#string_prop_strings` takes it; `nil` for a property
      # of characters.
    end

    # The characters that a name of `\N{...}` names, which
    # `Naraku::Encoding#char_name_lookup` finds (`nk_char_name_t`).
    CharName = Data.define(:kind, :codes)

    class CharName
      ##
      # :attr_reader: kind
      #
      # Whether the name is of a character (`:char`) or of a named character
      # sequence (`:sequence`).

      ##
      # :attr_reader: codes
      #
      # The codes of the characters in the encoding, as an Array: one code for
      # a character, and the codes of a named character sequence.
    end

    # A code that folds to the head of a sequence of codes, an item of
    # `Naraku::Encoding#unfold` (`nk_unfold_item_t`).
    UnfoldItem = Data.define(:folded_len, :code)

    class UnfoldItem
      ##
      # :attr_reader: folded_len
      #
      # The number of the codes at the head of the given sequence that the
      # code folds to.

      ##
      # :attr_reader: code
      #
      # The code that folds to them.
    end

    # A class of case folding, an item of `Naraku::Encoding#fold_classes`: the
    # codes that fold to the same codes.
    FoldClass = Data.define(:folded, :codes)

    class FoldClass
      ##
      # :attr_reader: folded
      #
      # The codes that the codes of the class fold to, as an Array of 1 to 3
      # codes.

      ##
      # :attr_reader: codes
      #
      # The codes that fold to `folded`, other than `folded[0]` itself when
      # `folded` is one code.
    end

    # The result of one call of `Naraku::Encoding#case_map` (`nk_case_map_t`,
    # with the state after it).
    CaseMapResult = Data.define(:read, :bytes, :modified?, :no_room?, :state)

    class CaseMapResult
      ##
      # :attr_reader: read
      #
      # The number of the read bytes (whole characters): less than the size of
      # the input when the output was full.

      ##
      # :attr_reader: bytes
      #
      # The written bytes, as a String (ASCII-8BIT).

      ##
      # :attr_reader: modified?
      #
      # Whether some character of the read bytes was changed.

      ##
      # :attr_reader: no_room?
      #
      # Whether the mapping of the first character did not fit in the output
      # (nothing is read or written): the caller calls again with a larger
      # capacity.

      ##
      # :attr_reader: state
      #
      # The state after the read bytes (the bits of `nk_case_map_state_t`),
      # which the next call takes as `state:` to continue the mapping with the
      # rest of the input.
    end

    # The result of one call of `Naraku::Encoding#normalize`
    # (`nk_normalize_t`).
    NormalizeResult = Data.define(:read, :bytes, :modified?, :no_room?)

    class NormalizeResult
      ##
      # :attr_reader: read
      #
      # The number of the read bytes (up to a boundary of the normalization):
      # less than the size of the input when the output was full.

      ##
      # :attr_reader: bytes
      #
      # The written bytes, as a String (ASCII-8BIT).

      ##
      # :attr_reader: modified?
      #
      # Whether some character of the read bytes was changed.

      ##
      # :attr_reader: no_room?
      #
      # Whether the normalization of the first piece did not fit in the output
      # (nothing is read or written): the caller calls again with a larger
      # capacity.
    end

    # The names of the encodings, by the names of their constants.
    # rubocop:disable Naming/VariableNumber
    NAMES = {
      ASCII_8BIT: 'ASCII-8BIT',
      US_ASCII: 'US-ASCII',
      UTF_8: 'UTF-8',
      ISO_8859_1: 'ISO-8859-1',
      SHIFT_JIS: 'Shift_JIS',
      EUC_JP: 'EUC-JP',
      WINDOWS_31J: 'Windows-31J',
      SJIS_DOCOMO: 'SJIS-DoCoMo',
      SJIS_KDDI: 'SJIS-KDDI',
      SJIS_SOFTBANK: 'SJIS-SoftBank',
      CP51932: 'CP51932',
      EUCJP_MS: 'eucJP-ms',
      EUC_JIS_2004: 'EUC-JIS-2004',
      SHIFT_JIS_2004: 'Shift_JIS-2004',
      UTF_16LE: 'UTF-16LE',
      UTF_16BE: 'UTF-16BE',
      UTF_32LE: 'UTF-32LE',
      UTF_32BE: 'UTF-32BE',
      CESU_8: 'CESU-8',
      WTF_8: 'WTF-8',
      WTF_16LE: 'WTF-16LE',
      WTF_16BE: 'WTF-16BE',
      UTF8_MAC: 'UTF8-MAC',
      UTF8_DOCOMO: 'UTF8-DoCoMo',
      UTF8_KDDI: 'UTF8-KDDI',
      UTF8_SOFTBANK: 'UTF8-SoftBank',
      # ---- Korean (EUC-KR, CP949)
      EUC_KR: 'EUC-KR',
      CP949: 'CP949',
      # ---- Simplified Chinese (GB2312, GB12345, GBK, GB18030)
      GB2312: 'GB2312',
      GB12345: 'GB12345',
      GBK: 'GBK',
      GB18030: 'GB18030',
      # ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW)
      BIG5: 'Big5',
      CP950: 'CP950',
      BIG5_HKSCS: 'Big5-HKSCS',
      CP951: 'CP951',
      BIG5_UAO: 'Big5-UAO',
      EUC_TW: 'EUC-TW',
      # ---- Special (MacJapanese, Emacs-Mule)
      MAC_JAPANESE: 'MacJapanese',
      EMACS_MULE: 'Emacs-Mule',
      STATELESS_ISO_2022_JP: 'stateless-ISO-2022-JP',
      STATELESS_ISO_2022_JP_KDDI: 'stateless-ISO-2022-JP-KDDI',
      # ---- Single-byte (the remaining single-byte encodings)
      ISO_8859_2: 'ISO-8859-2',
      ISO_8859_3: 'ISO-8859-3',
      ISO_8859_4: 'ISO-8859-4',
      ISO_8859_5: 'ISO-8859-5',
      ISO_8859_6: 'ISO-8859-6',
      ISO_8859_7: 'ISO-8859-7',
      ISO_8859_8: 'ISO-8859-8',
      ISO_8859_9: 'ISO-8859-9',
      ISO_8859_10: 'ISO-8859-10',
      ISO_8859_11: 'ISO-8859-11',
      ISO_8859_13: 'ISO-8859-13',
      ISO_8859_14: 'ISO-8859-14',
      ISO_8859_15: 'ISO-8859-15',
      ISO_8859_16: 'ISO-8859-16',
      WINDOWS_1250: 'Windows-1250',
      WINDOWS_1251: 'Windows-1251',
      WINDOWS_1252: 'Windows-1252',
      WINDOWS_1253: 'Windows-1253',
      WINDOWS_1254: 'Windows-1254',
      WINDOWS_1255: 'Windows-1255',
      WINDOWS_1256: 'Windows-1256',
      WINDOWS_1257: 'Windows-1257',
      WINDOWS_1258: 'Windows-1258',
      WINDOWS_874: 'Windows-874',
      KOI8_R: 'KOI8-R',
      KOI8_U: 'KOI8-U',
      TIS_620: 'TIS-620',
      IBM437: 'IBM437',
      IBM720: 'IBM720',
      IBM737: 'IBM737',
      IBM775: 'IBM775',
      CP850: 'CP850',
      IBM852: 'IBM852',
      CP852: 'CP852',
      IBM855: 'IBM855',
      CP855: 'CP855',
      IBM857: 'IBM857',
      IBM860: 'IBM860',
      IBM861: 'IBM861',
      IBM862: 'IBM862',
      IBM863: 'IBM863',
      IBM864: 'IBM864',
      IBM865: 'IBM865',
      IBM866: 'IBM866',
      IBM869: 'IBM869',
      MAC_CENT_EURO: 'macCentEuro',
      MAC_CROATIAN: 'macCroatian',
      MAC_CYRILLIC: 'macCyrillic',
      MAC_GREEK: 'macGreek',
      MAC_ICELAND: 'macIceland',
      MAC_ROMAN: 'macRoman',
      MAC_ROMANIA: 'macRomania',
      MAC_THAI: 'macThai',
      MAC_TURKISH: 'macTurkish',
      MAC_UKRAINE: 'macUkraine',
      GB1988: 'GB1988',
    }.freeze
    # rubocop:enable Naming/VariableNumber
    private_constant :NAMES

    # The name of the encoding (e.g., `"UTF-8"`).
    attr_reader :name

    # The encoding of the C API that it is of (a `Naraku::C::Encoding`, an
    # `nk_encoding_t`), as the functions of `Naraku::C` take an encoding.
    attr_reader :c_encoding

    # The encoding of `c_encoding` (a `Naraku::C::Encoding`), named `name`
    # (for the constants of the encodings).
    def initialize(c_encoding, name)
      @c_encoding = c_encoding
      @name = name
      @c_scheme = C.encoding_t(c_encoding)[:scheme]
      @scheme_info = SCHEME_INFOS.fetch(@c_scheme)
    end

    # An encoding does not change, and the encodings are the constants: no
    # other one is made.
    def self.new(c_encoding, name) = super.freeze
    private_class_method :new

    # The encodings of Naraku (`nk_encoding_NAME`): the constant of the name
    # of each constant of `Naraku::C::Encoding`, which is the encoding of it.
    C::Encoding.constants.each { const_set(it, new(C::Encoding.const_get(it), NAMES.fetch(it).freeze)) }

    # The properties of characters of the character types and of the POSIX
    # brackets (`Naraku::C::CHAR_PROP_ALNUM`, ...), for the compiler.
    CHAR_PROP_ALNUM = C::CHAR_PROP_ALNUM # :nodoc:
    CHAR_PROP_ALPHA = C::CHAR_PROP_ALPHA # :nodoc:
    CHAR_PROP_ASCII = C::CHAR_PROP_ASCII # :nodoc:
    CHAR_PROP_BLANK = C::CHAR_PROP_BLANK # :nodoc:
    CHAR_PROP_CNTRL = C::CHAR_PROP_CNTRL # :nodoc:
    CHAR_PROP_DIGIT = C::CHAR_PROP_DIGIT # :nodoc:
    CHAR_PROP_GRAPH = C::CHAR_PROP_GRAPH # :nodoc:
    CHAR_PROP_LOWER = C::CHAR_PROP_LOWER # :nodoc:
    CHAR_PROP_PRINT = C::CHAR_PROP_PRINT # :nodoc:
    CHAR_PROP_SPACE = C::CHAR_PROP_SPACE # :nodoc:
    CHAR_PROP_UPPER = C::CHAR_PROP_UPPER # :nodoc:
    CHAR_PROP_WORD = C::CHAR_PROP_WORD # :nodoc:
    CHAR_PROP_XDIGIT = C::CHAR_PROP_XDIGIT # :nodoc:
    CHAR_PROP_XPOSIXPUNCT = C::CHAR_PROP_XPOSIXPUNCT # :nodoc:

    # The most codes that a code folds to (`Naraku::C::MAX_FOLD_LEN`), for
    # the compiler.
    MAX_FOLD_LEN = C::MAX_FOLD_LEN # :nodoc:

    # The encodings for prism (`Naraku::C::PrismEncoding`) by the encodings of
    # the same names.
    PRISM_ENCODINGS = C::PrismEncoding.constants.to_h { [const_get(it), C::PrismEncoding.const_get(it)] }.freeze
    private_constant :PRISM_ENCODINGS

    # The charset mode of the value of the C API (`MODES`).
    def self.charset_mode(value) = MODES.key(value)

    # The value of the C API of a charset mode (`MODES`).
    def self.charset_mode_value(mode) = MODES.fetch(mode)

    # The number of the property of characters (`nk_char_prop_t`) that the name
    # `name` (as in `\p{...}`) names (`nk_prop_lookup`): an Integer. The name is
    # matched ignoring ASCII case, `_`, `-` and white space. Raises
    # `Naraku::Error` for an unknown name, also for the name of a property of
    # strings (`Encoding.prop_name_lookup` finds both).
    def self.prop_lookup(name)
      C.prop_lookup(name)
    end

    # The property that the name `name` (as in `\p{...}`) names, a property of
    # characters or a property of strings (`nk_prop_name_lookup`): a
    # `Naraku::Encoding::PropName`. The name is matched as `Encoding.prop_lookup`
    # matches it. Raises `Naraku::Error` for an unknown name.
    def self.prop_name_lookup(name)
      prop = C.prop_name_lookup(name)
      if prop[:kind] == C::PROP_NAME_CHAR
        PropName.new(kind: :char, char_prop: prop[:char_prop], string_prop: nil)
      else
        PropName.new(kind: :string, char_prop: nil, string_prop: prop[:string_prop])
      end
    end

    # Whether the code point `code` is uppercase or titlecase (it has the
    # Uppercase property, or the general category Lt) in the version
    # `unicode_version` of Unicode (`nk_unicode_is_upper_or_titlecase`):
    # `true` or `false`. `unicode_version` is `(major << 16) | (minor << 8) |
    # update`, `UNICODE_VERSION` by default; a version older than
    # `UNICODE_OLDEST_VERSION` is answered as `UNICODE_OLDEST_VERSION`, and a
    # newer one than `UNICODE_VERSION` as `UNICODE_VERSION`.
    def self.unicode_upper_or_titlecase?(code, unicode_version: UNICODE_VERSION)
      C.unicode_is_upper_or_titlecase(code, unicode_version)
    end

    # The scheme of the encoding (`nk_scheme_t`), as a Symbol: `:single_byte`,
    # `:us_ascii`, `:utf_8`, `:wtf_8`, `:cesu_8`, `:utf_16le`, `:utf_16be`,
    # `:wtf_16le`, `:wtf_16be`, `:utf_32le`, `:utf_32be`, `:shift_jis`,
    # `:euc_jp`, `:euc_kr`, `:euc_tw`, `:big5`, `:big5_hkscs`, `:big5_uao`,
    # `:gbk`, `:cp949`, `:gb18030` or `:emacs_mule`.
    def scheme
      SCHEMES[@c_scheme]
    end

    # The minimum length of a character of the scheme, in bytes (`min_len` of
    # `nk_scheme_info_t`).
    def min_len
      @scheme_info[:min_len]
    end

    # The maximum length of a character of the scheme, in bytes (`max_len` of
    # `nk_scheme_info_t`).
    def max_len
      @scheme_info[:max_len]
    end

    # The bound of the single-byte characters of the scheme: a first byte
    # below it is a single-byte character (0x80, 0x100 or 0;
    # `single_byte_below` of `nk_scheme_info_t`). `single_byte_char?` tells
    # all of them.
    def single_byte_below
      @scheme_info[:single_byte_below]
    end

    # Whether the bytes 0x00..0x7F are the ASCII characters in the scheme
    # (`NK_SCHEME_FLAG_ASCII_COMPATIBLE`): `true` or `false`.
    def ascii_compatible?
      flag?(C::SCHEME_FLAG_ASCII_COMPATIBLE)
    end

    # Whether the codes of the scheme are the code points of Unicode
    # (`NK_SCHEME_FLAG_UNICODE_CODES`): `true` or `false`.
    def unicode?
      flag?(C::SCHEME_FLAG_UNICODE_CODES)
    end

    # Whether all the characters of the scheme have the same length
    # (`NK_SCHEME_FLAG_FIXED_WIDTH`): `true` or `false`.
    def fixed_width?
      flag?(C::SCHEME_FLAG_FIXED_WIDTH)
    end

    # Whether the bytes near a position decide the head of the character there
    # in the scheme (`NK_SCHEME_FLAG_SELF_SYNC`): `true` or `false`.
    def self_sync?
      flag?(C::SCHEME_FLAG_SELF_SYNC)
    end

    # Whether finding the head of a character (`char_head`) needs the parity
    # from the start of the text in the scheme, e.g. in UTF-16
    # (`NK_SCHEME_FLAG_BACK_NEEDS_START`): `true` or `false`.
    def back_needs_start?
      flag?(C::SCHEME_FLAG_BACK_NEEDS_START)
    end

    # Whether finding the head of a character (`char_head`) may scan back to
    # the start of the text in the scheme, e.g. in Shift_JIS
    # (`NK_SCHEME_FLAG_BACK_LINEAR`): `true` or `false`.
    def back_linear?
      flag?(C::SCHEME_FLAG_BACK_LINEAR)
    end

    # Whether the scheme is declared but not implemented yet
    # (`NK_SCHEME_FLAG_UNIMPLEMENTED`): `true` or `false`.
    def unimplemented?
      flag?(C::SCHEME_FLAG_UNIMPLEMENTED)
    end

    # Whether, with the compat charset, `\p{...}` accepts the names of the
    # Japanese scripts (Latin, Greek, Cyrillic, Hiragana, Katakana and Han)
    # besides the POSIX ones, as in Shift_JIS and EUC-JP
    # (`NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES`): `true` or `false`.
    def compat_jis_script_names?
      flag?(C::SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES)
    end

    # Whether the byte `byte` (0 to 255) is a single-byte character by itself in
    # the scheme (`nk_scheme_info_is_single_byte_char`): `true` or `false`. They
    # are not always the bytes below `single_byte_below`: in Shift_JIS,
    # 0xA1..0xDF (the single-byte katakana) are also single-byte characters.
    # Raises `ArgumentError` for another value of `byte`.
    def single_byte_char?(byte)
      C.scheme_info_is_single_byte_char(@scheme_info, byte)
    end

    # Whether the byte `byte` (0 to 255) can be a byte other than the first byte
    # of a character (a continuation byte or a trail byte) in the scheme
    # (`nk_scheme_can_be_non_first_byte`): `true` or `false`. For example,
    # 0x80..0xBF in UTF-8, and 0x40..0x7E and 0x80..0xFC in Shift_JIS; always
    # `false` in the single-byte schemes. Raises `ArgumentError` for another
    # value of `byte`.
    def can_be_non_first_byte?(byte)
      C.scheme_can_be_non_first_byte(@c_scheme, byte)
    end

    # The character at the byte `offset` of the text `bytes` (before their
    # end) (`nk_scheme_next`): a `Naraku::Encoding::Char`, with its status,
    # the number of the bytes to advance, and its code. Raises `ArgumentError`
    # for an empty `bytes`.
    def next_char(bytes, offset = 0)
      char = C.scheme_next(@c_scheme, offset.zero? ? bytes : bytes.byteslice(offset, bytes.bytesize - offset))
      Char.new(status: CHAR_STATUSES[char[:status]], len: char[:len], code: char[:code], missing: char[:missing])
    end

    # Whether all the characters of the text `bytes` are valid, and where the
    # first one that is not is (`nk_scheme_scan`): a
    # `Naraku::Encoding::ScanResult`.
    def scan(bytes)
      result = C.scheme_scan(@c_scheme, bytes)
      ScanResult.new(kind: RANGE_KINDS[result[:kind]], first_invalid: result[:first_invalid])
    end

    # The number of the characters of the text `bytes`, an invalid unit (as
    # `next_char` reads it) counted as one character (`nk_scheme_count`): an
    # Integer.
    def count(bytes)
      C.scheme_count(@c_scheme, bytes)
    end

    # The offset of the character at the index `index` (from 0) of the text
    # `bytes`, the characters counted as `count` counts them
    # (`nk_scheme_offset_of`), or `bytes.bytesize` when the text has `index`
    # characters or less.
    def offset_of(bytes, index)
      C.scheme_offset_of(@c_scheme, bytes, index)
    end

    # The length of the maximal invalid subpart at the head of the text `bytes`
    # (as `String#scrub` replaces it), or 0 when the character there is valid
    # (`nk_scheme_invalid_span`): the longest prefix that can still be the start
    # of a valid character, or 1 when there is no such prefix. Raises
    # `ArgumentError` for an empty `bytes`.
    def invalid_span(bytes)
      C.scheme_invalid_span(@c_scheme, bytes)
    end

    # The offset of the head of the character that covers the byte at the
    # position `pos` of the text `bytes` (`nk_scheme_char_head`): the start of
    # the sequence that its first byte declares (which may be invalid or cut off
    # by the end), and `bytes.bytesize` when `pos` is it. For a broken text, it
    # may not agree with the characters that `next_char` reads. Raises
    # `ArgumentError` for a position beyond the text.
    def char_head(bytes, pos)
      C.scheme_char_head(@c_scheme, bytes, pos)
    end

    # Encodes the code `code` into a buffer of `cap` bytes, the maximum length
    # of a character of any scheme by default (`NK_SCHEME_MAX_CHAR_LEN`), and
    # tells how it went (`nk_scheme_encode`): a
    # `Naraku::Encoding::EncodeResult`, with the status and the written bytes.
    # With `cap` `nil`, nothing is written: the result has the number of the
    # bytes that the code would take.
    def encode_with_status(code, cap: C::SCHEME_MAX_CHAR_LEN)
      result, bytes = C.scheme_encode(@c_scheme, code, cap)
      EncodeResult.new(status: ENCODE_STATUSES[result[:status]], len: result[:written], bytes:)
    end

    # The bytes of the character of the code `code`, as a String (ASCII-8BIT),
    # by `encode_with_status` (`nk_scheme_encode`). Raises `Naraku::Error`
    # when the scheme cannot encode the code (the status is not `:ok`).
    def encode(code)
      result = encode_with_status(code)
      raise Naraku::Error, "cannot encode #{code}: #{result.status}" unless result.status == :ok

      result.bytes
    end

    # How the charset of `mode` has the property of characters `prop`, a name
    # (as `Encoding.prop_lookup` takes it) or its number
    # (`nk_encoding_prop_kind`, an `nk_prop_kind_t`): `:unsupported` (the
    # charset does not have it; also for a number that is not a property of
    # characters), `:static` (the charset has a table of it) or `:derived`
    # (derived from the data of Unicode through the mapping of the codes, in
    # the consistent charset of a non-Unicode encoding). Raises
    # `Naraku::Error` for an unknown name.
    def prop_kind(prop, mode: :compat)
      char_prop = char_prop(prop)
      PROP_KINDS[C.encoding_prop_kind(@c_encoding, charset_mode(mode), char_prop)]
    end

    # Whether the code `code` has the property of characters `prop` (a name or
    # a number, as `prop_kind` takes it) in the charset of `mode`
    # (`nk_encoding_has`): `true` or `false`, and `false` when the charset
    # does not have the property.
    def has?(code, prop, mode: :compat)
      char_prop = char_prop(prop)
      C.encoding_has(@c_encoding, charset_mode(mode), code, char_prop)
    end

    # Whether the code `code` begins a constant name of Ruby with the charset
    # of `mode` (`nk_encoding_starts_constant`): `true` or `false`. With the
    # Unicode charset, an uppercase or titlecase letter in the version
    # `unicode_version` of Unicode (as `Encoding.unicode_upper_or_titlecase?`);
    # the other charsets do not use `unicode_version`.
    def starts_constant?(code, mode: :compat, unicode_version: UNICODE_VERSION)
      C.encoding_starts_constant(@c_encoding, charset_mode(mode), code, unicode_version)
    end

    # The codes that have the property of characters `prop` (a name or a
    # number, as `prop_kind` takes it) in the charset of `mode`, as sorted
    # code ranges (`[first, last]`, inclusive) that neither overlap nor touch
    # (`nk_encoding_prop_ranges_cached`, with a cache for the call). They may
    # have codes that are not valid characters of the scheme. Raises
    # `Naraku::Error` for a property that the charset does not have.
    def prop_ranges(prop, mode: :compat)
      char_prop = char_prop(prop)
      mode = charset_mode(mode)
      with_encoding_cache do |cache|
        C.encoding_prop_ranges_cached(@c_encoding, mode, char_prop, cache).map { [it.begin, it.end] }
      end
    end

    # The characters that the name `name` (as in `\N{...}`) names, as codes of
    # this encoding with the charset of `mode`
    # (`nk_encoding_char_name_lookup`): a `Naraku::Encoding::CharName`, of a
    # character or of a named character sequence. Raises `Naraku::Error` for
    # an unknown name, for a character without a code in the charset, and for
    # a charset without the names.
    def char_name_lookup(name, mode: :compat)
      char_name = C.encoding_char_name_lookup(@c_encoding, charset_mode(mode), name)
      # The codes are the one string of `nk_char_name_strings`.
      CharName.new(kind: char_name[:kind] == C::CHAR_NAME_CHAR ? :char : :sequence, codes: C.char_name_strings(char_name).first)
    end

    # The property that the name of `\p{...}` (the bytes of the name in this
    # encoding) names at a place of the charset of `mode` in a pattern:
    # `[:char, char_prop]` for a property of characters that the charset may
    # name (as Ruby does), or, under both `(*string_escapes)`
    # (`string_escapes`) and `(*class_sets)` (`class_sets`), `[:string,
    # string_prop]` for a property of strings that it has. Raises
    # `Naraku::Error` with the error of the pattern otherwise.
    def lookup_prop_name(name, mode: :compat, class_sets: false, string_escapes: false)
      err, prop = Internal.lookup_prop_name(@c_encoding, MODES.fetch(mode), class_sets, string_escapes, name)
      raise Error.from_code(err) unless err == C::SUCCESS

      prop[:kind] == C::PROP_NAME_CHAR ? [:char, prop[:char_prop]] : [:string, prop[:string_prop]]
    end

    # The characters that the name of `\N{...}` (the bytes of the name in this
    # encoding) names at a place of the charset of `mode` in a pattern, as
    # codes of this encoding: `[:char, [code]]` for a character, or, under
    # `(*string_escapes)` (`string_escapes`), `[:sequence, codes]` for a
    # named character sequence. Raises `Naraku::Error` with the error of the
    # pattern otherwise.
    def lookup_char_name(name, mode: :compat, string_escapes: false)
      err, char_name = Internal.lookup_char_name(@c_encoding, MODES.fetch(mode), string_escapes, name)
      raise Error.from_code(err) unless err == C::SUCCESS

      # The codes are the one string of `nk_char_name_strings`.
      [char_name[:kind] == C::CHAR_NAME_CHAR ? :char : :sequence, C.char_name_strings(char_name).first]
    end

    # How the charset of `mode` has the property of strings `string_prop` (a
    # number, as `Encoding.prop_name_lookup` gives it)
    # (`nk_encoding_string_prop_kind`): `:unsupported`, `:static` or
    # `:derived`, as `prop_kind` tells them. `:static` and `:derived` ones
    # have their strings (`string_prop_strings`); `:unsupported` also for a
    # number that is not a property of strings.
    def string_prop_kind(string_prop, mode: :compat)
      PROP_KINDS[C.encoding_string_prop_kind(@c_encoding, charset_mode(mode), string_prop)]
    end

    # The strings of the property of strings `string_prop` (a number, as
    # `Encoding.prop_name_lookup` gives it) in the charset of `mode`, as
    # arrays of codes (`nk_encoding_string_prop_strings_cached`, with a cache
    # for the call). Raises `Naraku::Error` for a property that the charset
    # does not have.
    def string_prop_strings(string_prop, mode: :compat)
      mode = charset_mode(mode)
      with_encoding_cache do |cache|
        C.encoding_string_prop_strings_cached(@c_encoding, mode, string_prop, cache)
      end
    end

    # The boundaries of the grapheme clusters of the whole text `bytes` with
    # the charset of `mode`, from 0 to `bytes.bytesize`
    # (`nk_encoding_grapheme_next`, from the start of the text): an Array of
    # offsets.
    def grapheme_boundaries(bytes, mode: :compat)
      mode = charset_mode(mode)
      bytes = bytes_of(bytes)
      # The clusters of the text, from its start.
      boundaries = [0]
      state = C::GRAPHEME_STATE_INIT
      while boundaries.last < bytes.bytesize
        len, state = C.encoding_grapheme_next(@c_encoding, mode, state, bytes.byteslice(boundaries.last..))
        boundaries << (boundaries.last + len)
      end
      boundaries
    end

    # The number of the grapheme clusters of the whole text `bytes` with the
    # charset of `mode` (`nk_encoding_grapheme_count`): an Integer, one less
    # than the size of `grapheme_boundaries`.
    def grapheme_count(bytes, mode: :compat)
      C.encoding_grapheme_count(@c_encoding, charset_mode(mode), bytes)
    end

    # The methods below ask about a position `pos` (a byte offset) of the whole
    # text `bytes`, one question per call, without a cache: a cache
    # (`nk_grapheme_cache_t`, `nk_grapheme_cache_init`) gives the same answers,
    # and is for a host that asks about many positions of one text.

    # Whether the position `pos` (0 to `bytes.bytesize`) of the text `bytes` is
    # a boundary of the grapheme clusters with the charset of `mode`
    # (`nk_encoding_grapheme_is_boundary`): `true` or `false`. Raises
    # `ArgumentError` for a position out of the text.
    def grapheme_boundary?(bytes, pos, mode: :compat)
      C.encoding_grapheme_is_boundary(@c_encoding, charset_mode(mode), bytes, pos, nil)
    end

    # The first boundary of the grapheme clusters of the text `bytes` after the
    # position `pos`, with the charset of `mode`
    # (`nk_encoding_grapheme_next_boundary`): the end of the cluster at `pos`
    # when `pos` is a boundary, and `bytes.bytesize` when `pos` is it or more.
    def grapheme_next_boundary(bytes, pos, mode: :compat)
      C.encoding_grapheme_next_boundary(@c_encoding, charset_mode(mode), bytes, pos, nil)
    end

    # The last boundary of the grapheme clusters of the text `bytes` before the
    # position `pos` (0 to `bytes.bytesize`), with the charset of `mode`
    # (`nk_encoding_grapheme_prev_boundary`): the head of the cluster that has
    # the character before `pos`, and 0 when `pos` is 0. Raises
    # `ArgumentError` for a position out of the text.
    def grapheme_prev_boundary(bytes, pos, mode: :compat)
      C.encoding_grapheme_prev_boundary(@c_encoding, charset_mode(mode), bytes, pos, nil)
    end

    # The case folding of the code `code` by `case_fold` (a `Naraku::CaseFold`)
    # in the charset of `mode` (`nk_encoding_fold`): an Array of 1 to 3 codes
    # (`NK_MAX_FOLD_LEN`), `[code]` for a code without case folding. A
    # folding to several codes is used only when all of them are in the
    # charset.
    def fold(code, case_fold: CaseFold::DEFAULT, mode: :compat)
      case_fold = case_fold.to_ext
      C.encoding_fold(@c_encoding, charset_mode(mode), case_fold, code)
    end

    # The codes that fold, by `case_fold` (a `Naraku::CaseFold`) in the charset
    # of `mode`, to the head of the sequence of codes `codes`
    # (`nk_encoding_unfold`): an Array of `Naraku::Encoding::UnfoldItem`, each
    # a code and the number of the codes at the head of `codes` that it folds
    # to. With `exact: true`, only the codes that fold to all of `codes`
    # (`nk_encoding_unfold_exact`).
    def unfold(codes, case_fold: CaseFold::DEFAULT, mode: :compat, exact: false)
      case_fold = case_fold.to_ext
      mode = charset_mode(mode)
      items = if exact
                C.encoding_unfold_exact(@c_encoding, mode, case_fold, codes)
              else
                C.encoding_unfold(@c_encoding, mode, case_fold, codes)
              end
      items.map { UnfoldItem.new(folded_len: it[:folded_len], code: it[:code]) }
    end

    # The classes of case folding by `case_fold` (a `Naraku::CaseFold`) in the
    # charset of `mode` (`nk_encoding_fold_classes`): an Array of
    # `Naraku::Encoding::FoldClass`, each the codes that fold to the same
    # codes.
    def fold_classes(case_fold: CaseFold::DEFAULT, mode: :compat)
      case_fold = case_fold.to_ext
      mode = charset_mode(mode)
      raise Error.from_code(C::ERR_INVALID_CASE_FOLD) unless C.case_fold_valid(case_fold)

      # The number of the elements of all the classes, and then the elements:
      # for each class, the number of its folded codes, these codes, the
      # number of the codes that fold to them, and these codes.
      size, = C.encoding_fold_classes(@c_encoding, mode, case_fold, 0)
      _, elements = C.encoding_fold_classes(@c_encoding, mode, case_fold, size)
      classes = []
      i = 0
      while i < elements.size
        folded = elements[i + 1, elements[i]]
        i += 1 + elements[i]
        codes = elements[i + 1, elements[i]]
        i += 1 + elements[i]
        classes << FoldClass.new(folded:, codes:)
      end
      classes
    end

    # Maps the case of the text `bytes` by the operation `op` in the charset
    # of `mode`, by one call of `nk_encoding_case_map`: a
    # `Naraku::Encoding::CaseMapResult`, with the number of the read bytes and
    # the written bytes.
    #
    # `op` (`nk_case_map_op_t`) is `:upcase`, `:downcase`, `:capitalize` or
    # `:swapcase` (as the methods of String of the same names), or `:fold`
    # (the full case folding, as `String#downcase(:fold)`). `locale`
    # (`nk_case_map_locale_t`) is `:none` (the default; no rules of a locale),
    # `:turkic` (the Turkic and Azeri rules for dotted and dotless I),
    # `:lithuanian` (the Lithuanian rules) or `:ascii` (only the ASCII
    # characters are changed). `ArgumentError` for another value of either.
    #
    # `cap` is the capacity of the output; `nil` (the default) takes the bound
    # of `nk_encoding_case_map_bound` for the input, which is enough for the
    # whole input. When the output is full, the result has read less than the
    # input: the next call continues with the rest of the input and `state:`
    # of the result (`state` of the start of a text is 0).
    #
    # Raises `Naraku::Error` for an error of the function (e.g.,
    # `Naraku::ErrorCode::INVALID_BYTE_SEQUENCE` for an invalid or incomplete
    # character of the input; what was read before it is not returned).
    def case_map(op, bytes, locale: :none, cap: nil, mode: :compat, state: 0)
      op = case_map_op(op)
      locale = case_map_locale(locale)
      bytes = bytes.b
      mode = charset_mode(mode)
      cap = C.encoding_case_map_bound(@c_encoding, op, bytes.bytesize) if cap.nil?
      result, state, written = C.encoding_case_map(@c_encoding, mode, op, locale, { bits: state }, bytes, cap)
      raise Error.from_code(result[:error]) unless result[:error] == C::SUCCESS

      CaseMapResult.new(**Members.of(result.except(:error, :written)), bytes: written, state: state[:bits])
    end

    # Maps the case of the code `code` alone, as a text of the code, by the
    # operation `op` with the locale `locale` (as `case_map` takes them) in
    # the charset of `mode` (`nk_encoding_case_map_code`): an Array of 1 to 3
    # codes, `[code]` for a code without the mapping. `:capitalize` maps the
    # code as the first character of a text.
    def case_map_code(op, code, locale: :none, mode: :compat)
      op = case_map_op(op)
      locale = case_map_locale(locale)
      C.encoding_case_map_code(@c_encoding, charset_mode(mode), op, locale, code)
    end

    # Normalizes the text `bytes` to the normalization form `form`
    # (`nk_normalization_form_t`: `:nfc`, `:nfd`, `:nfkc` or `:nfkd`;
    # `ArgumentError` for another value) with the charset of `mode`, by one
    # call of `nk_encoding_normalize`: a
    # `Naraku::Encoding::NormalizeResult`, with the number of the read bytes
    # and the written bytes.
    #
    # `cap` is the capacity of the output; `nil` (the default) takes the bound
    # of `nk_encoding_normalize_bound` for the input, which is enough for the
    # whole input. When the output is full, the result has read less than the
    # input: the next call continues with the rest of the input.
    #
    # Raises `Naraku::Error` for an error of the function (e.g.,
    # `Naraku::ErrorCode::INVALID_BYTE_SEQUENCE` for an invalid or incomplete
    # character of the input, or `Naraku::ErrorCode::UNSUPPORTED_ENCODING` for
    # an encoding without the normalization in the mode; what was read before
    # it is not returned).
    def normalize(form, bytes, cap: nil, mode: :compat)
      form = normalization_form(form)
      mode = charset_mode(mode)
      bytes = bytes_of(bytes)
      cap = C.encoding_normalize_bound(@c_encoding, form, bytes.bytesize) if cap.nil?
      result, written = C.encoding_normalize(@c_encoding, mode, form, bytes, cap)
      raise Error.from_code(result[:error]) unless result[:error] == C::SUCCESS

      NormalizeResult.new(**Members.of(result.except(:error, :written)), bytes: written)
    end

    # Whether `bytes` is in the normalization form `form` (`:nfc`, `:nfd`,
    # `:nfkc` or `:nfkd`) with the charset of `mode`, that is, `normalize`
    # leaves it as it is (`nk_encoding_is_normalized`): `true` or `false`.
    # Raises `Naraku::Error` for the errors of `normalize` (also for an invalid
    # character after a piece that is not normalized).
    def normalized?(form, bytes, mode: :compat)
      form = normalization_form(form)
      C.encoding_is_normalized(@c_encoding, charset_mode(mode), form, bytes)
    end

    # The length of the text `bytes` before the first piece that the
    # normalization to `form` (`:nfc`, `:nfd`, `:nfkc` or `:nfkd`) with the
    # charset of `mode` changes, or `bytes.bytesize` when it changes none
    # (`nk_encoding_normalized_span`): an Integer. It reads `bytes` only up to
    # the end of that piece. Raises `Naraku::Error` for the errors of
    # `normalize` there.
    def normalized_span(form, bytes, mode: :compat)
      form = normalization_form(form)
      C.encoding_normalized_span(@c_encoding, charset_mode(mode), form, bytes)
    end

    # Whether the encoding has an encoding for prism of the same name, that is,
    # whether `nk_prism_encoding_NAME` (`naraku_prism.h`,
    # `naraku/prism_encodings.h`) exists for it: `true` or `false`. The light
    # parser (`Naraku.parse_light`) takes only these encodings.
    def has_prism_encoding? # rubocop:disable Naming/PredicatePrefix
      PRISM_ENCODINGS.key?(self)
    end

    # The encoding for prism of the same name (a `Naraku::C::PrismEncoding`),
    # or `nil` (for `Naraku.parse_light`).
    def prism_encoding = PRISM_ENCODINGS[self] # :nodoc:

    # A String with the name of the encoding, e.g. `#<Naraku::Encoding UTF-8>`.
    def inspect
      "#<Naraku::Encoding #{name}>"
    end

    private

    # Whether the scheme has the flag `flag` (a bit of `nk_scheme_flag_t`).
    def flag?(flag)
      @scheme_info[:flags].anybits?(flag)
    end

    # The text `bytes` as a String: a String as it is, and another object by
    # its implicit conversion (`TypeError` without one), as the functions of
    # `Naraku::C` take a text.
    def bytes_of(bytes)
      bytes.is_a?(String) ? bytes : String.new(bytes)
    end

    # The number of the property of characters `prop`: of a name, by
    # `Encoding.prop_lookup`; a number as it is.
    def char_prop(prop)
      prop.is_a?(String) ? Encoding.prop_lookup(prop) : prop
    end

    # The mode of the charset (`nk_charset_mode_t`) of its name: `:compat` or
    # `:consistent`.
    def charset_mode(mode)
      MODES.fetch(mode) { raise ArgumentError, "invalid mode of the charset: #{mode.inspect}" }
    end

    # The operation of case mapping (`nk_case_map_op_t`) of its name:
    # `:upcase`, `:downcase`, `:capitalize`, `:swapcase` or `:fold`.
    def case_map_op(op)
      CASE_MAP_OPS.fetch(op) { raise ArgumentError, "invalid operation of case mapping: #{op.inspect}" }
    end

    # The locale of case mapping (`nk_case_map_locale_t`) of its name:
    # `:none`, `:turkic`, `:lithuanian` or `:ascii`.
    def case_map_locale(locale)
      CASE_MAP_LOCALES.fetch(locale) { raise ArgumentError, "invalid locale of case mapping: #{locale.inspect}" }
    end

    # The normalization form (`nk_normalization_form_t`) of its name: `:nfc`,
    # `:nfd`, `:nfkc` or `:nfkd`.
    def normalization_form(form)
      NORMALIZATION_FORMS.fetch(form) { raise ArgumentError, "invalid normalization form: #{form.inspect}" }
    end

    # Calls the block with an encoding cache for the call
    # (`nk_encoding_cache_new`), and frees it (`nk_encoding_cache_free`).
    def with_encoding_cache
      cache = C.encoding_cache_new || raise(Error.from_code(C::ERR_MEMORY_ALLOCATION_FAILED))
      begin
        yield cache
      ensure
        C.encoding_cache_free(cache)
      end
    end
  end
end
