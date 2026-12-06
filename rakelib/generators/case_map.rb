# frozen_string_literal: true

require_relative '../generated_files'
require_relative '../../tools/lib/encodings'
require_relative '../../tools/lib/unicode/case_map'
require_relative '../../tools/lib/unicode/trie'

module Generators
  # The generators of the tables of the case mapping and the case folding of
  # the Unicode charset: the tables of src/encoding/charset/unicode.c, and the
  # lookup of the information of the codes for the other sources.
  module CaseMapTables
    NOTICE = GeneratedFiles.notice(__FILE__)

    module_function

    # The tables of the case mapping of the Unicode charset
    # (src/encoding/charset/unicode.c).
    def case_maps(out, version)
      out.puts "// #{NOTICE}"
      out.puts

      case_map = Unicode::CaseMap.new(version)
      unicode_case_maps(out, case_map)
      out.puts
      case_context(out, version, case_map)
    end

    # The declarations of the table of the information of the codes, for the
    # files other than src/encoding/charset/unicode.c (to look it up inline there).
    def case_info_lookup(out, version)
      trie, _, classes = case_info(version, Unicode::CaseMap.new(version))
      out.puts "// #{NOTICE}"
      out.puts
      b2 = trie.b2
      b3 = trie.b3
      out.puts "extern const #{trie.stage_type(1)} INK_UNICODE_CASE_INFO_STAGE1[];"
      out.puts "extern const #{trie.stage_type(2)} INK_UNICODE_CASE_INFO_STAGE2[];"
      out.puts
      out.puts '// The information of `code` (the one of U+0000, no information, for a code'
      out.puts '// of 0x110000 or more).'
      out.puts 'static inline const struct ink_unicode_case_info* ink_unicode_case_info(uint32_t code) {'
      out.puts '  code = code < 0x110000 ? code : 0;'
      out.puts "  return &INK_UNICODE_CASE_INFOS[INK_UNICODE_CASE_INFO_STAGE2[INK_UNICODE_CASE_INFO_STAGE1[code >> #{b2 + b3}] + " \
               "((code >> #{b3}) & #{(1 << b2) - 1})] + (code & #{(1 << b3) - 1})];"
      out.puts '}'
      out.puts
      # The classes of the ASCII codes by one load, for the state of the case
      # mapping at an ASCII character (the same as in INK_UNICODE_CASE_INFOS).
      out.puts '// The classes (INK_CASE_CONTEXT_*) of the ASCII codes.'
      out.puts 'static const uint8_t INK_UNICODE_ASCII_CASE_CLASSES[128] = {'
      (0...128).each_slice(16) { |slice| out.puts "  #{slice.map { classes[it] }.join(', ')}," }
      out.puts '};'
    end

    # The tables of the case folding and of the case mapping of the codes
    # (`UNICODE_FOLD_ITEMS` and the others).
    def unicode_case_maps(out, case_map)
      flags = {
        fold: 'F',
        fold_full: 'FF',
        lower: 'L',
        title: 'T',
        upper: 'U',
      }
      special_flags = {
        fold_full: 'SFF',
        swap: 'SS',
        title: 'ST',
        upper: 'SU',
        upper_title: 'SUT',
      }

      special_array = []
      special_array_size = 0
      unfolds = {}
      out.puts 'static const struct unicode_fold_item UNICODE_FOLD_ITEMS[] = {'
      fold_items = case_map.fold_items.to_a.sort_by! { |from_code, _item| from_code }
      fold_items.each_with_index do |(from_code, item), index|
        to_codes = item[:to_codes]
        to_types = item[:to_types]
        specials = item[:specials].dup

        unfolds[to_codes.size] ||= []
        unfolds[to_codes.size] << [to_codes, index]

        to_type_flags = to_types.map do |to_type|
          flags[to_type]
        end

        unless specials.empty?
          specials.sort_by! { |s| special_flags[s[:to_type]] }
          to_type_flags << "SI(#{special_array_size})"
          special_item = []
          specials.each do |s|
            special_to_type = s[:to_type]
            special_to_codes = s[:to_codes]
            if special_to_type == :fold_full
              unfolds[special_to_codes.size] ||= []
              unfolds[special_to_codes.size] << [special_to_codes, index]
            end
            to_type_flags << special_flags[special_to_type]
            special_item << [special_to_codes.length, special_to_codes]
            special_array_size += special_to_codes.length
          end
          special_array << special_item
        end

        out.printf "  {0x%04X, %s, {%s}},\n", from_code, to_type_flags.join('|'), to_codes.map { |c|
          format('0x%04X', c)
        }.join(', ')
      end
      out.puts '};'
      out.puts

      out.puts 'static const struct unicode_case_map_item UNICODE_CASE_MAP_ITEMS[] = {'
      case_map_items = case_map.case_map_items.to_a.sort_by! { |from_code, _item| from_code }
      case_map_items.each do |from_code, item|
        to_code = item[:to_codes].first
        if item[:to_codes].length > 1
          raise format('Unexpected multiple to_codes for case map item with from_code 0x%04X: %s', from_code,
                       item[:to_codes].inspect)
        end

        specials = item[:specials].dup

        type_flags = item[:to_types].map do |type|
          flags[type]
        end

        unless item[:specials].empty?
          specials.sort_by! { |s| special_flags[s[:to_type]] }
          type_flags << "SI(#{special_array_size})"
          special_item = []
          specials.each do |s|
            special_to_type = s[:to_type]
            special_to_codes = s[:to_codes]
            type_flags << special_flags[special_to_type]
            special_item << [special_to_codes.length, special_to_codes]
            special_array_size += special_to_codes.length
          end
          special_array << special_item
        end

        out.printf "  {0x%04X, %s, 0x%04X},\n", from_code, type_flags.join('|'), to_code
      end
      out.puts '};'
      out.puts

      out.puts '#define SL(index) (index << UNICODE_SPECIAL_LENGTH_SHIFT)'

      out.puts 'static const uint32_t UNICODE_SPECIALS[] = {'
      special_array.each do |item|
        out.print ' '
        item.each do |(length, to_codes)|
          to_codes.each_with_index do |to_code, i|
            if i.zero?
              out.printf ' SL(%d) | 0x%04X,', length, to_code
            else
              out.printf ' 0x%04X,', to_code
            end
          end
        end
        out.puts
      end
      out.puts '};'
      out.puts '#undef SL'

      # The items are found through the three-stage table of `case_info`.

      unfold_index_count_shift = fold_items.size.bit_length
      out.puts "#define UNICODE_UNFOLD_INDEX_COUNT_SHIFT #{unfold_index_count_shift}"
      out.puts '#define UNICODE_UNFOLD_INDEX_COUNT_MASK ((1 << UNICODE_UNFOLD_INDEX_COUNT_SHIFT) - 1)'
      out.puts '#define UNICODE_UNFOLD_INDEX(index) ((index) & UNICODE_UNFOLD_INDEX_COUNT_MASK)'
      out.puts '#define UNICODE_UNFOLD_INDEX_COUNT(index) ((index) >> UNICODE_UNFOLD_INDEX_COUNT_SHIFT)'
      out.puts '#define UI(index) (index << UNICODE_UNFOLD_INDEX_COUNT_SHIFT)'

      out.puts
      out.puts 'static const size_t UNICODE_UNFOLD_INDICES[] = {'
      unfold_indices = {}
      unfold_index_length = 0
      unfolds.each do |to_codes_len, items|
        unfold_indices[to_codes_len] = []
        indices = items.group_by { |(to_codes, _)| to_codes }.sort
        indices.each do |to_codes, items|
          unfold_indices[to_codes_len] << [to_codes, unfold_index_length]
          fold_item_indices = items.map { |(_, fold_item_index)| fold_item_index }
          unfold_index_length += fold_item_indices.length
          out.print ' '
          fold_item_indices.each_with_index do |index, i|
            if i.zero?
              out.printf ' UI(%d) | %d,', fold_item_indices.length, index
            else
              out.printf ' %d,', index
            end
          end
          out.puts
        end
      end
      out.puts '};'
      out.puts '#undef UI'

      # The reverse of the 1-code foldings: a three-stage table of the index + 1
      # (one lookup per code). The longer ones are in sorted arrays (below).
      unfold1 = unfold_indices.fetch(1).to_h { |(to_codes, unfold_index)| [to_codes.first, unfold_index + 1] }
      raise 'too many unfold indices' if unfold1.values.max >= 0x10000

      trie = Unicode::Trie.new(unfold1)
      warn "unfold1 trie: #{trie.size} bytes (b2=#{trie.b2}, b3=#{trie.b3})"
      out.puts
      out.puts '// The reverse of the 1-code foldings: the index in UNICODE_UNFOLD_INDICES + 1, or 0.'
      trie.emit(out, 'UNICODE_UNFOLD1', 'unicode_unfold1_index')

      # The reverse of the 2- and 3-code foldings: few, so sorted arrays for binary search.
      [2, 3].each do |to_codes_len|
        items = unfold_indices.fetch(to_codes_len, []).sort_by(&:first)
        fields = Array.new(to_codes_len) { "code#{it + 1}" }
        out.puts
        out.puts "// The reverse of the #{to_codes_len}-code foldings, sorted by the codes."
        out.puts "static const struct unicode_unfold#{to_codes_len}_entry UNICODE_UNFOLD#{to_codes_len}[] = {"
        items.each do |to_codes, unfold_index|
          out.puts "  {#{to_codes.map { format('0x%04X', it) }.join(', ')}, #{unfold_index}},"
        end
        out.puts '};'
        raise "no #{fields.size}-code unfolds" if items.empty?
      end
    end

    # The data for the conditions of SpecialCasing.txt (the Unicode Standard, 3.13,
    # Table 3-17): the classes of the codes, and the conditional mappings.
    # More bits of the classes: the first code of a 2- or 3-code folding
    # (INK_CASE_INFO_UNFOLD2_HEAD and INK_CASE_INFO_UNFOLD3_HEAD), and a code with
    # conditional mappings (INK_CASE_INFO_CONDITIONAL).
    UNFOLD2_HEAD = 32
    UNFOLD3_HEAD = 64
    CONDITIONAL = 128

    # The values are INK_CASE_CONTEXT_* of include/naraku/internal/charset.h.
    CONTEXT_CLASSES = {
      'CC_CASED' => 1, 'CC_CASE_IGNORABLE' => 2, 'CC_SOFT_DOTTED' => 4, 'CC_CCC_ZERO' => 8, 'CC_CCC_ABOVE' => 16
    }.freeze
    # The order is INK_CASE_CONDITION_* of include/naraku/internal/charset.h.
    CONDITIONS = %w[None Final_Sigma After_Soft_Dotted More_Above Before_Dot Not_Before_Dot After_I].freeze
    LANGUAGES = { nil => 'NONE', 'lt' => 'LITHUANIAN', 'tr' => 'TURKIC', 'az' => 'TURKIC' }.freeze

    # The simple mappings: a code other than ASCII without conditional mappings
    # whose case mappings (upcase, downcase, swapcase and the case folding) are
    # either itself or one other code, its uppercase (for a lowercase code) or its
    # lowercase (for an uppercase code, also its case folding), maps by the
    # distance to it. Returns the index of the distance of each such code (1..127
    # for a lowercase code, 129..255 for an uppercase code) and the distances by
    # the index (INK_UNICODE_CASE_SIMPLE_DELTAS; 0 at 0 and 128).
    def simple_case_deltas(case_map, classes)
      index = { lower: {}, upper: {} }
      simple = {}
      case_map.mappable_codes.each do |code|
        next if code < 0x80 || classes[code].anybits?(CONDITIONAL) || Unicode::CaseMap::LANGUAGE_RULE_CODES.include?(code)

        up = case_map.case_map(:upper, [code])
        down = case_map.case_map(:lower, [code])
        swap = case_map.case_map(:swap, [code])
        fold = case_map.fold([code])
        kind, other =
          if down == [code] && up.size == 1 && up != [code] && swap == up && fold == [code] then [:lower, up[0]]
          elsif up == [code] && down.size == 1 && down != [code] && swap == down && fold == down then [:upper, down[0]]
          end
        next unless kind

        table = index[kind]
        table[other - code] ||= table.size + 1
        raise "too many distances of the #{kind} codes" if table.size > 127

        simple[code] = kind == :lower ? table[other - code] : 0x80 | table[other - code]
      end
      deltas = Array.new(256, 0)
      index[:lower].each { |delta, i| deltas[i] = delta }
      index[:upper].each { |delta, i| deltas[0x80 | i] = delta }
      [simple, deltas]
    end

    # Writes the table of the information of the codes (`case_info`): the
    # distances of the simple mappings, and the three stages, whose third holds the
    # information itself.
    def emit_case_info(out, trie, infos, deltas)
      out.puts '// The distances of the simple mappings (the field `simple` of'
      out.puts '// ink_unicode_case_info): 1..127 to the uppercase of a lowercase code, and'
      out.puts '// 129..255 to the lowercase of an uppercase code.'
      out.puts 'const int32_t INK_UNICODE_CASE_SIMPLE_DELTAS[256] = {'
      deltas.each_slice(16) { |slice| out.puts "  #{slice.join(', ')}," }
      out.puts '};'
      out.puts

      info_list = infos.keys
      out.puts '// The information of the codes: the item (0, a fold item i as i + 1, or a'
      out.puts '// case map item j as 0x8000 | (j + 1)), the classes (INK_CASE_CONTEXT_*) and'
      out.puts '// the simple mapping (INK_UNICODE_CASE_SIMPLE_DELTAS), the third stage of a'
      out.puts '// three-stage table (INK_UNICODE_CASE_INFO_STAGE1 and'
      out.puts '// INK_UNICODE_CASE_INFO_STAGE2). Shared with src/encoding/encoding.c through'
      out.puts "// #{File.basename(generated_source('src/encoding', 'case_info_unicode.h'))}."
      out.puts 'const struct ink_unicode_case_info INK_UNICODE_CASE_INFOS[] = {'
      trie.stage3.each { |index| out.printf("  {0x%04X, %d, %d},\n", *info_list[index]) }
      out.puts '};'
      out.puts
      stage_bytes = [1, 2].sum { |i| trie.public_send(:"stage#{i}").size * trie.stage_type(i)[/\d+/].to_i / 8 }
      warn "case info trie: #{stage_bytes + (trie.stage3.size * 4)} bytes " \
           "(b2=#{trie.b2}, b3=#{trie.b3}), #{infos.size} infos"
      trie.emit_tables(out, 'INK_UNICODE_CASE_INFO', stages: 1..2)
      out.puts
    end

    # The information of the codes: `[trie, infos, classes, deltas]`.
    def case_info(version, case_map)
      core_props, = Unicode::UCD.load_core_props(version)
      props = Unicode::UCD.load_props(version)
      ccc = Unicode::UCD.load_ccc(version)
      sets = {
        'CC_CASED' => core_props.fetch('Cased'),
        'CC_CASE_IGNORABLE' => core_props.fetch('Case_Ignorable'),
        'CC_SOFT_DOTTED' => props.fetch('Soft_Dotted'),
        'CC_CCC_ZERO' => ccc.fetch('0'),
        'CC_CCC_ABOVE' => ccc.fetch('230'),
      }

      # Split the code space at every boundary, and give each piece its classes.
      bounds = [0, 0x110000]
      sets.each_value { |set| set.each_range { |r| bounds << r.begin << (r.end + 1) } }
      bounds = bounds.uniq.sort
      pieces = []
      bounds.each_cons(2) do |from, to|
        classes = sets.sum { |name, set| set.include?(from) ? CONTEXT_CLASSES[name] : 0 }
        next if classes == CONTEXT_CLASSES['CC_CCC_ZERO'] # the default

        if pieces.last && pieces.last[1] == from - 1 && pieces.last[2] == classes
          pieces.last[1] = to - 1
        else
          pieces << [from, to - 1, classes]
        end
      end

      # The information of each code: its item (a fold item i as i + 1, a case
      # map item j as 0x8000 | (j + 1), or 0), its classes and its simple mapping
      # (`simple_case_deltas`), in the third stage of a three-stage table (three
      # reads per code).
      fold_index = case_map.fold_items.keys.sort.each_with_index.to_h
      case_map_index = case_map.case_map_items.keys.sort.each_with_index.to_h
      raise 'too many fold items' if fold_index.size >= 0x8000

      classes = Hash.new(CONTEXT_CLASSES['CC_CCC_ZERO'])
      pieces.each { |from, to, c| (from..to).each { classes[it] = c } }
      # The first codes of the 2- and 3-code foldings, to skip the lookups of the
      # reverse of them for the other codes.
      case_map.unfold_items.each_key do |to_codes|
        next if to_codes.size < 2

        classes[to_codes.first] |= to_codes.size == 2 ? UNFOLD2_HEAD : UNFOLD3_HEAD
      end
      # The codes with mappings of SpecialCasing.txt with a condition or a
      # language, to skip the search of them for the other codes.
      Unicode::UCD.send(:load_file, version, :ucd, 'SpecialCasing.txt') do |code, _lower, _title, _upper, conditions|
        classes[code.to_i(16)] |= CONDITIONAL unless conditions.empty?
      end
      simple, deltas = simple_case_deltas(case_map, classes)
      codes = (classes.keys + fold_index.keys + case_map_index.keys).uniq
      default_info = [0, CONTEXT_CLASSES['CC_CCC_ZERO'], 0]
      infos = { default_info => 0 }
      values = {}
      codes.each do |code|
        item =
          if fold_index.key?(code) then fold_index[code] + 1
          elsif case_map_index.key?(code) then 0x8000 | (case_map_index[code] + 1)
          else 0
          end
        info = [item, classes[code], simple.fetch(code, 0)]
        values[code] = infos[info] ||= infos.size
      end

      # The third stage holds the information itself (a struct of 4 bytes), not
      # its index, so that a lookup reads one table less.
      [Unicode::Trie.new(values, value_bytes: 4), infos, classes, deltas]
    end

    # The information of the codes, and the data for the conditions of
    # SpecialCasing.txt: the simple mappings of the codes whose full mappings
    # differ, and the conditional mappings.
    def case_context(out, version, case_map)
      trie, infos, _, deltas = case_info(version, case_map)
      emit_case_info(out, trie, infos, deltas)

      # The simple mappings (UnicodeData.txt) of the codes whose full mappings
      # (SpecialCasing.txt, unconditional) differ: the case mapping of a mapped
      # charset falls back to them when the full mapping is out of the charset.
      simple = []
      full_specials = {}
      Unicode::UCD.send(:load_file, version, :ucd, 'SpecialCasing.txt') do |code, lower, title, upper, conditions|
        next unless conditions.empty?

        full_specials[code.to_i(16)] = [lower, title, upper].map { |v| v.split.map { it.to_i(16) } }
      end
      Unicode::UCD.send(:load_file, version, :ucd, 'UnicodeData.txt') do |code, *fields|
        next if code.start_with?('<')

        code = code.to_i(16)
        full = full_specials[code] or next
        upper, lower, title = fields[11..13].map { |v| v.empty? ? code : v.to_i(16) }
        title = upper if fields[13].empty? && !fields[11].empty?
        [[lower, full[0]], [title, full[1]], [upper, full[2]]].each_with_index do |(s, f), kind|
          simple << [code, kind, s] if f != [s]
        end
      end
      simple.sort!
      out.puts '// The simple mappings (kind 0: lower, 1: title, 2: upper) of the codes whose full'
      out.puts '// mappings differ, sorted by code and kind.'
      out.puts 'static const struct unicode_simple_case_map UNICODE_SIMPLE_CASE_MAPS[] = {'
      simple.each { |code, kind, s| out.printf("  {0x%04X, %d, 0x%04X},\n", code, kind, s) }
      out.puts '};'
      out.puts

      # The conditional mappings (with a condition or a language). `tr` and `az`
      # have the same mappings.
      maps = []
      Unicode::UCD.send(:load_file, version, :ucd, 'SpecialCasing.txt') do |code, lower, title, upper, conditions|
        next if conditions.empty?

        words = conditions.split
        language = words.find { LANGUAGES.key?(it) }
        condition = (words - [language]).first || 'None'
        raise "unknown condition: #{conditions}" unless CONDITIONS.include?(condition)

        codes = [lower, title, upper].map { |v| v.split.map { it.to_i(16) } }
        raise "too long: #{code}" if codes.any? { it.size > 3 }

        maps << [code.to_i(16), LANGUAGES.fetch(language), condition, *codes]
      end
      maps.uniq!
      maps.sort_by! { |code, language, condition| [code, language, CONDITIONS.index(condition)] }

      out.puts '// The mappings of SpecialCasing.txt with a condition or a language, sorted by code.'
      out.puts 'static const struct unicode_conditional_case_map UNICODE_CONDITIONAL_CASE_MAPS[] = {'
      maps.each do |code, language, condition, lower, title, upper|
        arrays = [lower, title, upper].map { |c| "{#{(c + ([0] * (3 - c.size))).map { format('0x%04X', it) }.join(', ')}}" }
        out.printf("  {0x%04X, CASE_LANGUAGE_%s, INK_CASE_CONDITION_%s, %d, %d, %d, %s},\n",
                   code, language, condition.upcase, lower.size, title.size, upper.size, arrays.join(', '))
      end
      out.puts '};'
    end
  end
end
