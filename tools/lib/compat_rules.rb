# frozen_string_literal: true

# The source of truth of the compat charsets (the default charsets of the
# non-Unicode encodings, which keep the behavior of Ruby (Onigmo); the
# consistent charsets, used under `(*unicode_consistent)`, are made from the mappings
# alone): correct data and the rules of the quirks kept for compatibility.
#
# - Correct data: the Unicode Character Database, and the mapping tables of
#   the coded character sets in `data/mappings/` (taken from their
#   original sources, not from Ruby). A code has the properties, the case
#   folding and the case mapping of its Unicode character, restricted to the
#   characters of the charset (a folding or a mapping is used only when all
#   its characters are in the charset).
# - Alignments: where the original tables and Ruby's converters disagree,
#   Naraku follows Ruby's converter (`alignment`, each with its source in
#   Ruby's conversion tables), unless the converter is wrong: then Naraku
#   keeps the correct data, and `RUBY_SIDE_FIXES` of tools/check_mappings.rb
#   lists the difference as one to fix in Ruby's converter.
# - Quirks: the behaviors of Onigmo that differ from the correct data and are
#   kept for compatibility (`quirk`). Each quirk has its meaning and where it
#   comes from in Onigmo. The behaviors of Onigmo that are bugs (e.g.
#   `\p{Katakana}` of Shift_JIS not matching the half-width katakana that its
#   table lists) are fixed, so they are not listed as quirks.
#
# The charsets, quirks and alignments are defined per family of encodings in
# `tools/lib/compat/*.rb` (loaded at the end of this file), with
# `define_charset`, `quirk`, `quirk_charsets` and `alignment`. This file has
# only the shared machinery.
#
# Nothing here is extracted from Ruby's behavior. Used by the generators of
# the charsets (rakelib/generators/) and by the tests.

require_relative 'unicode/char_prop_catalog'
require_relative 'unicode/case_map'
require_relative 'unicode/version'

module CompatRules
  MAPPINGS_DIR = File.expand_path('../../data/mappings', __dir__)
  # The mapping tables that the repository does not contain (their terms do
  # not allow redistributing them, or state no terms; see COPYRIGHT).
  DOWNLOADED_MAPPINGS_DIR = File.join(MAPPINGS_DIR, 'downloaded')
  # The version of the UCD for EmojiSources.txt and the other files of the UCD
  # that the families read.
  UNICODE_VERSION = Unicode::VERSION

  # A quirk: `id`, the charsets it applies to, the rule, its meaning, and its
  # source in Onigmo; and its effects:
  # - `props`: a lambda `(cs, members, by_const)` that changes `members` (the
  #   codes of each property; run in the order of definition, the ones with
  #   `last` after the others);
  # - `folds`: a lambda `(cs, folds)` that returns the folds kept;
  # - `case_maps`: a lambda `(cs, maps)` that returns the case mappings of strings kept;
  # - `ascii_only_case_map`: the case mapping of strings changes only ASCII.
  Quirk = Struct.new(:id, :charsets, :rule, :meaning, :source, :props, :folds, :case_maps, :ascii_only_case_map, :last,
                     keyword_init: true)

  # Where the original mapping tables and Ruby's converters disagree, Naraku
  # follows Ruby's converter. Each alignment changes one code of a charset from
  # the Unicode code point of the original table to the one of Ruby's converter.
  Alignment = Struct.new(:id, :charset, :code, :from, :to, :reason, :source, keyword_init: true)

  # The reasons why Ruby's converter does not convert a valid code of a charset
  # (the values of `Charset#unconverted`, counted by tools/check_mappings.rb).
  # - NOT_IN_RUBY_CONVERTER: the standard or the vendor's table of the
  #   encoding defines a character at the code, but Ruby's converter lacks it.
  # - USER_DEFINED_CODE: a code of a user-defined area, which Ruby's converter
  #   does not map to the private use area.
  NOT_IN_RUBY_CONVERTER = 'character-not-in-ruby-converter'
  USER_DEFINED_CODE = 'user-defined-code'

  # The registries, filled by `tools/lib/compat/*.rb` (so not frozen).
  # rubocop:disable Style/MutableConstant
  QUIRKS = []
  CONVERTER_ALIGNMENTS = []
  # name => [extra properties, block that returns the `Charset`]
  CHARSETS = {}
  # rubocop:enable Style/MutableConstant

  # The properties of the compat charsets: [constant name, name of `\p{...}`].
  POSIX_PROPS = [
    %w[ALPHA Alpha], %w[BLANK Blank], %w[CNTRL Cntrl], %w[DIGIT Digit], %w[GRAPH Graph], %w[LOWER Lower],
    %w[PRINT Print], %w[XPOSIXPUNCT XPosixPunct], %w[SPACE Space], %w[UPPER Upper], %w[XDIGIT XDigit],
    %w[WORD Word], %w[ALNUM Alnum], %w[ASCII ASCII], %w[PUNCT Punct]
  ].freeze

  # The characters of a charset: `codes` (all valid codes, sorted), `unicode`
  # (code => Unicode code point, for the mapped ones), and `place` (code =>
  # :ascii, :kana, or [row, cell] of JIS X 0208).
  # `sequences` (code => Unicode code points) are the codes mapped to a
  # sequence of characters (JIS X 0213): not in `unicode`, and without case.
  # `unconverted` (code => reason) are the codes that Ruby's converter does not
  # convert, with the reason (`NOT_IN_RUBY_CONVERTER` or
  # `USER_DEFINED_CODE`; for tools/check_mappings.rb).
  # `linear` (consistent charsets only) is the area mapped by a formula per
  # range: `{ form: 'INK_CHARSET_LINEAR_GB18030_FOUR_BYTE', ranges: [[first index,
  # last index, Unicode of first], ...], exceptions: { index => Unicode },
  # valid: first code..last code }` (`exceptions`, optional, are the indexes
  # out of the ranges with a character that does not fit them); its codes are
  # not in `codes` and `unicode` (see ink_charset_linear_range_t).
  # `direct_props` (consistent charsets only; code => the name of a set of
  # `DIRECT_PROPS_SETS` in rakelib/generators/consistent_charset.rb) are the codes
  # without a Unicode mapping whose properties are given directly (characters
  # not in Unicode yet).
  # `slots` (consistent charsets only) are the slots of the charset (the areas
  # of its charset components, or of a vendor's table), in the order that
  # encoding a Unicode character chooses among its codes: `[[name, [first..last,
  # ...]], ...]`. The case mapping maps to a code in the slot of the original
  # code; the codes out of every slot are one more slot.
  Charset = Struct.new(:name, :encoding, :codes, :unicode, :place, :sequences, :unconverted, :linear, :direct_props, :slots,
                       keyword_init: true) do
    def initialize(**) = super(sequences: {}, unconverted: {}, direct_props: {}, slots: [], **)
  end

  # The data structures of a compat charset, built by `build` and written as C
  # tables by the generators of the charsets (rakelib/generators/charsets.rb).

  # A property: `ranges` is a sorted array of disjoint `[first, last]`.
  # `name` is the name of `\p{...}` (whether `\p{...}` may use it is decided by
  # the parser, by the scheme and the mode).
  Prop = Struct.new(:constant_name, :name, :ranges, keyword_init: true)

  # A case folding of regular expressions: `code` folds to `to` (full case
  # folding only if `full_only`).
  Fold = Struct.new(:code, :to, :full_only, keyword_init: true)

  Table = Struct.new(:encoding, :props, :folds, keyword_init: true)

  # A case mapping of strings (`String#upcase` and so on): `op` maps `code` to
  # `to` with `option` (`none`, `ascii` or `turkic`). `op` is one of `upcase`,
  # `downcase`, `capitalize` (the titlecase, for the first character),
  # `swapcase` and `fold`.
  CaseMap = Struct.new(:op, :option, :code, :to, keyword_init: true)

  # The case mapping table, separate from the case folding of regular
  # expressions (they are different data in Onigmo).
  CaseMapTable = Struct.new(:encoding, :maps, keyword_init: true)

  CASE_MAP_OPS = %w[upcase downcase capitalize swapcase fold].freeze
  CASE_MAP_OPTIONS = %w[none ascii turkic].freeze

  # The types of the case mapping of Unicode (`Unicode::CaseMap`) of the ops.
  CASE_MAP_TYPES = {
    'upcase' => :upper, 'downcase' => :lower, 'capitalize' => :title, 'swapcase' => :swap, 'fold' => :fold
  }.freeze

  module_function

  # Defines the charsets `names`: the block takes the name and returns its
  # `Charset`. `props` are the properties besides the POSIX ones (e.g. the
  # JIS properties of Shift_JIS).
  def define_charset(*names, props: [], &block)
    names.each do |name|
      raise ArgumentError, "the charset #{name} is defined twice" if CHARSETS.key?(name)

      CHARSETS[name] = [props, block]
    end
  end

  def quirk(**) = QUIRKS << Quirk.new(charsets: [], **)

  # Adds `names` to the charsets of the quirk `id` (defined in another family).
  def quirk_charsets(id, names) = QUIRKS.find { it.id == id }.charsets.concat(names)

  def alignment(**) = CONVERTER_ALIGNMENTS << Alignment.new(**)

  # Reads a table of x0213.org: `[code, [code points]]` (one or a sequence),
  # without the lines of the reserved codes.
  def read_x0213(file)
    File.foreach(File.join(MAPPINGS_DIR, file)).filter_map do |line|
      next if line.start_with?('#')

      code, unicode = line.split
      next unless unicode&.start_with?('U+')

      [code.hex, unicode.delete_prefix('U+').split('+').map(&:hex)]
    end
  end

  # The path of the mapping table `file`: in MAPPINGS_DIR, or in
  # DOWNLOADED_MAPPINGS_DIR for the tables that the repository does not
  # contain (`rake data:mappings` downloads them; rakelib/data.rake lists them).
  def mapping_path(file)
    [MAPPINGS_DIR, DOWNLOADED_MAPPINGS_DIR].map { File.join(it, file) }.find { File.file?(it) } or
      raise "the mapping table #{file} is missing in data/mappings and data/mappings/downloaded: " \
            'run `rake data:mappings` to download the tables that the repository does not contain.'
  end

  def read_mapping(file, columns)
    File.foreach(mapping_path(file)).filter_map do |line|
      next if line.start_with?('#')

      fields = line.split
      # A line without a mapping (e.g. "0x81 #DBCS LEAD BYTE" of CP932.TXT) is not an entry.
      next if fields.size < columns || fields.first(columns).any? { !it.start_with?('0x') }

      fields.first(columns).map(&:hex)
    end
  end

  def charset(name)
    raise ArgumentError, "unknown compat charset: #{name}" unless CHARSETS.key?(name)

    CHARSETS[name][1].call(name)
  end

  def charset_names = CHARSETS.keys

  def extra_props(name) = CHARSETS.fetch(name)[0]

  def quirks_for(name) = QUIRKS.select { it.charsets.include?(name) }

  def alignments_for(name) = CONVERTER_ALIGNMENTS.select { it.charset == name }

  # Applies the alignments to Ruby's converters (`CONVERTER_ALIGNMENTS`).
  # An alignment whose `from` and `to` are arrays is of a code mapped to a
  # sequence (in `sequences`).
  def align(name, unicode, sequences = {})
    alignments_for(name).each do |a|
      table = a.from.is_a?(Array) ? sequences : unicode
      raise "#{a.id}: the original table maps #{format('%X', a.code)} to #{table[a.code].inspect}" \
        unless table[a.code] == a.from

      table[a.code] = a.to
    end
  end

  # Builds the compat charset `name`. Returns `[table, case_map_table]`
  # (`Table` and `CaseMapTable`).
  #
  # `quirks` is the list of the ids of the quirks to apply (all by default);
  # the tests use it to check that every quirk has an effect.
  #
  # The result is made once per process for the same arguments (the
  # generators of the files of a charset share it); its users do not change it.
  def build(name, unicode_version, quirks: nil)
    @built ||= {}
    @built[[name, unicode_version, quirks]] ||= build_uncached(name, unicode_version, quirks)
  end

  def build_uncached(name, unicode_version, quirks)
    cs = charset(name)
    ids = (quirks || quirks_for(name).map(&:id)).to_set
    applied = QUIRKS.select { ids.include?(it.id) }
    catalog = Unicode::CharPropCatalog.shared(unicode_version)
    case_map = Unicode::CaseMap.shared(unicode_version)
    by_const = catalog.char_props.to_h { [it.constant_name, it] }
    code_of = {}
    cs.unicode.each { |code, u| code_of[u] ||= code }

    prop_list = POSIX_PROPS + extra_props(name)
    members = prop_list.to_h do |const, _|
      range_set = by_const.fetch(const).range_set
      [const, cs.codes.select { |code| (u = cs.unicode[code]) && range_set.include?(u) }.to_set]
    end

    (applied.reject(&:last) + applied.select(&:last)).each { it.props&.call(cs, members, by_const) }

    props = prop_list.map do |const, prop_name|
      Prop.new(constant_name: const, name: prop_name, ranges: ranges_of(cs.codes, members[const]))
    end

    folds = applied.reduce(build_folds(cs, case_map, code_of)) { |acc, q| q.folds ? q.folds.call(cs, acc) : acc }
    table = Table.new(encoding: cs.encoding, props:, folds:)
    ascii_only = applied.any?(&:ascii_only_case_map)
    maps = applied.reduce(build_case_maps(cs, case_map, code_of, ascii_only)) { |acc, q| q.case_maps ? q.case_maps.call(cs, acc) : acc }
    case_maps = CaseMapTable.new(encoding: cs.encoding, maps:)
    [table, case_maps]
  end

  # Returns the ranges of `members` (a subset of `codes`). Codes that are not
  # valid characters are "don't care", so a range may span them.
  def ranges_of(codes, members)
    ranges = []
    current = nil
    codes.each do |code|
      if members.include?(code)
        current ? current[1] = code : current = [code, code]
      elsif current
        ranges << current
        current = nil
      end
    end
    ranges << current if current
    ranges
  end

  # The case folding of Unicode restricted to the charset: a folding is used
  # only when all its codes are in the charset.
  def build_folds(cs, case_map, code_of)
    folds = []
    cs.codes.each do |code|
      u = cs.unicode[code] or next
      simple = restrict(case_map.fold([u], mode: :simple), code, u, code_of)
      full = restrict(case_map.fold([u], mode: :full), code, u, code_of)
      folds << Fold.new(code:, to: simple, full_only: false) if simple && simple != [code]
      folds << Fold.new(code:, to: full, full_only: true) if full && full != [code] && full != simple
    end
    folds
  end

  # The case mapping of strings: the case mapping of Unicode (as Ruby does it:
  # without contexts) restricted to the charset. A mapping is used only when
  # all its codes are in the charset; with `:turkic`, a Turkic mapping out of
  # the charset falls back to the ordinary one, and a full mapping out of the
  # charset to the simple one.
  def build_case_maps(cs, case_map, code_of, ascii_only)
    maps = []
    cs.codes.each do |code|
      u = cs.unicode[code] or next
      CASE_MAP_TYPES.each do |op, type|
        CASE_MAP_OPTIONS.each do |option|
          next if option == 'ascii' && u >= 0x80
          # Only the ASCII codes (not a non-ASCII code mapped to ASCII, e.g. JIS-Roman of Emacs-Mule).
          next if ascii_only && (code >= 0x80 || u >= 0x80)

          to = map_case(case_map, type, code, u, option == 'turkic' ? :turkic : nil, code_of)
          # With the ASCII-only case mapping, a Turkic mapping out of ASCII is the ordinary one.
          to = nil if ascii_only && to&.any? { it >= 0x80 }
          to = map_case(case_map, type, code, u, nil, code_of) if to.nil? && option == 'turkic'
          # The simple mapping when the full one is out of the charset.
          to = map_case(case_map, type, code, u, nil, code_of, simple: true) if to.nil? && !ascii_only
          next if to.nil? || to == [code]

          maps << CaseMap.new(op:, option:, code:, to:)
        end
      end
    end
    maps
  end

  def map_case(case_map, type, code, u, language, code_of, simple: false)
    to =
      if type == :fold
        case_map.fold([u], mode: simple ? :simple : :full, language:)
      elsif simple
        case_map.simple_case_map(type, [u])
      else
        case_map.case_map(type, [u], language:)
      end
    restrict(to, code, u, code_of)
  end

  # Returns the codes of `to` (the mapping of `code`, whose Unicode code point
  # is `u`) in the charset, or nil if some is not in it. A code that maps to
  # itself stays itself, also when another code has the same Unicode code point.
  def restrict(to, code, u, code_of)
    return [code] if to == [u]

    codes = to.map { code_of[it] }
    codes.any?(&:nil?) ? nil : codes
  end
end

# The families of encodings (charsets, quirks and alignments).
Dir[File.join(__dir__, 'compat', '*.rb')].each { require it }
