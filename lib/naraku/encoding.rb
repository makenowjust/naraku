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
    SCHEMES = %i[
      single_byte us_ascii utf_8 wtf_8 cesu_8
      utf_16le utf_16be wtf_16le wtf_16be utf_32le utf_32be
      shift_jis euc_jp euc_kr euc_tw big5 big5_hkscs big5_uao gbk cp949 gb18030 emacs_mule
    ].freeze
    # rubocop:enable Naming/VariableNumber

    # The statuses of a character that `next_char` reads (`nk_char_status_t`)
    # by their values: `:valid`, `:invalid` and `:incomplete` (the bytes end in
    # the middle of a character that is valid so far).
    CHAR_STATUSES = %i[valid invalid incomplete].freeze

    # The kinds of a text that `scan` tells (`nk_range_kind_t`) by their
    # values: `:seven_bit` (all the bytes are ASCII characters, only in an
    # ASCII-compatible scheme), `:valid` (all the characters are valid) and
    # `:broken` (a character is invalid or incomplete).
    RANGE_KINDS = %i[seven_bit valid broken].freeze

    # The statuses of `encode_with_status` (`nk_encode_status_t`) by their
    # values: `:ok`, `:invalid_code` (the code is not a character of the
    # scheme, e.g. a surrogate in UTF-8), `:out_of_range` (the code is out of
    # the range of the scheme, e.g. above U+10FFFF in UTF-8) and `:no_room`
    # (the capacity is smaller than the length; nothing is written).
    ENCODE_STATUSES = %i[ok invalid_code out_of_range no_room].freeze

    # How a charset has a property (`nk_prop_kind_t`) by their values, as
    # `prop_kind` and `string_prop_kind` tell it: `:unsupported` (the charset
    # does not have it), `:static` (the charset has a table of it) and
    # `:derived` (derived from the data of Unicode through the mapping of the
    # codes, in the consistent charset of a non-Unicode encoding).
    PROP_KINDS = %i[unsupported static derived].freeze

    # The charsets of an encoding (`nk_charset_mode_t`) by their names, the
    # values of `mode:`: `:compat`, the compat charset (the default), and
    # `:consistent`, the consistent charset (as under `(*unicode_consistent)`).
    MODES = { compat: 0, consistent: 1 }.freeze

    # The name of the encoding (e.g., `"UTF-8"`).
    attr_reader :name

    # Returns `[min_len, max_len, single_byte_below, flags]` of a scheme.
    def self.scheme_info(scheme)
      _scheme_info(SCHEMES.index(scheme) || raise(ArgumentError, "unknown scheme: #{scheme}"))
    end

    # Whether the code point `code` is uppercase or titlecase (it has the
    # Uppercase property, or the general category Lt) in the version
    # `unicode_version` of Unicode (`nk_unicode_is_upper_or_titlecase`):
    # `true` or `false`. `unicode_version` is `(major << 16) | (minor << 8) |
    # update`, `UNICODE_VERSION` by default; a version older than
    # `UNICODE_OLDEST_VERSION` is answered as `UNICODE_OLDEST_VERSION`, and a
    # newer one than `UNICODE_VERSION` as `UNICODE_VERSION`.
    def self.unicode_upper_or_titlecase?(code, unicode_version: UNICODE_VERSION)
      _unicode_upper_or_titlecase?(code, unicode_version)
    end

    private_class_method :_unicode_upper_or_titlecase?

    # The scheme of the encoding, as a Symbol of `SCHEMES` (e.g. `:utf_8`).
    def scheme
      SCHEMES[_scheme]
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

    # Returns `[status, len, code, missing]`.
    def next_char(bytes)
      status, len, code, missing = _next_char(bytes)
      [CHAR_STATUSES[status], len, code, missing]
    end

    # Returns `[kind, first_invalid]`.
    def scan(bytes)
      kind, first_invalid = _scan(bytes)
      [RANGE_KINDS[kind], first_invalid]
    end

    # Returns `[status, bytes]`, or `[status, len]` if `cap` is `nil`.
    def encode_with_status(code, cap = MAX_CHAR_LEN)
      status, result = _encode(code, cap)
      [ENCODE_STATUSES[status], result]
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
      PROP_KINDS[_prop_kind(char_prop(prop), MODES.fetch(mode))]
    end

    # Whether the code `code` has the property of characters `prop` (a name or
    # a number, as `prop_kind` takes it) in the charset of `mode`
    # (`nk_encoding_has`): `true` or `false`, and `false` when the charset
    # does not have the property.
    def has?(code, prop, mode: :compat)
      _has?(code, char_prop(prop), MODES.fetch(mode))
    end

    # Whether the code `code` begins a constant name of Ruby with the charset
    # of `mode` (`nk_encoding_starts_constant`): `true` or `false`. With the
    # Unicode charset, an uppercase or titlecase letter in the version
    # `unicode_version` of Unicode (as `Encoding.unicode_upper_or_titlecase?`);
    # the other charsets do not use `unicode_version`.
    def starts_constant?(code, mode: :compat, unicode_version: UNICODE_VERSION)
      _starts_constant?(code, MODES.fetch(mode), unicode_version)
    end

    # The codes that have the property of characters `prop` (a name or a
    # number, as `prop_kind` takes it) in the charset of `mode`, as sorted
    # inclusive Ranges of Integers that do not overlap
    # (`nk_encoding_prop_ranges_cached`, with a cache for the call). They may
    # have codes that are not valid characters of the scheme. Raises
    # `Naraku::Error` for a property that the charset does not have.
    def prop_ranges(prop, mode: :compat)
      _prop_ranges(char_prop(prop), MODES.fetch(mode))
    end

    # The characters a name (as in `\N{...}`) names, as codes of this encoding
    # with the charset of `mode`: `[:char, [code]]` for a character, or
    # `[:sequence, codes]` for a named character sequence.
    def char_name_lookup(name, mode: :compat)
      _char_name_lookup(name, MODES.fetch(mode))
    end

    # How the charset of `mode` has the property of strings `string_prop` (a
    # number, as `Encoding.prop_name_lookup` gives it): one of `PROP_KINDS`
    # (`nk_encoding_string_prop_kind`). `:static` and `:derived` ones have
    # their strings (`string_prop_strings`); `:unsupported` also for a number
    # that is not a property of strings.
    def string_prop_kind(string_prop, mode: :compat)
      PROP_KINDS[_string_prop_kind(string_prop, MODES.fetch(mode))]
    end

    # The strings of the property of strings `string_prop` (a number, as the
    # parser gives it), as arrays of codes.
    def string_prop_strings(string_prop, mode: :compat)
      _string_prop_strings(string_prop, MODES.fetch(mode))
    end

    # The boundaries of the grapheme clusters of the whole text `bytes`, from 0
    # to `bytes.bytesize`.
    def grapheme_boundaries(bytes, mode: :compat)
      _grapheme_boundaries(bytes, MODES.fetch(mode))
    end

    # The number of the grapheme clusters of the whole text `bytes` with the
    # charset of `mode` (`nk_encoding_grapheme_count`): an Integer, one less
    # than the size of `grapheme_boundaries`.
    def grapheme_count(bytes, mode: :compat)
      _grapheme_count(bytes, MODES.fetch(mode))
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
      _grapheme_boundary?(bytes, pos, MODES.fetch(mode))
    end

    # The first boundary of the grapheme clusters of the text `bytes` after the
    # position `pos`, with the charset of `mode`
    # (`nk_encoding_grapheme_next_boundary`): the end of the cluster at `pos`
    # when `pos` is a boundary, and `bytes.bytesize` when `pos` is it or more.
    def grapheme_next_boundary(bytes, pos, mode: :compat)
      _grapheme_next_boundary(bytes, pos, MODES.fetch(mode))
    end

    # The last boundary of the grapheme clusters of the text `bytes` before the
    # position `pos` (0 to `bytes.bytesize`), with the charset of `mode`
    # (`nk_encoding_grapheme_prev_boundary`): the head of the cluster that has
    # the character before `pos`, and 0 when `pos` is 0. Raises
    # `ArgumentError` for a position out of the text.
    def grapheme_prev_boundary(bytes, pos, mode: :compat)
      _grapheme_prev_boundary(bytes, pos, MODES.fetch(mode))
    end

    # The case folding of the code `code` by `case_fold` (a `Naraku::CaseFold`)
    # in the charset of `mode` (`nk_encoding_fold`): an Array of 1 to
    # `MAX_FOLD_LEN` codes, `[code]` for a code without case folding. A
    # folding to several codes is used only when all of them are in the
    # charset.
    def fold(code, case_fold = CaseFold::DEFAULT, mode: :compat)
      _fold(code, case_fold.to_ext, MODES.fetch(mode))
    end

    # Returns `[[folded_len, code], ...]`. With `exact: true`, only the codes
    # that fold to all of `codes` (`nk_encoding_unfold_exact`).
    def unfold(codes, case_fold = CaseFold::DEFAULT, mode: :compat, exact: false)
      _unfold(codes, case_fold.to_ext, MODES.fetch(mode), exact)
    end

    # Returns `[[folded, codes], ...]`, one per class of case folding
    # (`nk_encoding_fold_classes`): `codes` fold to `folded`, other than
    # `folded[0]` itself when `folded` is one code.
    def fold_classes(case_fold = CaseFold::DEFAULT, mode: :compat)
      _fold_classes(case_fold.to_ext, MODES.fetch(mode))
    end

    # The operations of case mapping (`nk_case_map_op_t`) by their names, the
    # `op` of `case_map` and `case_map_code`: `:upcase`, `:downcase`,
    # `:capitalize` and `:swapcase` (as the methods of String of the same
    # names), and `:fold` (the full case folding, as `String#downcase(:fold)`).
    CASE_MAP_OPS = { upcase: 0, downcase: 1, capitalize: 2, swapcase: 3, fold: 4 }.freeze

    # The locales of case mapping (`nk_case_map_locale_t`) by their names, the
    # options of `case_map` and `case_map_code`: `:turkic` (the Turkic and
    # Azeri rules for dotted and dotless I), `:lithuanian` (the Lithuanian
    # rules) and `:ascii` (only the ASCII characters are changed). Without an
    # option, no rules of a locale.
    CASE_MAP_LOCALES = { turkic: 1, lithuanian: 2, ascii: 3 }.freeze

    # Returns `[read, written_bytes, error, modified, state]` of one call of
    # `nk_encoding_case_map`. `op` is a key of `CASE_MAP_OPS`, and `options`
    # are none or one key of `CASE_MAP_LOCALES` (the locale). `cap` is the
    # capacity of the output; `nil` (the default) takes the bound of
    # `nk_encoding_case_map_bound` for the input, which is enough for the whole
    # input. `state` (the bits of `nk_case_map_state_t`) continues a mapping.
    def case_map(op, bytes, *options, cap: nil, mode: :compat, state: 0)
      _case_map(CASE_MAP_OPS.fetch(op), case_map_locale(options), bytes.b, cap, MODES.fetch(mode), state)
    end

    # Maps the case of the code `code` alone, as a text of the code, by the
    # operation `op` with the locale of `options` (as `case_map` takes them)
    # in the charset of `mode` (`nk_encoding_case_map_code`): an Array of 1 to
    # 3 codes, `[code]` for a code without the mapping. `:capitalize` maps the
    # code as the first character of a text.
    def case_map_code(op, code, *options, mode: :compat)
      _case_map_code(CASE_MAP_OPS.fetch(op), case_map_locale(options), code, MODES.fetch(mode))
    end

    # The normalization forms of Unicode (`nk_normalization_form_t`).
    NORMALIZATION_FORMS = { nfc: 0, nfd: 1, nfkc: 2, nfkd: 3 }.freeze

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
      _normalize(NORMALIZATION_FORMS.fetch(form), bytes, cap, MODES.fetch(mode))
    end

    # Whether `bytes` is in the normalization form `form` (a key of
    # `NORMALIZATION_FORMS`) with the charset of `mode`, that is, `normalize`
    # leaves it as it is (`nk_encoding_is_normalized`): `true` or `false`.
    # Raises `Naraku::Error` for the errors of `normalize` (also for an invalid
    # character after a piece that is not normalized).
    def normalized?(form, bytes, mode: :compat)
      _normalized?(NORMALIZATION_FORMS.fetch(form), bytes, MODES.fetch(mode))
    end

    # The length of the text `bytes` before the first piece that the
    # normalization to `form` (a key of `NORMALIZATION_FORMS`) with the charset
    # of `mode` changes, or `bytes.bytesize` when it changes none
    # (`nk_encoding_normalized_span`): an Integer. It reads `bytes` only up to
    # the end of that piece. Raises `Naraku::Error` for the errors of
    # `normalize` there.
    def normalized_span(form, bytes, mode: :compat)
      _normalized_span(NORMALIZATION_FORMS.fetch(form), bytes, MODES.fetch(mode))
    end

    # A String with the name of the encoding, e.g. `#<Naraku::Encoding UTF-8>`.
    def inspect
      "#<Naraku::Encoding #{name}>"
    end

    private :_scheme, :_next_char, :_scan, :_encode, :_prop_kind, :_has?, :_starts_constant?,
            :_prop_ranges, :_fold, :_unfold, :_fold_classes, :_case_map, :_case_map_code,
            :_normalize, :_normalized?, :_normalized_span, :_char_name_lookup, :_string_prop_kind, :_string_prop_strings,
            :_grapheme_boundaries, :_grapheme_count, :_grapheme_boundary?, :_grapheme_next_boundary, :_grapheme_prev_boundary

    private

    # The number of the property of characters `prop`: of a name, by
    # `Encoding.prop_lookup`; a number as it is.
    def char_prop(prop)
      prop.is_a?(String) ? Encoding.prop_lookup(prop) : prop
    end

    # The locale (`nk_case_map_locale_t`) of the options: none or one of
    # `:ascii`, `:turkic` and `:lithuanian`.
    def case_map_locale(options)
      raise ArgumentError, "one locale at most: #{options}" if options.size > 1

      options.empty? ? 0 : CASE_MAP_LOCALES.fetch(options.first)
    end
  end
end
