# frozen_string_literal: true

require_relative 'unicode/case_map'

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

  fold_table_source = IO.popen(
    [*GPERF_COMMAND, '-H', 'unicode_fold_table_hash', '-Q', 'unicode_fold_table_pool', '-N',
     'unicode_fold_table_lookup', { err: :err }], 'w+'
  ) do |io|
    io.puts '%{'
    io.puts '%}'
    io.puts 'struct unicode_table_entry;'
    io.puts '%%'

    fold_items.each_with_index do |(from_code, _), index|
      from_code_str = 3.times.map { |i| from_code[i * 8, 8] }.reverse.map { |part| format('\\x%.2x', part) }.join
      io.puts format('%-20s %d', "\"#{from_code_str}\",", index)
    end
    io.puts '%%'
    io.close_write

    io.read
      .gsub(%r{/\*FALLTHROUGH\*/}, 'NARAKU_FALLTHROUGH;')
      .gsub('{-1}', '{-1, 0}')
      .gsub('offsetof', '(uint16_t)offsetof')
  end

  puts binary_key_lookup(fold_table_source)

  case_map_table_source = IO.popen(
    [*GPERF_COMMAND, '-H', 'unicode_case_map_table_hash', '-Q', 'unicode_case_map_table_pool', '-N',
     'unicode_case_map_table_lookup', { err: :err }], 'w+'
  ) do |io|
    io.puts '%{'
    io.puts '%}'
    io.puts 'struct unicode_table_entry;'
    io.puts '%%'

    case_map_items.each_with_index do |(from_code, _), index|
      from_code_str = 3.times.map { |i| from_code[i * 8, 8] }.reverse.map { |part| format('\\x%.2x', part) }.join
      io.puts format('%-20s %d', "\"#{from_code_str}\",", index)
    end
    io.puts '%%'
    io.close_write

    io.read
      .gsub(%r{/\*FALLTHROUGH\*/}, 'NARAKU_FALLTHROUGH;')
      .gsub('{-1}', '{-1, 0}')
      .gsub('offsetof', '(uint16_t)offsetof')
  end

  puts binary_key_lookup(case_map_table_source)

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

  unfold_indices.each do |to_codes_len, items|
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

version = ARGV[0]
if version.nil? || ARGV[1] != '--unicode'
  warn 'usage: gen_case_map.rb UNICODE_VERSION --unicode'
  exit 1
end

puts '// This file is generated by `tools/gen_case_map.rb`. DO NOT EDIT!'
puts

gen_unicode(Unicode::CaseMap.new(version))
