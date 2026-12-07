# frozen_string_literal: true

# The source of truth of the compat charsets, which keep the behavior of
# Onigmo. The data come from the UCD and the original mapping tables, not from
# Ruby. An alignment follows Ruby's converter where it disagrees with a table
# and is not wrong; a quirk keeps a behavior of Onigmo that is not a bug.

require_relative 'unicode/char_prop_catalog'
require_relative 'unicode/case_map'
require_relative 'unicode/version'

module CompatRules
  MAPPINGS_DIR = File.expand_path('../../data/mappings', __dir__)
  # The mapping tables whose terms do not allow the repository to contain them.
  DOWNLOADED_MAPPINGS_DIR = File.join(MAPPINGS_DIR, 'downloaded')
  UNICODE_VERSION = Unicode::VERSION

  # `props` changes `members`, the codes of each property, the quirks with
  # `last` after the others; `folds` and `case_maps` return the ones kept.
  Quirk = Struct.new(:id, :charsets, :rule, :meaning, :source, :props, :folds, :case_maps, :ascii_only_case_map, :last,
                     keyword_init: true)

  Alignment = Struct.new(:id, :charset, :code, :from, :to, :reason, :source, keyword_init: true)

  # The reasons why Ruby's converter does not convert a valid code.
  NOT_IN_RUBY_CONVERTER = 'character-not-in-ruby-converter'
  USER_DEFINED_CODE = 'user-defined-code'

  # Filled by `tools/lib/compat/*.rb`.
  # rubocop:disable Style/MutableConstant
  QUIRKS = []
  CONVERTER_ALIGNMENTS = []
  CHARSETS = {}
  # rubocop:enable Style/MutableConstant

  POSIX_PROPS = [
    %w[ALPHA Alpha], %w[BLANK Blank], %w[CNTRL Cntrl], %w[DIGIT Digit], %w[GRAPH Graph], %w[LOWER Lower],
    %w[PRINT Print], %w[XPOSIXPUNCT XPosixPunct], %w[SPACE Space], %w[UPPER Upper], %w[XDIGIT XDigit],
    %w[WORD Word], %w[ALNUM Alnum], %w[ASCII ASCII], %w[PUNCT Punct]
  ].freeze

  # `codes` are sorted. `place` is :ascii, :kana, or [row, cell] of JIS X 0208.
  # `sequences` are not in `unicode`, and without case. In a consistent
  # charset, the codes of `linear` are not in `codes` and `unicode`, and
  # `slots` are the areas in the order that encoding a character chooses among
  # its codes; the case mapping stays in the slot of the original code.
  Charset = Struct.new(:name, :encoding, :codes, :unicode, :place, :sequences, :unconverted, :linear, :direct_props, :slots,
                       keyword_init: true) do
    def initialize(**) = super(sequences: {}, unconverted: {}, direct_props: {}, slots: [], **)
  end

  # `ranges` is a sorted array of disjoint `[first, last]`.
  Prop = Struct.new(:constant_name, :name, :ranges, keyword_init: true)

  Fold = Struct.new(:code, :to, :full_only, keyword_init: true)

  Table = Struct.new(:encoding, :props, :folds, keyword_init: true)

  CaseMap = Struct.new(:op, :option, :code, :to, keyword_init: true)

  # Separate from the case folding of regular expressions, as in Onigmo.
  CaseMapTable = Struct.new(:encoding, :maps, keyword_init: true)

  CASE_MAP_OPS = %w[upcase downcase capitalize swapcase fold].freeze
  CASE_MAP_OPTIONS = %w[none ascii turkic].freeze

  CASE_MAP_TYPES = {
    'upcase' => :upper, 'downcase' => :lower, 'capitalize' => :title, 'swapcase' => :swap, 'fold' => :fold
  }.freeze

  module_function

  # `props` are the properties besides the POSIX ones.
  def define_charset(*names, props: [], &block)
    names.each do |name|
      raise ArgumentError, "the charset #{name} is defined twice" if CHARSETS.key?(name)

      CHARSETS[name] = [props, block]
    end
  end

  def quirk(**) = QUIRKS << Quirk.new(charsets: [], **)

  def quirk_charsets(id, names) = QUIRKS.find { it.id == id }.charsets.concat(names)

  def alignment(**) = CONVERTER_ALIGNMENTS << Alignment.new(**)

  def read_x0213(file)
    File.foreach(File.join(MAPPINGS_DIR, file)).filter_map do |line|
      next if line.start_with?('#')

      code, unicode = line.split
      next unless unicode&.start_with?('U+')

      [code.hex, unicode.delete_prefix('U+').split('+').map(&:hex)]
    end
  end

  def mapping_path(file)
    [MAPPINGS_DIR, DOWNLOADED_MAPPINGS_DIR].map { File.join(it, file) }.find { File.file?(it) } or
      raise "the mapping table #{file} is missing in data/mappings and data/mappings/downloaded: " \
            'run `rake data:mappings` to download the tables that the repository does not contain.'
  end

  def read_mapping(file, columns)
    File.foreach(mapping_path(file)).filter_map do |line|
      next if line.start_with?('#')

      fields = line.split
      # A line without a mapping, such as a lead byte, is not an entry.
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

  def align(name, unicode, sequences = {})
    alignments_for(name).each do |a|
      table = a.from.is_a?(Array) ? sequences : unicode
      raise "#{a.id}: the original table maps #{format('%X', a.code)} to #{table[a.code].inspect}" \
        unless table[a.code] == a.from

      table[a.code] = a.to
    end
  end

  # The result is cached, so its users must not change it.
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

  # Codes that are not valid characters are "don't care", so a range may span
  # them.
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

  # Without contexts, as Ruby does. A Turkic mapping out of the charset falls
  # back to the ordinary one, and a full mapping to the simple one.
  def build_case_maps(cs, case_map, code_of, ascii_only)
    maps = []
    cs.codes.each do |code|
      u = cs.unicode[code] or next
      CASE_MAP_TYPES.each do |op, type|
        CASE_MAP_OPTIONS.each do |option|
          next if option == 'ascii' && u >= 0x80
          # Not a non-ASCII code mapped to ASCII.
          next if ascii_only && (code >= 0x80 || u >= 0x80)

          to = map_case(case_map, type, code, u, option == 'turkic' ? :turkic : nil, code_of)
          # With the ASCII-only case mapping, a Turkic mapping out of ASCII is the ordinary one.
          to = nil if ascii_only && to&.any? { it >= 0x80 }
          to = map_case(case_map, type, code, u, nil, code_of) if to.nil? && option == 'turkic'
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

  # Nil if a code is not in the charset. A code that maps to itself stays
  # itself, also when another code has the same Unicode code point.
  def restrict(to, code, u, code_of)
    return [code] if to == [u]

    codes = to.map { code_of[it] }
    codes.any?(&:nil?) ? nil : codes
  end
end

Dir[File.join(__dir__, 'compat', '*.rb')].each { require it }
