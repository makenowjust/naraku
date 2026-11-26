# frozen_string_literal: true

require_relative 'unicode/case_map'
require_relative 'unicode/trie'

GPERF_COMMAND = %w[gperf -L ANSI-C -c -j1 -i0 -t -C -P -T -E].freeze

# The keys of the tables are binary (big-endian code points, which contain NUL
# bytes), so `strncmp` in gperf's lookup stops at a NUL and wrongly reports a
# match for a different key with the same hash (e.g. U+002C and U+0077).
# All keys of a table have the same length, so compare them with `memcmp`.
def binary_key_lookup(source)
  fixed = source.gsub("!strncmp (str + 1, s + 1, len - 1) && s[len] == '\\0'", '!memcmp (str + 1, s + 1, len - 1)')
  raise 'failed to fix the key comparison of gperf' if fixed.include?('strncmp')

  fixed
end

def gen_unicode(case_map)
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
  puts 'static const struct unicode_fold_item UNICODE_FOLD_ITEMS[] = {'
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

    printf "  {0x%04X, %s, {%s}},\n", from_code, to_type_flags.join('|'), to_codes.map { |c|
      format('0x%04X', c)
    }.join(', ')
  end
  puts '};'
  puts

  puts 'static const struct unicode_case_map_item UNICODE_CASE_MAP_ITEMS[] = {'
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

    printf "  {0x%04X, %s, 0x%04X},\n", from_code, type_flags.join('|'), to_code
  end
  puts '};'
  puts

  puts '#define SL(index) (index << UNICODE_SPECIAL_LENGTH_SHIFT)'

  puts 'static const uint32_t UNICODE_SPECIALS[] = {'
  special_array.each do |item|
    print ' '
    item.each do |(length, to_codes)|
      to_codes.each_with_index do |to_code, i|
        if i.zero?
          printf ' SL(%d) | 0x%04X,', length, to_code
        else
          printf ' 0x%04X,', to_code
        end
      end
    end
    puts
  end
  puts '};'
  puts '#undef SL'

  # The items are found through the three-stage table of gen_case_context.

  unfold_index_count_shift = fold_items.size.bit_length
  puts "#define UNICODE_UNFOLD_INDEX_COUNT_SHIFT #{unfold_index_count_shift}"
  puts '#define UNICODE_UNFOLD_INDEX_COUNT_MASK ((1 << UNICODE_UNFOLD_INDEX_COUNT_SHIFT) - 1)'
  puts '#define UNICODE_UNFOLD_INDEX(index) ((index) & UNICODE_UNFOLD_INDEX_COUNT_MASK)'
  puts '#define UNICODE_UNFOLD_INDEX_COUNT(index) ((index) >> UNICODE_UNFOLD_INDEX_COUNT_SHIFT)'
  puts '#define UI(index) (index << UNICODE_UNFOLD_INDEX_COUNT_SHIFT)'

  puts
  puts 'static const size_t UNICODE_UNFOLD_INDICES[] = {'
  unfold_indices = {}
  unfold_index_length = 0
  unfolds.each do |to_codes_len, items|
    unfold_indices[to_codes_len] = []
    indices = items.group_by { |(to_codes, _)| to_codes }.sort
    indices.each do |to_codes, items|
      unfold_indices[to_codes_len] << [to_codes, unfold_index_length]
      fold_item_indices = items.map { |(_, fold_item_index)| fold_item_index }
      unfold_index_length += fold_item_indices.length
      print ' '
      fold_item_indices.each_with_index do |index, i|
        if i.zero?
          printf ' UI(%d) | %d,', fold_item_indices.length, index
        else
          printf ' %d,', index
        end
      end
      puts
    end
  end
  puts '};'
  puts '#undef UI'

  # The reverse of the 1-code foldings: a three-stage table of the index + 1
  # (performance-at-least-onigmo). The longer ones are in gperf tables.
  unfold1 = unfold_indices.fetch(1).to_h { |(to_codes, unfold_index)| [to_codes.first, unfold_index + 1] }
  raise 'too many unfold indices' if unfold1.values.max >= 0x10000

  trie = Unicode::Trie.new(unfold1)
  warn "unfold1 trie: #{trie.size} bytes (b2=#{trie.b2}, b3=#{trie.b3})"
  puts
  puts '// The reverse of the 1-code foldings: the index in UNICODE_UNFOLD_INDICES + 1, or 0.'
  trie.emit($stdout, 'UNICODE_UNFOLD1', 'unicode_unfold1_index')

  unfold_indices.each do |to_codes_len, items|
    next if to_codes_len == 1

    unfold_table_source = IO.popen(
      [*GPERF_COMMAND, '-H', "unicode_unfold#{to_codes_len}_table_hash", '-Q', "unicode_unfold#{to_codes_len}_table_pool", '-N',
       "unicode_unfold#{to_codes_len}_table_lookup", { err: :err }], 'w+'
    ) do |io|
      io.puts '%{'
      io.puts '%}'
      io.puts 'struct unicode_table_entry;'
      io.puts '%%'
      items.each do |(to_codes, unfold_index)|
        to_codes_str = to_codes.flat_map do |to_code|
          3.times.map { |i| to_code[i * 8, 8] }.reverse.map { |part| format('\\x%.2x', part) }
        end.join
        io.puts format('%-20s %d', "\"#{to_codes_str}\",", unfold_index)
      end
      io.puts '%%'
      io.close_write

      io.read
        .gsub(%r{/\*FALLTHROUGH\*/}, 'NARAKU_FALLTHROUGH;')
        .gsub('{-1}', '{-1, 0}')
        .gsub('offsetof', '(uint16_t)offsetof')
    end

    puts
    puts binary_key_lookup(unfold_table_source)
  end
end

# The data for the conditions of SpecialCasing.txt (the Unicode Standard, 3.13,
# Table 3-17): the classes of the codes, and the conditional mappings.
# The values are NK_CASE_CONTEXT_* of include/naraku_charset_internal.h.
CONTEXT_CLASSES = {
  'CC_CASED' => 1, 'CC_CASE_IGNORABLE' => 2, 'CC_SOFT_DOTTED' => 4, 'CC_CCC_ZERO' => 8, 'CC_CCC_ABOVE' => 16
}.freeze
# The order is NK_CASE_CONDITION_* of include/naraku_charset_internal.h.
CONDITIONS = %w[None Final_Sigma After_Soft_Dotted More_Above Before_Dot Not_Before_Dot After_I].freeze
LANGUAGES = { nil => 'NONE', 'lt' => 'LITHUANIAN', 'tr' => 'TURKIC', 'az' => 'TURKIC' }.freeze

def gen_case_context(version, case_map, lookup_only: false)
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
  # map item j as 0x8000 | (j + 1), or 0) and its classes, through a
  # three-stage table (one lookup per code; performance-at-least-onigmo).
  fold_index = case_map.fold_items.keys.sort.each_with_index.to_h
  case_map_index = case_map.case_map_items.keys.sort.each_with_index.to_h
  raise 'too many fold items' if fold_index.size >= 0x8000

  classes = Hash.new(CONTEXT_CLASSES['CC_CCC_ZERO'])
  pieces.each { |from, to, c| (from..to).each { classes[it] = c } }
  codes = (classes.keys + fold_index.keys + case_map_index.keys).uniq
  default_info = [0, CONTEXT_CLASSES['CC_CCC_ZERO']]
  infos = { default_info => 0 }
  values = {}
  codes.each do |code|
    item =
      if fold_index.key?(code) then fold_index[code] + 1
      elsif case_map_index.key?(code) then 0x8000 | (case_map_index[code] + 1)
      else 0
      end
    info = [item, classes[code]]
    values[code] = infos[info] ||= infos.size
  end

  trie = Unicode::Trie.new(values)
  return [trie, infos] if lookup_only

  puts '// The information of the codes: the item (0, a fold item i as i + 1, or a'
  puts '// case map item j as 0x8000 | (j + 1)) and the classes (NK_CASE_CONTEXT_*).'
  puts '// Shared with src/encoding.c through case_info_unicode.gen.h.'
  puts 'const struct nk_unicode_case_info NK_UNICODE_CASE_INFOS[] = {'
  infos.each_key { |item, c| printf("  {0x%04X, %d},\n", item, c) }
  puts '};'
  puts
  warn "case info trie: #{trie.size} bytes (b2=#{trie.b2}, b3=#{trie.b3}), #{infos.size} infos"
  trie.emit_tables($stdout, 'NK_UNICODE_CASE_INFO')
  puts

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

  puts '// The mappings of SpecialCasing.txt with a condition or a language, sorted by code.'
  puts 'static const struct unicode_conditional_case_map UNICODE_CONDITIONAL_CASE_MAPS[] = {'
  maps.each do |code, language, condition, lower, title, upper|
    arrays = [lower, title, upper].map { |c| "{#{(c + ([0] * (3 - c.size))).map { format('0x%04X', it) }.join(', ')}}" }
    printf("  {0x%04X, CASE_LANGUAGE_%s, NK_CASE_CONDITION_%s, %d, %d, %d, %s},\n",
           code, language, condition.upcase, lower.size, title.size, upper.size, arrays.join(', '))
  end
  puts '};'
end

version = ARGV[0]
if version && ARGV[1] == '--unicode-lookup'
  # The declarations of the table of the information of the codes, for the
  # files other than src/charset_unicode.c (performance-at-least-onigmo).
  trie, = gen_case_context(version, Unicode::CaseMap.new(version), lookup_only: true)
  puts '// This file is generated by `tools/gen_case_map.rb --unicode-lookup`. DO NOT EDIT!'
  puts
  trie.emit_declarations($stdout, 'NK_UNICODE_CASE_INFO', 'nk_unicode_case_info_index')
  exit
end
if version.nil? || ARGV[1] != '--unicode'
  warn 'usage: gen_case_map.rb UNICODE_VERSION --unicode'
  exit 1
end

puts '// This file is generated by `tools/gen_case_map.rb`. DO NOT EDIT!'
puts

case_map = Unicode::CaseMap.new(version)
gen_unicode(case_map)
puts
gen_case_context(version, case_map)
