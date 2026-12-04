# frozen_string_literal: true

module Naraku
  # An encoding: a scheme (how to read bytes) and its charsets (properties of
  # codes). See `include/naraku_scheme.h` and `include/naraku_encoding.h`.
  class Encoding
    # rubocop:disable Naming/VariableNumber
    SCHEMES = %i[
      single_byte us_ascii utf_8 wtf_8 cesu_8
      utf_16le utf_16be wtf_16le wtf_16be utf_32le utf_32be
      shift_jis euc_jp euc_kr euc_tw big5 big5_hkscs big5_uao gbk cp949 gb18030 emacs_mule
    ].freeze
    # rubocop:enable Naming/VariableNumber

    CHAR_STATUSES = %i[valid invalid incomplete].freeze
    RANGE_KINDS = %i[seven_bit valid broken].freeze
    ENCODE_STATUSES = %i[ok invalid_code out_of_range no_room].freeze
    PROP_KINDS = %i[unsupported static derived].freeze
    MODES = { compat: 0, consistent: 1 }.freeze

    attr_reader :name

    # Returns `[min_len, max_len, single_byte_below, flags]` of a scheme.
    def self.scheme_info(scheme)
      _scheme_info(SCHEMES.index(scheme) || raise(ArgumentError, "unknown scheme: #{scheme}"))
    end

    def self.char_prop(prop)
      prop.is_a?(String) ? prop_lookup(prop) : prop
    end

    def scheme
      SCHEMES[_scheme]
    end

    def min_len
      Encoding.scheme_info(scheme)[0]
    end

    def max_len
      Encoding.scheme_info(scheme)[1]
    end

    def single_byte_below
      Encoding.scheme_info(scheme)[2]
    end

    def flags
      Encoding.scheme_info(scheme)[3]
    end

    def ascii_compatible?
      flags.anybits?(FLAG_ASCII_COMPATIBLE)
    end

    def unicode?
      flags.anybits?(FLAG_UNICODE_CODES)
    end

    def fixed_width?
      flags.anybits?(FLAG_FIXED_WIDTH)
    end

    def self_sync?
      flags.anybits?(FLAG_SELF_SYNC)
    end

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

    def encode(code)
      status, bytes = encode_with_status(code)
      raise Naraku::Error, "cannot encode #{code}: #{status}" unless status == :ok

      bytes
    end

    def prop_kind(prop, mode: :compat)
      PROP_KINDS[_prop_kind(Encoding.char_prop(prop), MODES.fetch(mode))]
    end

    def has?(code, prop, mode: :compat)
      _has?(code, Encoding.char_prop(prop), MODES.fetch(mode))
    end

    def prop_ranges(prop, mode: :compat)
      _prop_ranges(Encoding.char_prop(prop), MODES.fetch(mode))
    end

    # The characters a name (as in `\N{...}`) names, as codes of this encoding
    # with the charset of `mode`: `[:char, [code]]` for a character, or
    # `[:sequence, codes]` for a named character sequence.
    def char_name_lookup(name, mode: :compat)
      _char_name_lookup(name, MODES.fetch(mode))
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

    def fold(code, case_fold = CaseFold::DEFAULT, mode: :compat)
      _fold(code, case_fold.to_ext, MODES.fetch(mode))
    end

    # Returns `[[folded_len, code], ...]`. With `exact: true`, only the codes
    # that fold to all of `codes` (`nk_encoding_unfold_exact`).
    def unfold(codes, case_fold = CaseFold::DEFAULT, mode: :compat, exact: false)
      _unfold(codes, case_fold.to_ext, MODES.fetch(mode), exact)
    end

    # Yields `code, folded` for every code whose case folding is not itself.
    def each_fold(case_fold = CaseFold::DEFAULT, mode: :compat, &)
      _fold_entries(case_fold.to_ext, MODES.fetch(mode)).each(&)
    end

    CASE_MAP_OPS = { upcase: 0, downcase: 1, capitalize: 2, swapcase: 3, fold: 4 }.freeze
    CASE_MAP_TAILORINGS = { ascii: 1, turkic: 2, lithuanian: 3 }.freeze

    # The tailoring (`nk_casemap_tailoring_t`) of the options: none or one of
    # `:ascii`, `:turkic` and `:lithuanian`.
    def self.case_map_tailoring(options)
      raise ArgumentError, "one tailoring at most: #{options}" if options.size > 1

      options.empty? ? 0 : CASE_MAP_TAILORINGS.fetch(options.first)
    end

    # Returns `[read, written_bytes, error, modified, state]`. `cap` defaults to
    # the bound. `state` (the bits of `nk_casemap_state_t`) continues a mapping.
    def case_map(op, bytes, *options, cap: nil, mode: :compat, state: 0)
      _case_map(CASE_MAP_OPS.fetch(op), Encoding.case_map_tailoring(options), bytes.b, cap, MODES.fetch(mode), state)
    end

    def case_map_bound(op, n) = _case_map_bound(CASE_MAP_OPS.fetch(op), n)

    def case_map_code(op, code, *options, mode: :compat)
      _case_map_code(CASE_MAP_OPS.fetch(op), Encoding.case_map_tailoring(options), code, MODES.fetch(mode))
    end

    # Returns `[[folded, codes], ...]`, one per class of case folding.
    def fold_classes(case_fold = CaseFold::DEFAULT, mode: :compat)
      _fold_classes(case_fold.to_ext, MODES.fetch(mode))
    end

    def inspect
      "#<Naraku::Encoding #{name}>"
    end

    private :_scheme, :_next_char, :_scan, :_encode, :_prop_kind, :_has?,
            :_prop_ranges, :_fold, :_unfold, :_fold_entries, :_fold_classes, :_case_map, :_case_map_code, :_case_map_bound
  end
end
