# frozen_string_literal: true

module Naraku
  # An encoding: a scheme (how to read bytes) and its charsets (properties of
  # codes). The encodings are the constants of this class, each of an encoding
  # of the C API: there are no other encodings.
  #
  # The methods take a text as a String of its bytes (its encoding is
  # ignored), and a character as its code: a code point of Unicode in a
  # Unicode scheme, and the bytes of the character as a big-endian integer in
  # the others. The methods of the charsets take the charset
  # (`nk_charset_mode_t`) as `mode:`, `:compat` (the default) or
  # `:consistent`.
  class Encoding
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

    CHAR_STATUSES = {
      C::CHAR_VALID => :valid, C::CHAR_INVALID => :invalid, C::CHAR_INCOMPLETE => :incomplete
    }.then { |names| Array.new(names.size) { names.fetch(it) } }.freeze

    RANGE_KINDS = {
      C::RANGE_7BIT => :seven_bit, C::RANGE_VALID => :valid, C::RANGE_BROKEN => :broken
    }.then { |names| Array.new(names.size) { names.fetch(it) } }.freeze

    ENCODE_STATUSES = {
      C::ENCODE_OK => :ok, C::ENCODE_INVALID_CODE => :invalid_code, C::ENCODE_OUT_OF_RANGE => :out_of_range,
      C::ENCODE_NO_ROOM => :no_room
    }.then { |names| Array.new(names.size) { names.fetch(it) } }.freeze

    PROP_KINDS = {
      C::PROP_UNSUPPORTED => :unsupported, C::PROP_STATIC => :static, C::PROP_DERIVED => :derived
    }.then { |names| Array.new(names.size) { names.fetch(it) } }.freeze

    MODES = { compat: C::CHARSET_COMPAT, consistent: C::CHARSET_CONSISTENT }.freeze

    CASE_MAP_OPS = {
      upcase: C::CASE_MAP_UPCASE, downcase: C::CASE_MAP_DOWNCASE, capitalize: C::CASE_MAP_CAPITALIZE,
      swapcase: C::CASE_MAP_SWAPCASE, fold: C::CASE_MAP_FOLD
    }.freeze

    CASE_MAP_LOCALES = {
      none: C::CASE_MAP_LOCALE_NONE, turkic: C::CASE_MAP_LOCALE_TURKIC, lithuanian: C::CASE_MAP_LOCALE_LITHUANIAN,
      ascii: C::CASE_MAP_LOCALE_ASCII
    }.freeze

    NORMALIZATION_FORMS = {
      nfc: C::NORMALIZATION_NFC, nfd: C::NORMALIZATION_NFD, nfkc: C::NORMALIZATION_NFKC, nfkd: C::NORMALIZATION_NFKD
    }.freeze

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

    # A character that `Naraku::Encoding#next_char` reads (`nk_char_t`).
    Char = Data.define(:status, :len, :code, :missing)

    class Char
      ##
      # :attr_reader: status
      #
      # The status of the character (`nk_char_status_t`): `:valid`,
      # `:invalid`, or `:incomplete`.

      ##
      # :attr_reader: len
      #
      # The number of the bytes to advance. For an invalid or incomplete
      # character, the minimum unit of the scheme.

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
      # The kind of the text (`nk_range_kind_t`): `:seven_bit`, `:valid`, or
      # `:broken`.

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
      # The status (`nk_encode_status_t`): `:ok`, `:invalid_code`,
      # `:out_of_range`, or `:no_room`.

      ##
      # :attr_reader: len
      #
      # The number of the written bytes, 0 unless the status is `:ok`; without
      # a capacity, the number of the bytes that the code would take.

      ##
      # :attr_reader: bytes
      #
      # The written bytes, empty unless the status is `:ok`; `nil` without a
      # capacity.
    end

    # A property that a name of `\p{...}` names (`nk_prop_name_t`).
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
      # The number of the property of characters (`nk_char_prop_t`), or `nil`.

      ##
      # :attr_reader: string_prop
      #
      # The number of the property of strings (`nk_string_prop_t`), or `nil`.
    end

    # The characters that a name of `\N{...}` names (`nk_char_name_t`).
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
      # The codes of the characters in the encoding, as an Array.
    end

    # A code that folds to the head of a sequence of codes
    # (`nk_unfold_item_t`).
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

    # A class of case folding: the codes that fold to the same codes.
    FoldClass = Data.define(:folded, :codes)

    class FoldClass
      ##
      # :attr_reader: folded
      #
      # The codes that the codes of the class fold to, as an Array.

      ##
      # :attr_reader: codes
      #
      # The codes that fold to `folded`, other than `folded[0]` itself when
      # `folded` is one code.
    end

    # The result of one call of `Naraku::Encoding#case_map` (`nk_case_map_t`).
    CaseMapResult = Data.define(:read, :bytes, :modified?, :no_room?, :state)

    class CaseMapResult
      ##
      # :attr_reader: read
      #
      # The number of the read bytes, whole characters.

      ##
      # :attr_reader: bytes
      #
      # The written bytes.

      ##
      # :attr_reader: modified?
      #
      # Whether some character of the read bytes was changed.

      ##
      # :attr_reader: no_room?
      #
      # Whether the mapping of the first character did not fit in the output.

      ##
      # :attr_reader: state
      #
      # The state after the read bytes, which the next call takes as `state:`.
    end

    # The result of one call of `Naraku::Encoding#normalize`
    # (`nk_normalize_t`).
    NormalizeResult = Data.define(:read, :bytes, :modified?, :no_room?)

    class NormalizeResult
      ##
      # :attr_reader: read
      #
      # The number of the read bytes, up to a boundary of the normalization.

      ##
      # :attr_reader: bytes
      #
      # The written bytes.

      ##
      # :attr_reader: modified?
      #
      # Whether some character of the read bytes was changed.

      ##
      # :attr_reader: no_room?
      #
      # Whether the normalization of the first piece did not fit in the output.
    end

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
      # ---- Korean
      EUC_KR: 'EUC-KR',
      CP949: 'CP949',
      # ---- Simplified Chinese
      GB2312: 'GB2312',
      GB12345: 'GB12345',
      GBK: 'GBK',
      GB18030: 'GB18030',
      # ---- Traditional Chinese
      BIG5: 'Big5',
      CP950: 'CP950',
      BIG5_HKSCS: 'Big5-HKSCS',
      CP951: 'CP951',
      BIG5_UAO: 'Big5-UAO',
      EUC_TW: 'EUC-TW',
      # ---- Special
      MAC_JAPANESE: 'MacJapanese',
      EMACS_MULE: 'Emacs-Mule',
      STATELESS_ISO_2022_JP: 'stateless-ISO-2022-JP',
      STATELESS_ISO_2022_JP_KDDI: 'stateless-ISO-2022-JP-KDDI',
      # ---- Single-byte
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

    # The name of the encoding.
    attr_reader :name

    # The encoding of the C API (a `Naraku::C::Encoding`).
    attr_reader :c_encoding

    def initialize(c_encoding, name)
      @c_encoding = c_encoding
      @name = name
      @c_scheme = C.encoding_t(c_encoding)[:scheme]
      @scheme_info = SCHEME_INFOS.fetch(@c_scheme)
    end

    def self.new(c_encoding, name) = super.freeze
    private_class_method :new

    # The encodings of Naraku (`nk_encoding_NAME`).
    C::Encoding.constants.each { const_set(it, new(C::Encoding.const_get(it), NAMES.fetch(it).freeze)) }

    PRISM_ENCODINGS = C::PrismEncoding.constants.to_h { [const_get(it), C::PrismEncoding.const_get(it)] }.freeze
    private_constant :PRISM_ENCODINGS

    # The number of the property of characters that the name `name` of
    # `\p{...}` names (`nk_prop_lookup`). Raises `Naraku::Error` for an
    # unknown name, also for the name of a property of strings.
    def self.prop_lookup(name)
      C.prop_lookup(name)
    end

    # The property of characters or of strings that the name `name` of
    # `\p{...}` names (`nk_prop_name_lookup`). Raises `Naraku::Error` for an
    # unknown name.
    def self.prop_name_lookup(name)
      prop = C.prop_name_lookup(name)
      if prop[:kind] == C::PROP_NAME_CHAR
        PropName.new(kind: :char, char_prop: prop[:char_prop], string_prop: nil)
      else
        PropName.new(kind: :string, char_prop: nil, string_prop: prop[:string_prop])
      end
    end

    # Whether the code point `code` is uppercase or titlecase in the version
    # `unicode_version` of Unicode (`nk_unicode_is_upper_or_titlecase`). A
    # version out of `UNICODE_OLDEST_VERSION` to `UNICODE_VERSION` is answered
    # as the nearest one.
    def self.unicode_upper_or_titlecase?(code, unicode_version: UNICODE_VERSION)
      C.unicode_is_upper_or_titlecase(code, unicode_version)
    end

    # The scheme of the encoding (`nk_scheme_t`), as a Symbol.
    def scheme
      SCHEMES[@c_scheme]
    end

    # The minimum length of a character of the scheme, in bytes.
    def min_len
      @scheme_info[:min_len]
    end

    # The maximum length of a character of the scheme, in bytes.
    def max_len
      @scheme_info[:max_len]
    end

    # A first byte below it is a single-byte character of the scheme.
    # `single_byte_char?` tells all of them.
    def single_byte_below
      @scheme_info[:single_byte_below]
    end

    # Whether the bytes 0x00..0x7F are the ASCII characters in the scheme
    # (`NK_SCHEME_FLAG_ASCII_COMPATIBLE`).
    def ascii_compatible?
      flag?(C::SCHEME_FLAG_ASCII_COMPATIBLE)
    end

    # Whether the codes of the scheme are the code points of Unicode
    # (`NK_SCHEME_FLAG_UNICODE_CODES`).
    def unicode?
      flag?(C::SCHEME_FLAG_UNICODE_CODES)
    end

    # Whether all the characters of the scheme have the same length
    # (`NK_SCHEME_FLAG_FIXED_WIDTH`).
    def fixed_width?
      flag?(C::SCHEME_FLAG_FIXED_WIDTH)
    end

    # Whether the bytes near a position decide the head of the character there
    # in the scheme (`NK_SCHEME_FLAG_SELF_SYNC`).
    def self_sync?
      flag?(C::SCHEME_FLAG_SELF_SYNC)
    end

    # Whether finding the head of a character needs the parity from the start
    # of the text in the scheme (`NK_SCHEME_FLAG_BACK_NEEDS_START`).
    def back_needs_start?
      flag?(C::SCHEME_FLAG_BACK_NEEDS_START)
    end

    # Whether finding the head of a character may scan back to the start of
    # the text in the scheme (`NK_SCHEME_FLAG_BACK_LINEAR`).
    def back_linear?
      flag?(C::SCHEME_FLAG_BACK_LINEAR)
    end

    # Whether the scheme is declared but not implemented yet
    # (`NK_SCHEME_FLAG_UNIMPLEMENTED`).
    def unimplemented?
      flag?(C::SCHEME_FLAG_UNIMPLEMENTED)
    end

    # Whether, with the compat charset, `\p{...}` accepts the names of the
    # Japanese scripts besides the POSIX ones
    # (`NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES`).
    def compat_jis_script_names?
      flag?(C::SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES)
    end

    # Whether the byte `byte` is a single-byte character by itself in the
    # scheme (`nk_scheme_info_is_single_byte_char`). They are not always the
    # bytes below `single_byte_below`, as the single-byte katakana of
    # Shift_JIS.
    def single_byte_char?(byte)
      C.scheme_info_is_single_byte_char(@scheme_info, byte)
    end

    # Whether the byte `byte` can be a byte other than the first byte of a
    # character in the scheme (`nk_scheme_can_be_non_first_byte`).
    def can_be_non_first_byte?(byte)
      C.scheme_can_be_non_first_byte(@c_scheme, byte)
    end

    # The character at the head of the text `bytes` (`nk_scheme_next`).
    def next_char(bytes)
      char = C.scheme_next(@c_scheme, bytes)
      Char.new(status: CHAR_STATUSES[char[:status]], len: char[:len], code: char[:code], missing: char[:missing])
    end

    # Whether all the characters of the text `bytes` are valid, and where the
    # first one that is not is (`nk_scheme_scan`).
    def scan(bytes)
      result = C.scheme_scan(@c_scheme, bytes)
      ScanResult.new(kind: RANGE_KINDS[result[:kind]], first_invalid: result[:first_invalid])
    end

    # The number of the characters of the text `bytes`, an invalid unit
    # counted as one character (`nk_scheme_count`).
    def count(bytes)
      C.scheme_count(@c_scheme, bytes)
    end

    # The offset of the character at the index `index` of the text `bytes`,
    # as `count` counts them (`nk_scheme_offset_of`).
    def offset_of(bytes, index)
      C.scheme_offset_of(@c_scheme, bytes, index)
    end

    # The length of the maximal invalid subpart at the head of the text
    # `bytes`, as `String#scrub` replaces it, or 0 when the character there is
    # valid (`nk_scheme_invalid_span`).
    def invalid_span(bytes)
      C.scheme_invalid_span(@c_scheme, bytes)
    end

    # The offset of the head of the character that covers the byte at the
    # position `pos` of the text `bytes` (`nk_scheme_char_head`). For a broken
    # text, it may not agree with the characters that `next_char` reads.
    def char_head(bytes, pos)
      C.scheme_char_head(@c_scheme, bytes, pos)
    end

    # Encodes the code `code` into a buffer of `cap` bytes, and tells how it
    # went (`nk_scheme_encode`). With `cap` `nil`, nothing is written.
    def encode_with_status(code, cap: C::SCHEME_MAX_CHAR_LEN)
      result, bytes = C.scheme_encode(@c_scheme, code, cap)
      EncodeResult.new(status: ENCODE_STATUSES[result[:status]], len: result[:written], bytes:)
    end

    # The bytes of the character of the code `code` (`nk_scheme_encode`).
    # Raises `Naraku::Error` when the scheme cannot encode the code.
    def encode(code)
      result = encode_with_status(code)
      raise Naraku::Error, "cannot encode #{code}: #{result.status}" unless result.status == :ok

      result.bytes
    end

    # How the charset of `mode` has the property of characters `prop`, a name
    # or its number (`nk_encoding_prop_kind`): `:unsupported`, `:static` or
    # `:derived`. Raises `Naraku::Error` for an unknown name.
    def prop_kind(prop, mode: :compat)
      char_prop = char_prop(prop)
      PROP_KINDS[C.encoding_prop_kind(@c_encoding, charset_mode(mode), char_prop)]
    end

    # Whether the code `code` has the property of characters `prop` in the
    # charset of `mode` (`nk_encoding_has`).
    def has?(code, prop, mode: :compat)
      char_prop = char_prop(prop)
      C.encoding_has(@c_encoding, charset_mode(mode), code, char_prop)
    end

    # Whether the code `code` begins a constant name of Ruby with the charset
    # of `mode` (`nk_encoding_starts_constant`). Only the Unicode charset uses
    # `unicode_version`.
    def starts_constant?(code, mode: :compat, unicode_version: UNICODE_VERSION)
      C.encoding_starts_constant(@c_encoding, charset_mode(mode), code, unicode_version)
    end

    # The codes that have the property of characters `prop` in the charset of
    # `mode`, as a frozen Array of inclusive Ranges
    # (`nk_encoding_prop_ranges_cached`). Raises `Naraku::Error` for a
    # property that the charset does not have.
    def prop_ranges(prop, mode: :compat)
      char_prop = char_prop(prop)
      mode = charset_mode(mode)
      with_encoding_cache do |cache|
        C.encoding_prop_ranges_cached(@c_encoding, mode, char_prop, cache)
      end
    end

    # The characters that the name `name` of `\N{...}` names, with the charset
    # of `mode` (`nk_encoding_char_name_lookup`). Raises `Naraku::Error` for
    # an unknown name, for a character without a code in the charset, and for
    # a charset without the names.
    def char_name_lookup(name, mode: :compat)
      char_name = C.encoding_char_name_lookup(@c_encoding, charset_mode(mode), name)
      CharName.new(kind: char_name[:kind] == C::CHAR_NAME_CHAR ? :char : :sequence, codes: C.char_name_strings(char_name).first)
    end

    # How the charset of `mode` has the property of strings `string_prop`
    # (`nk_encoding_string_prop_kind`), as `prop_kind` tells it.
    def string_prop_kind(string_prop, mode: :compat)
      PROP_KINDS[C.encoding_string_prop_kind(@c_encoding, charset_mode(mode), string_prop)]
    end

    # The strings of the property of strings `string_prop` in the charset of
    # `mode`, as arrays of codes (`nk_encoding_string_prop_strings_cached`).
    # Raises `Naraku::Error` for a property that the charset does not have.
    def string_prop_strings(string_prop, mode: :compat)
      mode = charset_mode(mode)
      with_encoding_cache do |cache|
        C.encoding_string_prop_strings_cached(@c_encoding, mode, string_prop, cache)
      end
    end

    # The boundaries of the grapheme clusters of the whole text `bytes` with
    # the charset of `mode` (`nk_encoding_grapheme_next`).
    def grapheme_boundaries(bytes, mode: :compat)
      mode = charset_mode(mode)
      bytes = bytes_of(bytes)
      boundaries = [0]
      state = C::GRAPHEME_STATE_INIT
      while boundaries.last < bytes.bytesize
        len, state = C.encoding_grapheme_next(@c_encoding, mode, state, bytes.byteslice(boundaries.last..))
        boundaries << (boundaries.last + len)
      end
      boundaries
    end

    # The number of the grapheme clusters of the whole text `bytes` with the
    # charset of `mode` (`nk_encoding_grapheme_count`).
    def grapheme_count(bytes, mode: :compat)
      C.encoding_grapheme_count(@c_encoding, charset_mode(mode), bytes)
    end

    # The methods below ask about a position of the whole text, without a
    # cache.

    # Whether the position `pos` of the text `bytes` is a boundary of the
    # grapheme clusters with the charset of `mode`
    # (`nk_encoding_grapheme_is_boundary`).
    def grapheme_boundary?(bytes, pos, mode: :compat)
      C.encoding_grapheme_is_boundary(@c_encoding, charset_mode(mode), bytes, pos, nil)
    end

    # The first boundary of the grapheme clusters of the text `bytes` after the
    # position `pos`, with the charset of `mode`
    # (`nk_encoding_grapheme_next_boundary`).
    def grapheme_next_boundary(bytes, pos, mode: :compat)
      C.encoding_grapheme_next_boundary(@c_encoding, charset_mode(mode), bytes, pos, nil)
    end

    # The last boundary of the grapheme clusters of the text `bytes` before the
    # position `pos`, with the charset of `mode`
    # (`nk_encoding_grapheme_prev_boundary`).
    def grapheme_prev_boundary(bytes, pos, mode: :compat)
      C.encoding_grapheme_prev_boundary(@c_encoding, charset_mode(mode), bytes, pos, nil)
    end

    # The case folding of the code `code` by `case_fold` in the charset of
    # `mode` (`nk_encoding_fold`), as an Array of codes. A folding to several
    # codes is used only when all of them are in the charset.
    def fold(code, case_fold: CaseFold::DEFAULT, mode: :compat)
      case_fold = case_fold.to_ext
      C.encoding_fold(@c_encoding, charset_mode(mode), case_fold, code)
    end

    # The codes that fold, by `case_fold` in the charset of `mode`, to the head
    # of the sequence of codes `codes` (`nk_encoding_unfold`). With
    # `exact: true`, only the codes that fold to all of `codes`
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

    # The classes of case folding by `case_fold` in the charset of `mode`
    # (`nk_encoding_fold_classes`).
    def fold_classes(case_fold: CaseFold::DEFAULT, mode: :compat)
      case_fold = case_fold.to_ext
      mode = charset_mode(mode)
      raise Error.from_code(C::ERR_INVALID_CASE_FOLD) unless C.case_fold_valid(case_fold)

      # Each class is the number of its folded codes, these codes, the number
      # of the codes that fold to them, and these codes.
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
    # of `mode`, by one call of `nk_encoding_case_map`.
    #
    # `op` (`nk_case_map_op_t`) is `:upcase`, `:downcase`, `:capitalize`,
    # `:swapcase` or `:fold`. `locale` (`nk_case_map_locale_t`) is `:none`,
    # `:turkic`, `:lithuanian` or `:ascii`.
    #
    # `cap` is the capacity of the output; `nil` takes one enough for the
    # whole input. When the output is full, the next call continues with the rest of
    # the input and `state:` of the result.
    #
    # Raises `Naraku::Error` for an error of the function.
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

    # Maps the case of the code `code` alone, as `case_map` maps a text of the
    # code (`nk_encoding_case_map_code`), as an Array of codes.
    def case_map_code(op, code, locale: :none, mode: :compat)
      op = case_map_op(op)
      locale = case_map_locale(locale)
      C.encoding_case_map_code(@c_encoding, charset_mode(mode), op, locale, code)
    end

    # Normalizes the text `bytes` to the normalization form `form` (`:nfc`,
    # `:nfd`, `:nfkc` or `:nfkd`) with the charset of `mode`, by one call of
    # `nk_encoding_normalize`.
    #
    # `cap` is the capacity of the output; `nil` takes one enough for the
    # whole input. When the output is full, the next call continues with the rest of
    # the input.
    #
    # Raises `Naraku::Error` for an error of the function.
    def normalize(form, bytes, cap: nil, mode: :compat)
      form = normalization_form(form)
      mode = charset_mode(mode)
      bytes = bytes_of(bytes)
      cap = C.encoding_normalize_bound(@c_encoding, form, bytes.bytesize) if cap.nil?
      result, written = C.encoding_normalize(@c_encoding, mode, form, bytes, cap)
      raise Error.from_code(result[:error]) unless result[:error] == C::SUCCESS

      NormalizeResult.new(**Members.of(result.except(:error, :written)), bytes: written)
    end

    # Whether `normalize` leaves `bytes` as it is (`nk_encoding_is_normalized`).
    # Raises `Naraku::Error` for the errors of `normalize`.
    def normalized?(form, bytes, mode: :compat)
      form = normalization_form(form)
      C.encoding_is_normalized(@c_encoding, charset_mode(mode), form, bytes)
    end

    # The length of the text `bytes` before the first piece that `normalize`
    # changes (`nk_encoding_normalized_span`). Raises `Naraku::Error` for the
    # errors of `normalize` there.
    def normalized_span(form, bytes, mode: :compat)
      form = normalization_form(form)
      C.encoding_normalized_span(@c_encoding, charset_mode(mode), form, bytes)
    end

    # Whether the encoding has an encoding for prism of the same name
    # (`nk_prism_encoding_NAME`). The light parser takes only these encodings.
    def has_prism_encoding? # rubocop:disable Naming/PredicatePrefix
      PRISM_ENCODINGS.key?(self)
    end

    def prism_encoding = PRISM_ENCODINGS[self] # :nodoc:

    # A String with the name of the encoding.
    def inspect
      "#<Naraku::Encoding #{name}>"
    end

    private

    def flag?(flag)
      @scheme_info[:flags].anybits?(flag)
    end

    def bytes_of(bytes)
      bytes.is_a?(String) ? bytes : String.new(bytes)
    end

    def char_prop(prop)
      prop.is_a?(String) ? Encoding.prop_lookup(prop) : prop
    end

    def charset_mode(mode)
      MODES.fetch(mode) { raise ArgumentError, "invalid mode of the charset: #{mode.inspect}" }
    end

    def case_map_op(op)
      CASE_MAP_OPS.fetch(op) { raise ArgumentError, "invalid operation of case mapping: #{op.inspect}" }
    end

    def case_map_locale(locale)
      CASE_MAP_LOCALES.fetch(locale) { raise ArgumentError, "invalid locale of case mapping: #{locale.inspect}" }
    end

    def normalization_form(form)
      NORMALIZATION_FORMS.fetch(form) { raise ArgumentError, "invalid normalization form: #{form.inspect}" }
    end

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
