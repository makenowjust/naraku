# frozen_string_literal: true

module Naraku
  # An encoding: a scheme and its charsets (properties of codes). The methods
  # take texts and codes as the methods of the scheme do, and the charset as
  # `mode:`, `:compat` (the default) or `:consistent`.
  # @defgroup encodings The encodings
  # @defgroup properties Properties and names of characters
  # @defgroup case Case folding and case mapping
  # @defgroup normalize Unicode normalization
  # @defgroup graphemes Grapheme clusters
  class Encoding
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

    private_constant :PROP_KINDS, :MODES, :CASE_MAP_OPS, :CASE_MAP_LOCALES, :NORMALIZATION_FORMS

    # The property of a `\p{...}` name (`nk_prop_name_t`).
    # @defgroup members Members
    # @group members
    PropName = Data.define(
      :kind, #: :char | :string
      # A value of `nk_char_prop_t`.
      :char_prop, #: Integer?
      # A value of `nk_string_prop_t`.
      :string_prop #: Integer?
    )

    class PropName
      #: (C::prop_name_t prop) -> PropName
      def self.from_ext(prop)
        if prop[:kind] == C::PROP_NAME_CHAR
          new(kind: :char, char_prop: prop[:char_prop], string_prop: nil)
        else
          new(kind: :string, char_prop: nil, string_prop: prop[:string_prop])
        end
      end
    end

    # The codes of the character or the named character sequence of a `\N{...}`
    # name (`nk_char_name_t`).
    # @defgroup members Members
    # @group members
    CharName = Data.define(
      # `:sequence` for a named character sequence.
      :kind, #: :char | :sequence
      # In the encoding, or in Unicode from `Naraku::Encoding.char_name_lookup`.
      :codes #: Array[Integer]
    )

    class CharName
      #: (C::char_name_t char_name) -> CharName
      def self.from_ext(char_name)
        new(kind: char_name[:kind] == C::CHAR_NAME_CHAR ? :char : :sequence, codes: char_name[:codes])
      end
    end

    # A code that folds to the first `folded_len` codes of the sequence given to
    # `Naraku::Encoding#unfold_prefixes` (`nk_unfold_prefix_t`).
    # @defgroup members Members
    # @group members
    UnfoldPrefix = Data.define(
      :folded_len, #: Integer
      :code #: Integer
    )

    # A class of case folding: the codes that fold to the same codes.
    # @defgroup members Members
    # @group members
    FoldClass = Data.define(
      :folded, #: Array[Integer]
      # The codes that fold to `folded`, other than `folded[0]` itself when
      # `folded` is one code.
      :codes #: Array[Integer]
    )

    # The result of one call of `Naraku::Encoding#case_map` (`nk_case_map_t`).
    # @defgroup members Members
    # @group members
    CaseMap = Data.define(
      # The number of the read bytes, whole characters.
      :read, #: Integer
      :bytes, #: String
      :modified?, #: bool
      # Whether the mapping of the first character did not fit in the output.
      :no_room?, #: bool
      # The next call takes it as `state:`.
      :state #: Integer
    )

    # The result of one call of `Naraku::Encoding#normalize`
    # (`nk_normalize_t`).
    # @defgroup members Members
    # @group members
    Normalize = Data.define(
      # The number of the read bytes, up to a boundary of the normalization.
      :read, #: Integer
      :bytes, #: String
      :modified?, #: bool
      # Whether the normalization of the first piece did not fit in the output.
      :no_room? #: bool
    )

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
      EUC_KR: 'EUC-KR',
      CP949: 'CP949',
      GB2312: 'GB2312',
      GB12345: 'GB12345',
      GBK: 'GBK',
      GB18030: 'GB18030',
      BIG5: 'Big5',
      CP950: 'CP950',
      BIG5_HKSCS: 'Big5-HKSCS',
      CP951: 'CP951',
      BIG5_UAO: 'Big5-UAO',
      EUC_TW: 'EUC-TW',
      MAC_JAPANESE: 'MacJapanese',
      EMACS_MULE: 'Emacs-Mule',
      STATELESS_ISO_2022_JP: 'stateless-ISO-2022-JP',
      STATELESS_ISO_2022_JP_KDDI: 'stateless-ISO-2022-JP-KDDI',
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

    # @group encodings
    attr_reader :name #: String

    # @group encodings
    attr_reader :scheme #: Scheme

    # @group encodings
    attr_reader :c_encoding #: C::Encoding

    def initialize(c_encoding, name)
      @c_encoding = c_encoding
      @name = name
      @scheme = Scheme.from_c(C.encoding_t(c_encoding)[:scheme])
    end

    def self.new(c_encoding, name) = super.freeze
    private_class_method :new

    # The encodings of Naraku (`nk_encoding_NAME`).
    # @group encodings
    C::Encoding.constants.each { const_set(it, new(C::Encoding.const_get(it), NAMES.fetch(it).freeze)) }

    PRISM_ENCODINGS = C::PrismEncoding.constants.to_h { [const_get(it), C::PrismEncoding.const_get(it)] }.freeze
    private_constant :PRISM_ENCODINGS

    BY_C_ENCODING = C::Encoding.constants.to_h { [C::Encoding.const_get(it), const_get(it)] }.compare_by_identity.freeze
    private_constant :BY_C_ENCODING

    # The encoding of `c_encoding`.
    # @group encodings
    #: (C::Encoding c_encoding) -> Encoding
    def self.from_c(c_encoding) = BY_C_ENCODING.fetch(c_encoding)

    # The property of characters or of strings that the name `name` of
    # `\p{...}` in ASCII names (`nk_prop_name_lookup`). Raises `Naraku::Error`
    # for an unknown name.
    # @group properties
    #: (String name) -> PropName
    def self.prop_name_lookup(name) = PropName.from_ext(C.prop_name_lookup(name))

    # The characters that the name `name` of `\N{...}` in ASCII names, in
    # Unicode (`nk_char_name_lookup`). Raises `Naraku::Error` for an unknown
    # name.
    # @group properties
    #: (String name) -> CharName
    def self.char_name_lookup(name) = CharName.from_ext(C.char_name_lookup(name))

    # The property that the name `name` of `\p{...}` written in the encoding
    # names, as `Naraku::Encoding.prop_name_lookup` finds it
    # (`nk_encoding_prop_name_lookup`). Raises `Naraku::Error` also for a
    # property that a pattern cannot name with the charset of `mode`.
    # @group properties
    #: (String name, ?mode: :compat | :consistent) -> PropName
    def prop_name_lookup(name, mode: :compat)
      PropName.from_ext(C.encoding_prop_name_lookup(@c_encoding, charset_mode(mode), name))
    end

    # How the charset of `mode` has the property of characters `prop`
    # (`nk_encoding_prop_kind`): `:unsupported`, `:static` or `:derived`.
    # @group properties
    #: (Integer prop, ?mode: :compat | :consistent) -> (:unsupported | :static | :derived)
    def prop_kind(prop, mode: :compat)
      PROP_KINDS[C.encoding_prop_kind(@c_encoding, charset_mode(mode), prop)]
    end

    # Whether the code `code` has the property of characters `prop` in the
    # charset of `mode` (`nk_encoding_has`).
    # @group properties
    #: (Integer code, Integer prop, ?mode: :compat | :consistent) -> bool
    def has?(code, prop, mode: :compat)
      C.encoding_has(@c_encoding, charset_mode(mode), code, prop)
    end

    # Whether the code `code` begins a constant name of Ruby with the charset
    # of `mode` (`nk_encoding_starts_constant`).
    # @group properties
    #: (Integer code, ?mode: :compat | :consistent) -> bool
    def starts_constant?(code, mode: :compat)
      C.encoding_starts_constant(@c_encoding, charset_mode(mode), code)
    end

    # The codes that have the property of characters `prop` in the charset of
    # `mode`, as a frozen Array of inclusive Ranges (`nk_encoding_prop_ranges`),
    # derived into `cache`, by default the Ractor's, or without a cache if
    # `cache` is `nil`, for a derived property. Raises `Naraku::Error` for a
    # property that the charset does not have.
    # @group properties
    #: (Integer prop, ?mode: :compat | :consistent, ?cache: C::EncodingCache?) -> Array[Range[Integer]]
    def prop_ranges(prop, mode: :compat, cache: ractor_cache)
      C.encoding_prop_ranges(@c_encoding, charset_mode(mode), prop, cache)
    end

    # The characters that the name `name` of `\N{...}` written in the encoding
    # names, with the charset of `mode` (`nk_encoding_char_name_lookup`).
    # Raises `Naraku::Error` for a name that the charset cannot give.
    # @group properties
    #: (String name, ?mode: :compat | :consistent) -> CharName
    def char_name_lookup(name, mode: :compat)
      CharName.from_ext(C.encoding_char_name_lookup(@c_encoding, charset_mode(mode), name))
    end

    # How the charset of `mode` has the property of strings `string_prop`
    # (`nk_encoding_string_prop_kind`), as `prop_kind` tells it.
    # @group properties
    #: (Integer string_prop, ?mode: :compat | :consistent) -> (:unsupported | :static | :derived)
    def string_prop_kind(string_prop, mode: :compat)
      PROP_KINDS[C.encoding_string_prop_kind(@c_encoding, charset_mode(mode), string_prop)]
    end

    # The strings of the property of strings `string_prop` in the charset of
    # `mode`, as arrays of codes (`nk_encoding_string_prop_strings`), built
    # into `cache`, by default the Ractor's, or without a cache if `cache` is
    # `nil`, for a derived property. Raises `Naraku::Error` for a property that
    # the charset does not have.
    # @group properties
    #: (Integer string_prop, ?mode: :compat | :consistent, ?cache: C::EncodingCache?) -> Array[Array[Integer]]
    def string_prop_strings(string_prop, mode: :compat, cache: ractor_cache)
      C.encoding_string_prop_strings(@c_encoding, charset_mode(mode), string_prop, cache)
    end

    # The boundaries of the grapheme clusters of the whole text `bytes` with
    # the charset of `mode` (`nk_encoding_grapheme_next`).
    # @group graphemes
    #: (String bytes, ?mode: :compat | :consistent) -> Array[Integer]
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
    # @group graphemes
    #: (String bytes, ?mode: :compat | :consistent) -> Integer
    def grapheme_count(bytes, mode: :compat)
      C.encoding_grapheme_count(@c_encoding, charset_mode(mode), bytes)
    end

    # Whether the position `pos` of the text `bytes` is a boundary of the
    # grapheme clusters with the charset of `mode`
    # (`nk_encoding_grapheme_is_boundary`).
    # @group graphemes
    #: (String bytes, Integer pos, ?mode: :compat | :consistent) -> bool
    def grapheme_boundary?(bytes, pos, mode: :compat)
      C.encoding_grapheme_is_boundary(@c_encoding, charset_mode(mode), bytes, pos, nil)
    end

    # The first boundary of the grapheme clusters of the text `bytes` after the
    # position `pos`, with the charset of `mode`
    # (`nk_encoding_grapheme_next_boundary`).
    # @group graphemes
    #: (String bytes, Integer pos, ?mode: :compat | :consistent) -> Integer
    def grapheme_next_boundary(bytes, pos, mode: :compat)
      C.encoding_grapheme_next_boundary(@c_encoding, charset_mode(mode), bytes, pos, nil)
    end

    # The last boundary of the grapheme clusters of the text `bytes` before the
    # position `pos`, with the charset of `mode`
    # (`nk_encoding_grapheme_prev_boundary`).
    # @group graphemes
    #: (String bytes, Integer pos, ?mode: :compat | :consistent) -> Integer
    def grapheme_prev_boundary(bytes, pos, mode: :compat)
      C.encoding_grapheme_prev_boundary(@c_encoding, charset_mode(mode), bytes, pos, nil)
    end

    # The case folding of the code `code` by `case_fold` in the charset of
    # `mode` (`nk_encoding_fold`), as an Array of codes. A folding to several
    # codes is used only when all of them are in the charset.
    # @group case
    #: (Integer code, ?case_fold: CaseFold, ?mode: :compat | :consistent) -> Array[Integer]
    def fold(code, case_fold: CaseFold::DEFAULT, mode: :compat)
      case_fold = case_fold.to_ext
      C.encoding_fold(@c_encoding, charset_mode(mode), case_fold, code)
    end

    # The codes that fold, by `case_fold` in the charset of `mode`, to the
    # sequence of codes `codes` (`nk_encoding_unfold`).
    # @group case
    #: (Array[Integer] codes, ?case_fold: CaseFold, ?mode: :compat | :consistent) -> Array[Integer]
    def unfold(codes, case_fold: CaseFold::DEFAULT, mode: :compat)
      C.encoding_unfold(@c_encoding, charset_mode(mode), case_fold.to_ext, codes)
    end

    # The codes that fold, by `case_fold` in the charset of `mode`, to the head
    # of the sequence of codes `codes` (`nk_encoding_unfold_prefixes`).
    # @group case
    #: (Array[Integer] codes, ?case_fold: CaseFold, ?mode: :compat | :consistent) -> Array[UnfoldPrefix]
    def unfold_prefixes(codes, case_fold: CaseFold::DEFAULT, mode: :compat)
      prefixes = C.encoding_unfold_prefixes(@c_encoding, charset_mode(mode), case_fold.to_ext, codes)
      prefixes.map { UnfoldPrefix.new(folded_len: it[:folded_len], code: it[:code]) }
    end

    # The classes of case folding by `case_fold` in the charset of `mode`
    # (`nk_encoding_fold_classes`), built into `cache`, by default the Ractor's,
    # or without a cache if `cache` is `nil`.
    # @group case
    #: (?case_fold: CaseFold, ?mode: :compat | :consistent, ?cache: C::EncodingCache?) -> Array[FoldClass]
    def fold_classes(case_fold: CaseFold::DEFAULT, mode: :compat, cache: ractor_cache)
      case_fold = case_fold.to_ext
      elements = C.encoding_fold_classes(@c_encoding, charset_mode(mode), case_fold, cache)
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
    # of `mode`, by one call of `nk_encoding_case_map`. When the output of
    # `cap` bytes (`nil` for enough for the whole input) is full, the next call
    # continues with the rest of the input and `state:` of the result.
    # @group case
    # @rbs (:upcase | :downcase | :capitalize | :swapcase | :fold op, String bytes, ?locale: :none | :turkic | :lithuanian | :ascii, ?cap: Integer?,
    #       ?mode: :compat | :consistent, ?state: Integer) -> CaseMap
    def case_map(op, bytes, locale: :none, cap: nil, mode: :compat, state: 0)
      op = case_map_op(op)
      locale = case_map_locale(locale)
      bytes = bytes.b
      mode = charset_mode(mode)
      cap = C.encoding_case_map_bound(@c_encoding, op, bytes.bytesize) if cap.nil?
      result, state, written = C.encoding_case_map(@c_encoding, mode, op, locale, { bits: state }, bytes, cap)
      raise Error.from_code(result[:error]) unless result[:error] == C::SUCCESS

      CaseMap.new(**Members.of(result.except(:error, :written)), bytes: written, state: state[:bits])
    end

    # Maps the case of the code `code` alone, as `case_map` maps a text of the
    # code (`nk_encoding_case_map_code`), as an Array of codes.
    # @group case
    # @rbs (:upcase | :downcase | :capitalize | :swapcase | :fold op, Integer code, ?locale: :none | :turkic | :lithuanian | :ascii,
    #       ?mode: :compat | :consistent) -> Array[Integer]
    def case_map_code(op, code, locale: :none, mode: :compat)
      op = case_map_op(op)
      locale = case_map_locale(locale)
      C.encoding_case_map_code(@c_encoding, charset_mode(mode), op, locale, code)
    end

    # Normalizes the text `bytes` to the normalization form `form` with the
    # charset of `mode`, by one call of `nk_encoding_normalize`. When the
    # output of `cap` bytes (`nil` for enough for the whole input) is full, the
    # next call continues with the rest of the input.
    # @group normalize
    #: (:nfc | :nfd | :nfkc | :nfkd form, String bytes, ?cap: Integer?, ?mode: :compat | :consistent) -> Normalize
    def normalize(form, bytes, cap: nil, mode: :compat)
      form = normalization_form(form)
      mode = charset_mode(mode)
      bytes = bytes_of(bytes)
      cap = C.encoding_normalize_bound(@c_encoding, form, bytes.bytesize) if cap.nil?
      result, written = C.encoding_normalize(@c_encoding, mode, form, bytes, cap)
      raise Error.from_code(result[:error]) unless result[:error] == C::SUCCESS

      Normalize.new(**Members.of(result.except(:error, :written)), bytes: written)
    end

    # Whether `normalize` leaves `bytes` as it is (`nk_encoding_is_normalized`).
    # Raises `Naraku::Error` for the errors of `normalize`.
    # @group normalize
    #: (:nfc | :nfd | :nfkc | :nfkd form, String bytes, ?mode: :compat | :consistent) -> bool
    def normalized?(form, bytes, mode: :compat)
      form = normalization_form(form)
      C.encoding_is_normalized(@c_encoding, charset_mode(mode), form, bytes)
    end

    # The length of the text `bytes` before the first piece that `normalize`
    # changes (`nk_encoding_normalized_span`). Raises `Naraku::Error` for the
    # errors of `normalize` there.
    # @group normalize
    #: (:nfc | :nfd | :nfkc | :nfkd form, String bytes, ?mode: :compat | :consistent) -> Integer
    def normalized_span(form, bytes, mode: :compat)
      form = normalization_form(form)
      C.encoding_normalized_span(@c_encoding, charset_mode(mode), form, bytes)
    end

    # Whether the encoding has an encoding for prism of the same name
    # (`nk_prism_encoding_NAME`).
    # @group encodings
    #: () -> bool
    def has_prism_encoding? # rubocop:disable Naming/PredicatePrefix
      PRISM_ENCODINGS.key?(self)
    end

    # @group encodings
    #: () -> String
    def inspect
      "#<Naraku::Encoding #{name}>"
    end

    private

    def bytes_of(bytes)
      bytes.is_a?(String) ? bytes : String.new(bytes)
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

    def ractor_cache
      Ractor.store_if_absent(:naraku_encoding_cache) do
        C.encoding_cache_new || raise(Error.from_code(C::ERR_MEMORY_ALLOCATION_FAILED))
      end
    end
  end
end
