# frozen_string_literal: true

module Naraku
  # An encoding: a scheme (how to read bytes) and its charsets (properties of
  # codes). See `include/naraku/scheme.h` and `include/naraku/encoding.h`.
  #
  # The methods take a text as a String of its bytes (its encoding is
  # ignored), and a character as its code, an Integer: a code point of Unicode
  # in a Unicode scheme, and the bytes of the character as a big-endian
  # integer in the others (e.g. `0x82A0` for U+3042 in Shift_JIS). The methods
  # of the charsets take the charset as `mode:`, a key of `MODES`.
  class Encoding
    # The names of the schemes (`nk_scheme_t`) by their values: the scheme of
    # the value `i` is `SCHEMES[i]`, as `scheme` gives it and
    # `Encoding.scheme_info` takes it.
    # rubocop:disable Naming/VariableNumber
    SCHEMES = {
      C::SCHEME_SINGLE_BYTE => :single_byte, C::SCHEME_US_ASCII => :us_ascii, C::SCHEME_UTF_8 => :utf_8,
      C::SCHEME_WTF_8 => :wtf_8, C::SCHEME_CESU_8 => :cesu_8, C::SCHEME_UTF_16LE => :utf_16le,
      C::SCHEME_UTF_16BE => :utf_16be, C::SCHEME_WTF_16LE => :wtf_16le, C::SCHEME_WTF_16BE => :wtf_16be,
      C::SCHEME_UTF_32LE => :utf_32le, C::SCHEME_UTF_32BE => :utf_32be, C::SCHEME_SHIFT_JIS => :shift_jis,
      C::SCHEME_EUC_JP => :euc_jp, C::SCHEME_EUC_KR => :euc_kr, C::SCHEME_EUC_TW => :euc_tw, C::SCHEME_BIG5 => :big5,
      C::SCHEME_BIG5_HKSCS => :big5_hkscs, C::SCHEME_BIG5_UAO => :big5_uao, C::SCHEME_GBK => :gbk,
      C::SCHEME_CP949 => :cp949, C::SCHEME_GB18030 => :gb18030, C::SCHEME_EMACS_MULE => :emacs_mule
    }.then { |names| Array.new(names.size) { names.fetch(it) } }.freeze
    # rubocop:enable Naming/VariableNumber

    # The statuses of a character that `next_char` reads (`nk_char_status_t`)
    # by their values: `:valid`, `:invalid` and `:incomplete` (the bytes end in
    # the middle of a character that is valid so far).
    CHAR_STATUSES = {
      C::CHAR_VALID => :valid, C::CHAR_INVALID => :invalid, C::CHAR_INCOMPLETE => :incomplete
    }.then { |names| Array.new(names.size) { names.fetch(it) } }.freeze

    # The kinds of a text that `scan` tells (`nk_range_kind_t`) by their
    # values: `:seven_bit` (all the bytes are ASCII characters, only in an
    # ASCII-compatible scheme), `:valid` (all the characters are valid) and
    # `:broken` (a character is invalid or incomplete).
    RANGE_KINDS = {
      C::RANGE_7BIT => :seven_bit, C::RANGE_VALID => :valid, C::RANGE_BROKEN => :broken
    }.then { |names| Array.new(names.size) { names.fetch(it) } }.freeze

    # The statuses of `encode_with_status` (`nk_encode_status_t`) by their
    # values: `:ok`, `:invalid_code` (the code is not a character of the
    # scheme, e.g. a surrogate in UTF-8), `:out_of_range` (the code is out of
    # the range of the scheme, e.g. above U+10FFFF in UTF-8) and `:no_room`
    # (the capacity is smaller than the length; nothing is written).
    ENCODE_STATUSES = {
      C::ENCODE_OK => :ok, C::ENCODE_INVALID_CODE => :invalid_code, C::ENCODE_OUT_OF_RANGE => :out_of_range,
      C::ENCODE_NO_ROOM => :no_room
    }.then { |names| Array.new(names.size) { names.fetch(it) } }.freeze

    # How a charset has a property (`nk_prop_kind_t`) by their values, as
    # `prop_kind` and `string_prop_kind` tell it: `:unsupported` (the charset
    # does not have it), `:static` (the charset has a table of it) and
    # `:derived` (derived from the data of Unicode through the mapping of the
    # codes, in the consistent charset of a non-Unicode encoding).
    PROP_KINDS = {
      C::PROP_UNSUPPORTED => :unsupported, C::PROP_STATIC => :static, C::PROP_DERIVED => :derived
    }.then { |names| Array.new(names.size) { names.fetch(it) } }.freeze

    # The charsets of an encoding (`nk_charset_mode_t`) by their names, the
    # values of `mode:`: `:compat`, the compat charset (the default), and
    # `:consistent`, the consistent charset (as under `(*unicode_consistent)`).
    MODES = { compat: C::CHARSET_COMPAT, consistent: C::CHARSET_CONSISTENT }.freeze

    # The number of the schemes (`NK_SCHEME_COUNT`), the size of `SCHEMES`.
    SCHEME_COUNT = C::SCHEME_COUNT

    # The maximum length of a character in any scheme, in bytes
    # (`NK_SCHEME_MAX_CHAR_LEN`), the default capacity of `encode_with_status`.
    MAX_CHAR_LEN = C::SCHEME_MAX_CHAR_LEN

    # The maximum number of the codes that a code folds to (`NK_MAX_FOLD_LEN`),
    # the largest size of the result of `fold` and of the codes of `unfold`.
    MAX_FOLD_LEN = C::MAX_FOLD_LEN

    # The version of Unicode of the Unicode charset (`NK_UNICODE_VERSION`), as
    # `(major << 16) | (minor << 8) | update`.
    UNICODE_VERSION = C::UNICODE_VERSION

    # The oldest version of Unicode that `Encoding.unicode_upper_or_titlecase?`
    # and `starts_constant?` answer for (`NK_UNICODE_OLDEST_VERSION`), in the
    # form of `UNICODE_VERSION`.
    UNICODE_OLDEST_VERSION = C::UNICODE_OLDEST_VERSION

    # The bit of `flags` set when the bytes 0x00..0x7F are the ASCII characters
    # (`NK_SCHEME_FLAG_ASCII_COMPATIBLE`, `ascii_compatible?`).
    FLAG_ASCII_COMPATIBLE = C::SCHEME_FLAG_ASCII_COMPATIBLE

    # The bit of `flags` set when the codes are the code points of Unicode
    # (`NK_SCHEME_FLAG_UNICODE_CODES`, `unicode?`).
    FLAG_UNICODE_CODES = C::SCHEME_FLAG_UNICODE_CODES

    # The bit of `flags` set when all the characters have the same length
    # (`NK_SCHEME_FLAG_FIXED_WIDTH`, `fixed_width?`).
    FLAG_FIXED_WIDTH = C::SCHEME_FLAG_FIXED_WIDTH

    # The bit of `flags` set when the bytes near a position decide the head of
    # the character there (`NK_SCHEME_FLAG_SELF_SYNC`, `self_sync?`).
    FLAG_SELF_SYNC = C::SCHEME_FLAG_SELF_SYNC

    # The bit of `flags` set when the head of a character needs the parity from
    # the start of the text, e.g. in UTF-16 (`NK_SCHEME_FLAG_BACK_NEEDS_START`).
    FLAG_BACK_NEEDS_START = C::SCHEME_FLAG_BACK_NEEDS_START

    # The bit of `flags` set when finding the head of a character may scan back
    # to the start of the text, e.g. in Shift_JIS (`NK_SCHEME_FLAG_BACK_LINEAR`,
    # `back_linear?`).
    FLAG_BACK_LINEAR = C::SCHEME_FLAG_BACK_LINEAR

    # The bit of `flags` set when the scheme is declared but not implemented
    # yet (`NK_SCHEME_FLAG_UNIMPLEMENTED`).
    FLAG_UNIMPLEMENTED = C::SCHEME_FLAG_UNIMPLEMENTED

    # The bit of `flags` set when, with the compat charset, `\p{...}` accepts
    # the names of the Japanese scripts (Latin, Greek, Cyrillic, Hiragana,
    # Katakana and Han) besides the POSIX ones, as in Shift_JIS and EUC-JP
    # (`NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES`).
    FLAG_COMPAT_JIS_SCRIPT_NAMES = C::SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES

    # The information of the schemes (`nk_scheme_info_t`) by their values.
    SCHEME_INFOS = SCHEMES.each_index.map { C.scheme_info(it).freeze }.freeze
    private_constant :SCHEME_INFOS

    # The encodings for prism (`Naraku::C::PrismEncoding`) by the encodings of
    # the same names.
    PRISM_ENCODINGS = C::PrismEncoding.constants.to_h { [const_get(it), C::PrismEncoding.const_get(it)] }.freeze
    private_constant :PRISM_ENCODINGS

    # The name of the encoding (e.g., `"UTF-8"`).
    attr_reader :name

    # The number of the property of characters (`nk_char_prop_t`) that the name
    # `name` (as in `\p{...}`) names (`nk_prop_lookup`): an Integer. The name is
    # matched ignoring ASCII case, `_`, `-` and white space. Raises
    # `Naraku::Error` for an unknown name, also for the name of a property of
    # strings (`Encoding.prop_name_lookup` finds both).
    def self.prop_lookup(name)
      err, char_prop = C.prop_lookup(name)
      raise Error.from_code(err) unless err == C::SUCCESS

      char_prop
    end

    # Returns `[:char, char_prop]` for a property of characters, or
    # `[:string, string_prop]` for a property of strings (`nk_prop_name_lookup`).
    def self.prop_name_lookup(name)
      err, prop = C.prop_name_lookup(name)
      raise Error.from_code(err) unless err == C::SUCCESS

      prop[:kind] == C::PROP_NAME_CHAR ? [:char, prop[:char_prop]] : [:string, prop[:string_prop]]
    end

    # Returns `[min_len, max_len, single_byte_below, flags]` of a scheme.
    def self.scheme_info(scheme)
      info = SCHEME_INFOS[SCHEMES.index(scheme) || raise(ArgumentError, "unknown scheme: #{scheme}")]
      info.values_at(:min_len, :max_len, :single_byte_below, :flags)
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

    private_class_method :_unicode_upper_or_titlecase?

    # The scheme of the encoding, as a Symbol of `SCHEMES` (e.g. `:utf_8`).
    def scheme
      SCHEMES[c_scheme]
    end

    # The minimum length of a character of the scheme, in bytes (as
    # `Encoding.scheme_info` gives it).
    def min_len
      Encoding.scheme_info(scheme)[0]
    end

    # The maximum length of a character of the scheme, in bytes (as
    # `Encoding.scheme_info` gives it).
    def max_len
      Encoding.scheme_info(scheme)[1]
    end

    # The bound of the single-byte characters of the scheme: a first byte
    # below it is a single-byte character (0x80, 0x100 or 0; as
    # `Encoding.scheme_info` gives it). `single_byte_char?` tells all of them.
    def single_byte_below
      Encoding.scheme_info(scheme)[2]
    end

    # The flags of the scheme (`nk_scheme_flag_t`), as an Integer of the bits
    # `FLAG_*` (as `Encoding.scheme_info` gives it).
    def flags
      Encoding.scheme_info(scheme)[3]
    end

    # Whether the bytes 0x00..0x7F are the ASCII characters in the scheme
    # (`FLAG_ASCII_COMPATIBLE` of `flags`): `true` or `false`.
    def ascii_compatible?
      flags.anybits?(FLAG_ASCII_COMPATIBLE)
    end

    # Whether the codes of the scheme are the code points of Unicode
    # (`FLAG_UNICODE_CODES` of `flags`): `true` or `false`.
    def unicode?
      flags.anybits?(FLAG_UNICODE_CODES)
    end

    # Whether all the characters of the scheme have the same length
    # (`FLAG_FIXED_WIDTH` of `flags`): `true` or `false`.
    def fixed_width?
      flags.anybits?(FLAG_FIXED_WIDTH)
    end

    # Whether the bytes near a position decide the head of the character there
    # in the scheme (`FLAG_SELF_SYNC` of `flags`): `true` or `false`.
    def self_sync?
      flags.anybits?(FLAG_SELF_SYNC)
    end

    # Whether finding the head of a character (`char_head`) may scan back to
    # the start of the text in the scheme, e.g. in Shift_JIS
    # (`FLAG_BACK_LINEAR` of `flags`): `true` or `false`.
    def back_linear?
      flags.anybits?(FLAG_BACK_LINEAR)
    end

    # Whether the byte `byte` (0 to 255) is a single-byte character by itself in
    # the scheme (`nk_scheme_info_is_single_byte_char`): `true` or `false`. They
    # are not always the bytes below `single_byte_below`: in Shift_JIS,
    # 0xA1..0xDF (the single-byte katakana) are also single-byte characters.
    # Raises `ArgumentError` for another value of `byte`.
    def single_byte_char?(byte)
      C.scheme_info_is_single_byte_char(SCHEME_INFOS[c_scheme], byte)
    end

    # Whether the byte `byte` (0 to 255) can be a byte other than the first byte
    # of a character (a continuation byte or a trail byte) in the scheme
    # (`nk_scheme_can_be_non_first_byte`): `true` or `false`. For example,
    # 0x80..0xBF in UTF-8, and 0x40..0x7E and 0x80..0xFC in Shift_JIS; always
    # `false` in the single-byte schemes. Raises `ArgumentError` for another
    # value of `byte`.
    def can_be_non_first_byte?(byte)
      C.scheme_can_be_non_first_byte(c_scheme, byte)
    end

    # Returns `[status, len, code, missing]`.
    def next_char(bytes)
      char = C.scheme_next(c_scheme, bytes)
      [CHAR_STATUSES[char[:status]], char[:len], char[:code], char[:missing]]
    end

    # Returns `[code, len]`.
    def next_valid(bytes)
      C.scheme_next_valid(c_scheme, bytes)
    end

    # Returns `[kind, first_invalid]`.
    def scan(bytes)
      result = C.scheme_scan(c_scheme, bytes)
      [RANGE_KINDS[result[:kind]], result[:first_invalid]]
    end

    # The number of the characters of the text `bytes`, an invalid unit (as
    # `next_char` reads it) counted as one character (`nk_scheme_count`): an
    # Integer.
    def count(bytes)
      C.scheme_count(c_scheme, bytes)
    end

    # The offset of the character at the index `index` (from 0) of the text
    # `bytes`, the characters counted as `count` counts them
    # (`nk_scheme_offset_of`), or `bytes.bytesize` when the text has `index`
    # characters or less.
    def offset_of(bytes, index)
      C.scheme_offset_of(c_scheme, bytes, index)
    end

    # `count` for a text whose characters are all valid (`nk_scheme_count_valid`).
    # The result for a text with an invalid or incomplete character is not
    # specified.
    def count_valid(bytes)
      C.scheme_count_valid(c_scheme, bytes)
    end

    # `offset_of` for a text whose characters are all valid
    # (`nk_scheme_offset_of_valid`). The result for a text with an invalid or
    # incomplete character is not specified, but is at most `bytes.bytesize`.
    def offset_of_valid(bytes, index)
      C.scheme_offset_of_valid(c_scheme, bytes, index)
    end

    # The length of the maximal invalid subpart at the head of the text `bytes`
    # (as `String#scrub` replaces it), or 0 when the character there is valid
    # (`nk_scheme_invalid_span`): the longest prefix that can still be the start
    # of a valid character, or 1 when there is no such prefix. Raises
    # `ArgumentError` for an empty `bytes`.
    def invalid_span(bytes)
      C.scheme_invalid_span(c_scheme, bytes)
    end

    # The offset of the head of the character that covers the byte at the
    # position `pos` of the text `bytes` (`nk_scheme_char_head`): the start of
    # the sequence that its first byte declares (which may be invalid or cut off
    # by the end), and `bytes.bytesize` when `pos` is it. For a broken text, it
    # may not agree with the characters that `next_char` reads. Raises
    # `ArgumentError` for a position beyond the text.
    def char_head(bytes, pos)
      C.scheme_char_head(c_scheme, bytes, pos)
    end

    # :call-seq:
    #   char_head_cached(cache, pos)
    #
    # `char_head` of the text of the cache `cache` (a
    # `Naraku::Encoding::HeadCache`) at the position `pos`, with the cache for a
    # scheme with `FLAG_BACK_LINEAR` (`nk_scheme_char_head_cached`); a position
    # beyond the storage of the cache is answered without it. A cache is for one
    # scheme, the one of the encoding that first uses it: the encodings of the
    # same scheme (`scheme`) may share it. Raises `ArgumentError` for a position
    # beyond the text, and when the cache is of another scheme.
    def char_head_cached(cache, pos)
      # The text of what is not a cache is `nil`: the function refuses the cache first.
      C.scheme_char_head_cached(c_scheme, cache.instance_variable_get(:@bytes), pos, cache)
    end

    # Returns `[status, bytes]`, or `[status, len]` if `cap` is `nil`.
    def encode_with_status(code, cap = MAX_CHAR_LEN)
      result, bytes = C.scheme_encode(c_scheme, code, cap)
      [ENCODE_STATUSES[result[:status]], bytes || result[:len]]
    end

    # The bytes of the character of the code `code`, as a String (ASCII-8BIT),
    # by `encode_with_status` (`nk_scheme_encode`). Raises `Naraku::Error`
    # when the scheme cannot encode the code (the status is not `:ok`).
    def encode(code)
      status, bytes = encode_with_status(code)
      raise Naraku::Error, "cannot encode #{code}: #{status}" unless status == :ok

      bytes
    end

    # How the charset of `mode` has the property of characters `prop`, a name
    # (as `Encoding.prop_lookup` takes it) or its number: one of `PROP_KINDS`
    # (`nk_encoding_prop_kind`). `:unsupported` also for a number that is not
    # a property of characters. Raises `Naraku::Error` for an unknown name.
    def prop_kind(prop, mode: :compat)
      char_prop = char_prop(prop)
      PROP_KINDS[C.encoding_prop_kind(self, MODES.fetch(mode), char_prop)]
    end

    # Whether the code `code` has the property of characters `prop` (a name or
    # a number, as `prop_kind` takes it) in the charset of `mode`
    # (`nk_encoding_has`): `true` or `false`, and `false` when the charset
    # does not have the property.
    def has?(code, prop, mode: :compat)
      char_prop = char_prop(prop)
      C.encoding_has(self, MODES.fetch(mode), code, char_prop)
    end

    # Whether the code `code` begins a constant name of Ruby with the charset
    # of `mode` (`nk_encoding_starts_constant`): `true` or `false`. With the
    # Unicode charset, an uppercase or titlecase letter in the version
    # `unicode_version` of Unicode (as `Encoding.unicode_upper_or_titlecase?`);
    # the other charsets do not use `unicode_version`.
    def starts_constant?(code, mode: :compat, unicode_version: UNICODE_VERSION)
      C.encoding_starts_constant(self, MODES.fetch(mode), code, unicode_version)
    end

    # The codes that have the property of characters `prop` (a name or a
    # number, as `prop_kind` takes it) in the charset of `mode`, as sorted
    # inclusive Ranges of Integers that do not overlap
    # (`nk_encoding_prop_ranges_cached`, with a cache for the call). They may
    # have codes that are not valid characters of the scheme. Raises
    # `Naraku::Error` for a property that the charset does not have.
    def prop_ranges(prop, mode: :compat)
      char_prop = char_prop(prop)
      mode = MODES.fetch(mode)
      with_prop_cache do |cache|
        err, ranges = C.encoding_prop_ranges_cached(self, mode, char_prop, cache)
        raise Error.from_code(err) unless err == C::SUCCESS

        ranges
      end
    end

    # The characters a name (as in `\N{...}`) names, as codes of this encoding
    # with the charset of `mode`: `[:char, [code]]` for a character, or
    # `[:sequence, codes]` for a named character sequence.
    def char_name_lookup(name, mode: :compat)
      err, char_name = C.encoding_char_name_lookup(self, MODES.fetch(mode), name)
      raise Error.from_code(err) unless err == C::SUCCESS

      # The codes are the one string of `nk_char_name_strings`.
      [char_name[:kind] == C::CHAR_NAME_CHAR ? :char : :sequence, C.char_name_strings(char_name).first]
    end

    # How the charset of `mode` has the property of strings `string_prop` (a
    # number, as `Encoding.prop_name_lookup` gives it): one of `PROP_KINDS`
    # (`nk_encoding_string_prop_kind`). `:static` and `:derived` ones have
    # their strings (`string_prop_strings`); `:unsupported` also for a number
    # that is not a property of strings.
    def string_prop_kind(string_prop, mode: :compat)
      PROP_KINDS[C.encoding_string_prop_kind(self, MODES.fetch(mode), string_prop)]
    end

    # The strings of the property of strings `string_prop` (a number, as the
    # parser gives it), as arrays of codes.
    def string_prop_strings(string_prop, mode: :compat)
      mode = MODES.fetch(mode)
      with_prop_cache do |cache|
        err, strings = C.encoding_string_prop_strings_cached(self, mode, string_prop, cache)
        raise Error.from_code(err) unless err == C::SUCCESS

        strings
      end
    end

    # The boundaries of the grapheme clusters of the whole text `bytes`, from 0
    # to `bytes.bytesize`.
    def grapheme_boundaries(bytes, mode: :compat)
      mode = MODES.fetch(mode)
      bytes = bytes_of(bytes)
      # The clusters of the text, from its start (`nk_encoding_grapheme_next`).
      boundaries = [0]
      state = C::GRAPHEME_STATE_INIT
      while boundaries.last < bytes.bytesize
        len, state = C.encoding_grapheme_next(self, mode, state, bytes.byteslice(boundaries.last..))
        boundaries << (boundaries.last + len)
      end
      boundaries
    end

    # The number of the grapheme clusters of the whole text `bytes` with the
    # charset of `mode` (`nk_encoding_grapheme_count`): an Integer, one less
    # than the size of `grapheme_boundaries`.
    def grapheme_count(bytes, mode: :compat)
      C.encoding_grapheme_count(self, MODES.fetch(mode), bytes)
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
      C.encoding_grapheme_is_boundary(self, MODES.fetch(mode), bytes, pos, nil)
    end

    # The first boundary of the grapheme clusters of the text `bytes` after the
    # position `pos`, with the charset of `mode`
    # (`nk_encoding_grapheme_next_boundary`): the end of the cluster at `pos`
    # when `pos` is a boundary, and `bytes.bytesize` when `pos` is it or more.
    def grapheme_next_boundary(bytes, pos, mode: :compat)
      C.encoding_grapheme_next_boundary(self, MODES.fetch(mode), bytes, pos, nil)
    end

    # The last boundary of the grapheme clusters of the text `bytes` before the
    # position `pos` (0 to `bytes.bytesize`), with the charset of `mode`
    # (`nk_encoding_grapheme_prev_boundary`): the head of the cluster that has
    # the character before `pos`, and 0 when `pos` is 0. Raises
    # `ArgumentError` for a position out of the text.
    def grapheme_prev_boundary(bytes, pos, mode: :compat)
      C.encoding_grapheme_prev_boundary(self, MODES.fetch(mode), bytes, pos, nil)
    end

    # The case folding of the code `code` by `case_fold` (a `Naraku::CaseFold`)
    # in the charset of `mode` (`nk_encoding_fold`): an Array of 1 to
    # `MAX_FOLD_LEN` codes, `[code]` for a code without case folding. A
    # folding to several codes is used only when all of them are in the
    # charset.
    def fold(code, case_fold = CaseFold::DEFAULT, mode: :compat)
      case_fold = case_fold.to_ext
      C.encoding_fold(self, MODES.fetch(mode), case_fold, code)
    end

    # Returns `[[folded_len, code], ...]`. With `exact: true`, only the codes
    # that fold to all of `codes` (`nk_encoding_unfold_exact`).
    def unfold(codes, case_fold = CaseFold::DEFAULT, mode: :compat, exact: false)
      case_fold = case_fold.to_ext
      mode = MODES.fetch(mode)
      # The items of any charset fit in `MAX_UNFOLD_ITEMS`.
      _, items = if exact
                   C.encoding_unfold_exact(self, mode, case_fold, codes, C::MAX_UNFOLD_ITEMS)
                 else
                   C.encoding_unfold(self, mode, case_fold, codes, C::MAX_UNFOLD_ITEMS)
                 end
      items.map { [it[:folded_len], it[:code]] }
    end

    # Returns `[[folded, codes], ...]`, one per class of case folding
    # (`nk_encoding_fold_classes`): `codes` fold to `folded`, other than
    # `folded[0]` itself when `folded` is one code.
    def fold_classes(case_fold = CaseFold::DEFAULT, mode: :compat)
      case_fold = case_fold.to_ext
      mode = MODES.fetch(mode)
      raise Error.from_code(C::ERR_INVALID_CASE_FOLD) unless C.case_fold_valid(case_fold)

      # The number of the elements of all the classes, and then the elements:
      # for each class, the number of its folded codes, these codes, the
      # number of the codes that fold to them, and these codes.
      size, = C.encoding_fold_classes(self, mode, case_fold, 0)
      _, elements = C.encoding_fold_classes(self, mode, case_fold, size)
      classes = []
      i = 0
      while i < elements.size
        folded = elements[i + 1, elements[i]]
        i += 1 + elements[i]
        codes = elements[i + 1, elements[i]]
        i += 1 + elements[i]
        classes << [folded, codes]
      end
      classes
    end

    # The operations of case mapping (`nk_case_map_op_t`) by their names, the
    # `op` of `case_map` and `case_map_code`: `:upcase`, `:downcase`,
    # `:capitalize` and `:swapcase` (as the methods of String of the same
    # names), and `:fold` (the full case folding, as `String#downcase(:fold)`).
    CASE_MAP_OPS = {
      upcase: C::CASE_MAP_UPCASE, downcase: C::CASE_MAP_DOWNCASE, capitalize: C::CASE_MAP_CAPITALIZE,
      swapcase: C::CASE_MAP_SWAPCASE, fold: C::CASE_MAP_FOLD
    }.freeze

    # The locales of case mapping (`nk_case_map_locale_t`) by their names, the
    # options of `case_map` and `case_map_code`: `:turkic` (the Turkic and
    # Azeri rules for dotted and dotless I), `:lithuanian` (the Lithuanian
    # rules) and `:ascii` (only the ASCII characters are changed). Without an
    # option, no rules of a locale.
    CASE_MAP_LOCALES = {
      turkic: C::CASE_MAP_LOCALE_TURKIC, lithuanian: C::CASE_MAP_LOCALE_LITHUANIAN, ascii: C::CASE_MAP_LOCALE_ASCII
    }.freeze

    # Returns `[read, written_bytes, error, modified, state]` of one call of
    # `nk_encoding_case_map`. `op` is a key of `CASE_MAP_OPS`, and `options`
    # are none or one key of `CASE_MAP_LOCALES` (the locale). `cap` is the
    # capacity of the output; `nil` (the default) takes the bound of
    # `nk_encoding_case_map_bound` for the input, which is enough for the whole
    # input. `state` (the bits of `nk_case_map_state_t`) continues a mapping.
    def case_map(op, bytes, *options, cap: nil, mode: :compat, state: 0)
      op = CASE_MAP_OPS.fetch(op)
      locale = case_map_locale(options)
      bytes = bytes.b
      mode = MODES.fetch(mode)
      cap = C.encoding_case_map_bound(self, op, bytes.bytesize) if cap.nil?
      result, state, written = C.encoding_case_map(self, mode, op, locale, { bits: state }, bytes, cap)
      [result[:read], written, result[:error], result[:modified], state[:bits]]
    end

    # Maps the case of the code `code` alone, as a text of the code, by the
    # operation `op` with the locale of `options` (as `case_map` takes them)
    # in the charset of `mode` (`nk_encoding_case_map_code`): an Array of 1 to
    # 3 codes, `[code]` for a code without the mapping. `:capitalize` maps the
    # code as the first character of a text.
    def case_map_code(op, code, *options, mode: :compat)
      op = CASE_MAP_OPS.fetch(op)
      locale = case_map_locale(options)
      C.encoding_case_map_code(self, MODES.fetch(mode), op, locale, code)
    end

    # The normalization forms of Unicode (`nk_normalization_form_t`).
    NORMALIZATION_FORMS = {
      nfc: C::NORMALIZATION_NFC, nfd: C::NORMALIZATION_NFD, nfkc: C::NORMALIZATION_NFKC, nfkd: C::NORMALIZATION_NFKD
    }.freeze

    # Normalizes `bytes` to the normalization form `form` (a key of
    # `NORMALIZATION_FORMS`) with the charset of `mode`, by one call of
    # `nk_encoding_normalize`. Returns `[read, written_bytes, error, modified,
    # no_room]`: the number of the bytes read, the bytes written (an
    # ASCII-8BIT String), the code of the error (`Naraku::ErrorCode`, 0 for
    # none; e.g. `INVALID_BYTE_SEQUENCE` at `read`, or `UNSUPPORTED_ENCODING`
    # for an encoding without the normalization in the mode), whether some
    # character of the read bytes was changed, and whether the first piece did
    # not fit in the output. `cap` is the capacity of the output; `nil` (the
    # default) takes the bound of `nk_encoding_normalize_bound` for the input,
    # which is enough for the whole input.
    def normalize(form, bytes, cap: nil, mode: :compat)
      form = NORMALIZATION_FORMS.fetch(form)
      mode = MODES.fetch(mode)
      bytes = bytes_of(bytes)
      cap = C.encoding_normalize_bound(self, form, bytes.bytesize) if cap.nil?
      result, written = C.encoding_normalize(self, mode, form, bytes, cap)
      [result[:read], written, result[:error], result[:modified], result[:no_room]]
    end

    # Whether `bytes` is in the normalization form `form` (a key of
    # `NORMALIZATION_FORMS`) with the charset of `mode`, that is, `normalize`
    # leaves it as it is (`nk_encoding_is_normalized`): `true` or `false`.
    # Raises `Naraku::Error` for the errors of `normalize` (also for an invalid
    # character after a piece that is not normalized).
    def normalized?(form, bytes, mode: :compat)
      form = NORMALIZATION_FORMS.fetch(form)
      err, normalized = C.encoding_is_normalized(self, MODES.fetch(mode), form, bytes)
      raise Error.from_code(err) unless err == C::SUCCESS

      normalized
    end

    # The length of the text `bytes` before the first piece that the
    # normalization to `form` (a key of `NORMALIZATION_FORMS`) with the charset
    # of `mode` changes, or `bytes.bytesize` when it changes none
    # (`nk_encoding_normalized_span`): an Integer. It reads `bytes` only up to
    # the end of that piece. Raises `Naraku::Error` for the errors of
    # `normalize` there.
    def normalized_span(form, bytes, mode: :compat)
      form = NORMALIZATION_FORMS.fetch(form)
      err, span = C.encoding_normalized_span(self, MODES.fetch(mode), form, bytes)
      raise Error.from_code(err) unless err == C::SUCCESS

      span
    end

    # Whether the encoding has an encoding for prism of the same name, that is,
    # whether `nk_prism_encoding_NAME` (`naraku_prism.h`,
    # `naraku/prism_encodings.h`) exists for it: `true` or `false`. The light
    # parser (`Naraku::Parser#parse_light`) takes only these encodings.
    def has_prism_encoding? # rubocop:disable Naming/PredicatePrefix
      PRISM_ENCODINGS.key?(self)
    end

    # The encoding for prism of the same name (a `Naraku::C::PrismEncoding`),
    # or `nil` (for `Naraku::Parser#parse_light`).
    def prism_encoding = PRISM_ENCODINGS[self] # :nodoc:

    # A String with the name of the encoding, e.g. `#<Naraku::Encoding UTF-8>`.
    def inspect
      "#<Naraku::Encoding #{name}>"
    end

    # A cache of the heads of the characters of a text for
    # `Naraku::Encoding#char_head_cached` (`nk_head_cache_t`): a copy of the
    # text and the storage of the cache. A cache is valid only for one scheme
    # (`Naraku::Encoding#scheme`), the one of the encoding that first uses it:
    # the encodings of that scheme may share it, and the others raise
    # `ArgumentError`.
    class HeadCache
      # A cache for the text `bytes` (copied), with the storage of `words` 64-bit
      # words for the heads at the offsets below `words * 64`
      # (`nk_head_cache_init`). The cache takes the scheme of the encoding that
      # first uses it (`Naraku::Encoding#char_head_cached`), which raises
      # `ArgumentError` when it is used with an encoding of another scheme. Raises
      # `ArgumentError` for a negative `words`.
      def initialize(bytes, words)
        @bytes = String.new(bytes).freeze
        C.head_cache_init(self, words)
      end

      # The offset of the text before which the heads of all the characters are
      # recorded in the cache (`nk_head_cache_t`), which is always a head: 0 for a
      # new cache.
      def filled_to
        C.head_cache_t(self)[:filled_to]
      end
    end

    private :_scheme, :_next_char, :_scan, :_encode, :_prop_kind, :_has?, :_starts_constant?,
            :_prop_ranges, :_fold, :_unfold, :_fold_classes, :_case_map, :_case_map_code,
            :_normalize, :_normalized?, :_normalized_span, :_char_name_lookup, :_string_prop_kind, :_string_prop_strings,
            :_grapheme_boundaries, :_grapheme_count, :_grapheme_boundary?, :_grapheme_next_boundary, :_grapheme_prev_boundary

    private

    # The scheme of the encoding (`nk_scheme_t`), as the functions of
    # `Naraku::C` take it.
    def c_scheme
      @c_scheme ||= C.encoding_t(self)[:scheme]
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

    # The locale (`nk_case_map_locale_t`) of the options: none or one of
    # `:ascii`, `:turkic` and `:lithuanian`.
    def case_map_locale(options)
      raise ArgumentError, "one locale at most: #{options}" if options.size > 1

      options.empty? ? C::CASE_MAP_LOCALE_NONE : CASE_MAP_LOCALES.fetch(options.first)
    end

    # Calls the block with a cache of the properties for the call
    # (`nk_prop_cache_new`), and frees it (`nk_prop_cache_free`).
    def with_prop_cache
      cache = C.prop_cache_new || raise(Error.from_code(C::ERR_MEMORY_ALLOCATION_FAILED))
      begin
        yield cache
      ensure
        C.prop_cache_free(cache)
      end
    end
  end
end
