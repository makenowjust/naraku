# frozen_string_literal: true

require_relative '../generated_files'
require_relative '../../tools/lib/unicode/char_prop_catalog'
require_relative '../../tools/lib/unicode/grapheme_rules'
require_relative '../../tools/lib/unicode/name_hash'
require_relative '../../tools/lib/unicode/string_props'
require_relative '../../tools/lib/unicode/trie'
require_relative '../../tools/lib/unicode/ucd'

module Generators
  # The generators of the tables of the Unicode charset, from the UCD of a
  # version: the names of the properties, the properties of strings of emoji,
  # the boundaries of the grapheme clusters, the ranges of the properties, and
  # the data of the older versions of Unicode. (The names of the characters,
  # the normalization forms and the case mapping are in files of their own.)
  module UnicodeTables
    NOTICE = GeneratedFiles.notice(__FILE__)

    # The numbers of the properties of strings begin here, apart from the
    # numbers of the properties of characters (0 to NK_MAX_CHAR_PROP), so that a
    # number of one kind is out of the range of the other.
    MIN_STRING_PROP = 0x8000

    # The properties of the POSIX bracket classes and the like (char_prop 0..15),
    # whose membership is a bit of a three-stage table (one lookup per code, as
    # fast as Onigmo's ctype tables).
    CTYPE_CONSTANTS = %w[NEWLINE ALPHA BLANK CNTRL DIGIT GRAPH LOWER PRINT XPOSIXPUNCT SPACE UPPER XDIGIT WORD ALNUM
                         ASCII PUNCT].freeze

    module_function

    def hex(code) = format('0x%04X', code)

    # -------------------------------------------------------------------------
    # The names of the properties
    # -------------------------------------------------------------------------

    # The numbers of the properties of characters and of strings
    # (include/naraku/prop_names.h).
    def prop_names_header(out, version)
      cat = Unicode::CharPropCatalog.new(version)
      out.puts "// #{NOTICE}"

      current_category = nil
      cat.char_props.each do |char_prop|
        if current_category != char_prop.category
          current_category = char_prop.category
          out.puts
          out.puts '// ============================================================================='
          out.puts "// #{current_category}:"
          out.puts '// ============================================================================='
          out.puts
        end
        out.puts "#define NK_CHAR_PROP_#{char_prop.constant_name} #{char_prop.id}"
      end

      out.puts
      out.puts '// ============================================================================='
      out.puts '// Constants:'
      out.puts '// ============================================================================='
      out.puts
      out.puts '#define NK_MIN_CHAR_PROP 0'
      out.puts "#define NK_MAX_CHAR_PROP #{cat.char_props.size - 1}"
      out.puts "#define NK_MAX_DEFAULT_SUPPORT_CHAR_PROP #{cat.max_default_support_char_prop_id}"

      out.puts
      out.puts '// ============================================================================='
      out.puts '// Properties of strings (`nk_string_prop_t`; the last one is the union of the others),'
      out.puts '// numbered apart from the properties of characters:'
      out.puts '// ============================================================================='
      out.puts
      Unicode::StringProps::NAMES.each_with_index do |name, id|
        out.puts "#define NK_STRING_PROP_#{Unicode::StringProps.constant_name(name)} #{format('0x%X', MIN_STRING_PROP + id)}"
      end
      out.puts
      out.puts "#define NK_MIN_STRING_PROP #{format('0x%X', MIN_STRING_PROP)}"
      out.puts "#define NK_MAX_STRING_PROP #{format('0x%X', MIN_STRING_PROP + Unicode::StringProps::NAMES.size - 1)}"
    end

    # The white space that the lookup ignores (src/encoding/prop.c) is the
    # characters of ASCII with White_Space.
    def check_white_space(version)
      white_space = Unicode::UCD.load_props(version).fetch('White_Space')
      ascii = white_space.each_range.flat_map(&:to_a).select { it < 0x80 }
      return if ascii == Unicode::CharPropCatalog::IGNORED_WHITE_SPACE.codepoints.sort

      raise "the white space of ASCII is not #{Unicode::CharPropCatalog::IGNORED_WHITE_SPACE.inspect}: #{ascii.inspect}"
    end

    # The table of the names of the properties (name2prop): a minimal perfect
    # hash of the normalized names (Unicode::NameHash: one slot per name), with
    # the names to compare the one looked up with (src/encoding/prop.c).
    def prop_names(out, version)
      check_white_space(version)
      cat = Unicode::CharPropCatalog.new(version)
      prop_of = {}
      cat.char_props.each do |char_prop|
        char_prop.possible_names.each do |name|
          normalized = Unicode::CharPropCatalog.normalize_name(name)
          raise "a name of two properties: #{normalized}" if prop_of.key?(normalized) && prop_of[normalized] != char_prop.id
          raise "a name out of ASCII: #{normalized}" unless normalized.ascii_only?

          prop_of[normalized] = char_prop.id
        end
      end
      raise 'a char_prop in the range of the properties of strings' if prop_of.values.max >= MIN_STRING_PROP

      Unicode::StringProps::NAMES.each_with_index do |name, id|
        normalized = Unicode::CharPropCatalog.normalize_name(name)
        raise "a name of two properties: #{normalized}" if prop_of.key?(normalized)

        prop_of[normalized] = MIN_STRING_PROP + id
      end
      hashes = prop_of.keys.to_h { [it, Unicode::NameHash.name_hash(it)] }
      raise 'two names of the same hash' if hashes.values.uniq.size != hashes.size

      # The fewest buckets (from a sixth of the names) with a displacement for each.
      bucket_count = hashes.size / 6
      bucket_count += hashes.size / 64 until (table = Unicode::NameHash.displace(hashes, bucket_count))
      displacements, slots = table

      pool = +''
      names = slots.map do |name|
        offset = pool.bytesize
        pool << name
        (offset << 6) | name.bytesize
      end
      max_bytes = prop_of.keys.map(&:bytesize).max
      raise 'a name too long for the table' if max_bytes >= 64
      raise 'too many bytes of the names for the table' if pool.bytesize >= (1 << 26)
      raise 'a property beyond 16 bits' if prop_of.values.max >= 0x10000
      raise 'a name with a character to escape' unless pool.match?(/\A[a-z0-9=.]*\z/)

      out.puts "// #{NOTICE}"
      out.puts '//'
      out.puts "// The table of the normalized names of the properties (see #{GeneratedFiles.source_path(__FILE__)}):"
      out.puts "// #{slots.size} names in as many slots, and #{bucket_count} buckets."
      out.puts
      out.puts "#define PROP_NAME_MAX_BYTES #{max_bytes}"
      out.puts "#define PROP_NAME_SLOT_COUNT #{slots.size}"
      out.puts "#define PROP_NAME_BUCKET_COUNT #{bucket_count}"
      out.puts
      out.puts '// The displacement of each bucket.'
      out.puts 'static const uint16_t PROP_NAME_DISPLACEMENTS[] = {'
      displacements.each_slice(12) { |slice| out.puts "  #{slice.join(', ')}," }
      out.puts '};'
      out.puts
      out.puts '// The name of each slot: its offset in PROP_NAME_POOL << 6 | its length.'
      out.puts 'static const uint32_t PROP_NAME_SLOTS[] = {'
      names.each_slice(8) { |slice| out.puts "  #{slice.map { format('0x%X', it) }.join(', ')}," }
      out.puts '};'
      out.puts
      out.puts '// The property of each slot (a property of strings from NK_MIN_STRING_PROP).'
      out.puts 'static const uint16_t PROP_NAME_PROPS[] = {'
      slots.each_slice(12) { |slice| out.puts "  #{slice.map { prop_of.fetch(it) }.join(', ')}," }
      out.puts '};'
      out.puts
      # An array of characters, not a string literal (longer than C99 assures).
      out.puts '// The names of the slots, one after another.'
      out.puts 'static const char PROP_NAME_POOL[] = {'
      pool.each_char.each_slice(16) { |slice| out.puts "  #{slice.map { "'#{it}'" }.join(', ')}," }
      out.puts '};'
    end

    # -------------------------------------------------------------------------
    # The properties of strings
    # -------------------------------------------------------------------------

    # The table of the properties of strings of emoji (`RGI_Emoji` and its
    # parts) in Unicode code points, from emoji-sequences.txt and
    # emoji-zwj-sequences.txt of the version (see
    # tools/lib/unicode/string_props.rb). The consistent charsets of the
    # non-Unicode encodings have their own tables, in their codes
    # (rakelib/generators/consistent_charset.rb).
    def string_props(out, version)
      strings = Unicode::StringProps.load(version)

      out.puts "// #{NOTICE}"
      out.puts "// The properties of strings of emoji in Unicode #{version} (emoji-sequences.txt and"
      out.puts "// emoji-zwj-sequences.txt): #{strings.values.sum(&:size)} strings."
      out.puts
      Unicode::StringProps.write_table(out, 'STRING_PROPS_UNICODE', strings)
    end

    # -------------------------------------------------------------------------
    # The boundaries of the grapheme clusters
    # -------------------------------------------------------------------------

    # The tables of the boundaries of the extended grapheme clusters of Unicode
    # (src/encoding/grapheme.c): the class of each code point, and the
    # automaton made from the rules of UAX #29 (see
    # tools/lib/unicode/grapheme_rules.rb).
    def grapheme(out, version)
      rules = Unicode::GraphemeRules.new(version)
      classes = rules.classes
      constant = ->(c) { "GRAPHEME_CLASS_#{classes[c].name.upcase}" }
      class_named = ->(name) { classes.index { it.name == name } or raise "no class #{name}" }

      # The operations read the classes of ASCII without the table: CR, LF, the
      # other controls (0x00..0x1F and 0x7F), and Other.
      (0..0x7F).each do |code|
        expected = case code
                   when 0x0D then 'CR'
                   when 0x0A then 'LF'
                   when 0x00..0x1F, 0x7F then 'Control'
                   else 'Other'
                   end
        raise format('U+%04X is not of the class %s', code, expected) unless classes[rules.class_index(code)].name == expected
      end
      raise 'the state after the start of the text is not the state after Other' unless rules.sync_states[0].zero?

      out.puts "// #{NOTICE}"
      out.puts "// The boundaries of the extended grapheme clusters of Unicode #{version}: the rules"
      out.puts '// of UAX #29 over the classes of the characters (Grapheme_Cluster_Break of'
      out.puts '// GraphemeBreakProperty.txt, Extended_Pictographic of emoji-data.txt, and'
      out.puts '// Indic_Conjunct_Break of DerivedCoreProperties.txt).'
      out.puts
      out.puts "// The classes (#{classes.size}): the combinations of the values that the rules look at."
      out.puts 'enum {'
      classes.each_index { |c| out.puts "  #{constant.call(c)} = #{c}," }
      out.puts '};'
      out.puts
      out.puts "#define GRAPHEME_CLASS_COUNT #{classes.size}"
      out.puts "#define GRAPHEME_STATE_COUNT #{rules.states.size}"
      out.puts '// The length of a row of GRAPHEME_TRANSITIONS: the number of the classes'
      out.puts '// rounded up to a power of two, so that a row is found by a shift.'
      out.puts "#define GRAPHEME_CLASS_STRIDE #{1 << (classes.size - 1).bit_length}"
      out.puts
      out.puts '// The class of the characters that are always alone in a cluster (a boundary'
      out.puts '// before and after them): also for an invalid unit and a code without a'
      out.puts '// character of Unicode.'
      out.puts "#define GRAPHEME_CLASS_ISOLATED #{constant.call(class_named.call('Control'))}"
      out.puts
      out.puts '// The states: what the rules need of the text before a position. The state 0'
      out.puts '// is the state at the start of the text. A shortest text that leads to each:'
      rules.states.each do |s|
        example = rules.state_examples[s].map { classes[it].name }
        out.puts "//   #{s}: #{example.empty? ? '(the start of the text)' : example.join(' ')}"
      end
      out.puts
      out.puts '// The transitions: GRAPHEME_TRANSITIONS[state][class] is'
      out.puts '// `(boundary << 7) | next state`: whether the position before a character of'
      out.puts '// the class is a boundary, and the state after the character (the rest of'
      out.puts '// a row is zeros).'
      out.puts 'static const uint8_t GRAPHEME_TRANSITIONS[GRAPHEME_STATE_COUNT][GRAPHEME_CLASS_STRIDE] = {'
      rules.transitions.each_with_index do |row, s|
        values = row.map { |brk, t| format('0x%02X', ((brk ? 1 : 0) << 7) | t) }
        out.puts "  /* #{s} */ {#{values.join(', ')}},"
      end
      out.puts '};'
      out.puts
      out.puts '// The state after a character of each class when it does not depend on the'
      out.puts '// text before the character (0xFF when it does): the rules look back over a'
      out.puts '// character of such a class only to see the class itself.'
      out.puts 'static const uint8_t GRAPHEME_SYNC_STATES[GRAPHEME_CLASS_COUNT] = {'
      rules.sync_states.each_with_index do |s, c|
        out.puts "  #{s.nil? ? '0xFF' : s}, // #{classes[c].name}"
      end
      out.puts '};'
      out.puts

      trie = Unicode::Trie.new(rules.class_of)
      warn "grapheme class trie: #{trie.size} bytes (b2=#{trie.b2}, b3=#{trie.b3})"
      out.puts '// The class of each code point.'
      trie.emit(out, 'GRAPHEME_CLASS', 'grapheme_class')
    end

    # -------------------------------------------------------------------------
    # The ranges of the properties
    # -------------------------------------------------------------------------

    # The ranges of all the properties of the Unicode charset.
    def char_prop_ranges(out, version)
      cat = Unicode::CharPropCatalog.new(version)
      out.puts "// #{NOTICE}"
      out.puts

      written = {}
      cat.char_props.each do |char_prop|
        if written.key?(char_prop.range_set)
          out.puts "#define UNICODE_CHAR_PROP_#{char_prop.constant_name}_RANGE UNICODE_CHAR_PROP_#{written[char_prop.range_set].constant_name}_RANGE"
          out.puts
          next
        end
        written[char_prop.range_set] = char_prop

        out.puts "static const nk_range_t UNICODE_CHAR_PROP_#{char_prop.constant_name}_RANGE[] = {"
        char_prop.range_set.each_range do |r|
          out.puts "  {0x#{r.begin.to_s(16).upcase}, 0x#{r.end.to_s(16).upcase}},"
        end
        out.puts '  {0, 0},' if char_prop.range_set.range_size.zero?
        out.puts '};'
        out.puts
      end

      out.puts 'static const nk_ranges_t UNICODE_CHAR_PROP_RANGES[] = {'
      cat.char_props.each do |char_prop|
        out.puts "  {#{char_prop.range_set.range_size}, UNICODE_CHAR_PROP_#{char_prop.constant_name}_RANGE},"
      end
      out.puts '};'
    end

    # The table of the bits of the char_props 0..15, apart from the ranges, for
    # the file of the Unicode charset that does not have them.
    def ctype(out, version)
      cat = Unicode::CharPropCatalog.new(version)
      out.puts "// #{NOTICE}"
      out.puts

      values = Hash.new(0)
      CTYPE_CONSTANTS.each_with_index do |name, bit|
        char_prop = cat.char_props[bit]
        raise "char_prop #{bit} is #{char_prop.constant_name}, not #{name}" unless char_prop.constant_name == name

        char_prop.range_set.each_range { |r| r.each { values[it] |= 1 << bit } }
      end
      trie = Unicode::Trie.new(values)
      warn "ctype trie: #{trie.size} bytes (b2=#{trie.b2}, b3=#{trie.b3})"
      out.puts "// The bits of the char_props 0..#{CTYPE_CONSTANTS.size - 1} (#{CTYPE_CONSTANTS.join(', ')}) of each code."
      trie.emit(out, 'UNICODE_CTYPE', 'unicode_ctype_bits')
    end

    # -------------------------------------------------------------------------
    # The older versions of Unicode
    # -------------------------------------------------------------------------
    #
    # The data of the older versions of Unicode that the Unicode charset
    # answers for, besides its own version (the latest).
    #
    # Only one question is answered per version: whether a code is uppercase or
    # titlecase (the Uppercase property or the general category Lt), which tells
    # whether a character begins a constant name of Ruby. A parser of an older
    # version of Ruby asks it for the version of Unicode of that version of Ruby.
    # The other properties are of the latest version only.
    #
    # The answers of the latest version are a table of a bit per code, apart from
    # the tables of the properties (a host that asks only this question, as the
    # parser of Ruby, takes this table alone). The data of a version is the
    # difference from the latest version, computed
    # from the UCD of both versions (DerivedCoreProperties.txt and
    # extracted/DerivedGeneralCategory.txt): the ranges of the codes whose answer
    # differs in some of the older versions, with the set of the versions that
    # answer true.

    # The versions as numbers: (major << 16) | (minor << 8) | update.
    def version_number(version)
      major, minor, update = version.split('.').map { Integer(it, 10) }
      raise "bad version: #{version}" unless major && minor && update && minor < 256 && update < 256

      (major << 16) | (minor << 8) | update
    end

    def upper_or_title_set(version)
      props, = Unicode::UCD.load_core_props(version)
      props.fetch('Uppercase') | Unicode::UCD.load_gc(version).fetch('Lt')
    end

    # The older versions from the oldest, checked to be older than `latest`.
    def older_versions(latest, olders)
      raise 'no older version' if olders.empty?

      olders = olders.sort_by { version_number(it) }
      raise 'an older version is not older than the latest' unless version_number(olders.last) < version_number(latest)

      olders
    end

    # The versions of Unicode (include/naraku/unicode_versions.h).
    def unicode_versions_header(out, latest, *olders)
      olders = older_versions(latest, olders)
      out.puts "// #{NOTICE}"
      out.puts
      out.puts '#ifndef NARAKU_UNICODE_VERSIONS_H'
      out.puts '#define NARAKU_UNICODE_VERSIONS_H'
      out.puts
      out.puts '/**'
      out.puts " * The version of Unicode of the Unicode charset (#{latest}), as"
      out.puts ' * `(major << 16) | (minor << 8) | update`.'
      out.puts ' */'
      out.puts "#define NK_UNICODE_VERSION 0x#{format('%06X', version_number(latest))}"
      out.puts
      out.puts '/**'
      out.puts " * The oldest version of Unicode (#{olders.first}) that"
      out.puts ' * `nk_unicode_is_upper_or_titlecase` answers for. The versions between it'
      out.puts " * and NK_UNICODE_VERSION that it answers for exactly: #{olders.join(', ')}."
      out.puts ' */'
      out.puts "#define NK_UNICODE_OLDEST_VERSION 0x#{format('%06X', version_number(olders.first))}"
      out.puts
      out.puts '#endif  // NARAKU_UNICODE_VERSIONS_H'
    end

    # Whether a code is uppercase or titlecase in the latest version and in the
    # older ones.
    def upper_or_title(out, latest, *olders)
      olders = older_versions(latest, olders)
      latest_set = upper_or_title_set(latest)
      older_sets = olders.map { upper_or_title_set(it) }

      # The codes whose answer differs in some older version, by ranges of the
      # same answers in all the versions.
      differing = older_sets.reduce(Unicode::RangeSet.new) { |acc, set| acc | (set - latest_set) | (latest_set - set) }
      entries = []
      differing.each_range do |range|
        range.each do |code|
          members = older_sets.each_with_index.sum { |set, i| set.include?(code..code) ? 1 << i : 0 }
          last = entries.last
          if last && last[1] == code - 1 && last[2] == members
            last[1] = code
          else
            entries << [code, code, members]
          end
        end
      end
      raise 'too many older versions for the bits of an entry' if olders.size > 8

      # An entry out of the codes keeps the table nonempty (C has no empty array).
      entries << [0xFFFFFFFF, 0xFFFFFFFF, 0] if entries.empty?

      # The answers of the latest version, a bit per code in words of 32 bits.
      words = Hash.new(0)
      latest_set.each_range { |r| r.each { |code| words[code >> 5] |= 1 << (code & 31) } }
      trie = Unicode::Trie.new(words, limit: 0x110000 >> 5)

      out.puts "// #{NOTICE}"
      out.puts
      out.puts "// Whether a code is uppercase or titlecase in Unicode #{latest}: bit"
      out.puts '// `code & 31` of the word of `code >> 5`, in a three-stage table of the words.'
      trie.emit_tables(out, 'UNICODE_UPPER_OR_TITLE', linkage: 'static ')
      out.puts 'static inline bool unicode_upper_or_title_bit(uint32_t code) {'
      out.puts '  uint32_t word = code >> 5;'
      out.puts '  uint32_t bits = UNICODE_UPPER_OR_TITLE_STAGE3[UNICODE_UPPER_OR_TITLE_STAGE2[UNICODE_UPPER_OR_TITLE_STAGE1[word >> ' \
               "#{trie.b2 + trie.b3}] + ((word >> #{trie.b3}) & #{(1 << trie.b2) - 1})] + (word & #{(1 << trie.b3) - 1})];"
      out.puts '  return ((bits >> (code & 31)) & 1) != 0;'
      out.puts '}'
      out.puts
      out.puts '// The older versions of Unicode, from the oldest: entry i is the version of'
      out.puts '// bit i of `older_members` below.'
      out.puts 'static const uint32_t UNICODE_OLDER_VERSIONS[] = {'
      olders.each { |v| out.puts "  0x#{format('%06X', version_number(v))},  // #{v}" }
      out.puts '};'
      out.puts
      out.puts "// The codes uppercase or titlecase in Unicode #{latest} or in an older"
      out.puts '// version but not in all of them, sorted: bit i of `older_members` is'
      out.puts '// whether they are in UNICODE_OLDER_VERSIONS[i] (in the latest version,'
      out.puts '// they are as the tables of the latest version say).'
      out.puts 'struct unicode_upper_or_title_diff {'
      out.puts '  uint32_t from;'
      out.puts '  uint32_t to;'
      out.puts '  uint8_t older_members;'
      out.puts '};'
      out.puts 'static const struct unicode_upper_or_title_diff UNICODE_UPPER_OR_TITLE_DIFFS[] = {'
      entries.each do |from, to, members|
        out.puts "  {#{hex(from)}, #{hex(to)}, 0x#{format('%02X', members)}},"
      end
      out.puts '};'
    end
  end
end
