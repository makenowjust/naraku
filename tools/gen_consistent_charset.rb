# frozen_string_literal: true

# Generates the C tables of the consistent charset of a non-Unicode encoding
# (see `include/naraku/internal/charset.h`): the table from codes to Unicode,
# the user-defined area, the valid codes, the case folding, and the strings of
# the properties of strings of emoji in its codes. The sets of the properties
# of characters are not in the tables: they are derived at run time from the
# table and the Unicode properties, and cached by the host.
#
# The table from codes to Unicode is the correct data of
# `tools/lib/compat_rules.rb` (the original tables and the alignments to Ruby's
# converters), without the quirks of Onigmo.
# The properties are derived from it at run time.
#
# Usage:
#
#   ruby tools/gen_consistent_charset.rb UNICODE_VERSION NAME SYMBOL SCHEME > src/encoding/charset/generated/charset_NAME_consistent.gen.c

require_relative 'lib/compat_rules'
require_relative 'lib/constant_start'
require_relative 'lib/string_props_table'
require_relative 'lib/unicode/normalization'
require_relative 'lib/encodings'

version, name, symbol, scheme = ARGV
abort 'usage: gen_consistent_charset.rb UNICODE_VERSION NAME SYMBOL SCHEME' unless version && name && symbol && scheme

# The user-defined areas (Co, as Unicode's private use area), and the
# character sets that only Emacs defines in Emacs-Mule (Co).
# (The user-defined area of Windows-31J is mapped to the private use area.)
USER_DEFINED_AREAS = {
  'shift_jis' => [0xF040..0xF9FC],
  'euc_jp' => [0xF5A1..0xFEFE, 0x8FF5A1..0x8FFEFE],
  # KS X 1001: the rows 41 and 94 are for user-defined characters (as in CP949, which does not map them).
  'euc_kr' => [0xC9A1..0xC9FE, 0xFEA1..0xFEFE],
  'cp949' => [0xC9A1..0xC9FE, 0xFEA1..0xFEFE],
  # GB2312: the rows 10..15 and 88..94, the user-defined areas 1 and 2 of GBK and GB 18030.
  'gb2312' => [0xAAA1..0xAFFE, 0xF8A1..0xFEFE],
  # GB12345: the same, without its rows 88 and 89 (which have characters).
  'gb12345' => [0xAAA1..0xAFFE, 0xFAA1..0xFEFE],
  # GBK: the user-defined areas 1 (AAA1..AFFE) and 2 (F8A1..FEFE) with the second bytes A1..FE, and 3
  # (A140..A7A0) with the second bytes 40..A0 (the codes between are GBK/4 and GBK/5).
  'gbk' => [*[*0xAA..0xAF, *0xF8..0xFE].map { ((it << 8) | 0xA1)..((it << 8) | 0xFE) },
            *(0xA1..0xA7).map { ((it << 8) | 0x40)..((it << 8) | 0xA0) }],
  'big5' => [0xFA40..0xFEFE],
  'emacs_mule' => CompatRules.emacs_mule_private_use,
  'stateless_iso_2022_jp_kddi' => CompatRules::STATELESS_KDDI_EMOJI_ROWS,
}.freeze

# The code of the index `index` of the linear area (as `linear_code` of src/encoding/charset/mapped.c).
def linear_code(form, index)
  return index if form == UNICODE_LINEAR_FORM
  raise "unknown form of linear ranges: #{form}" unless form == 'INK_CHARSET_LINEAR_GB18030_FOUR_BYTE'

  ((((index / 12_600) + 0x81) << 24) | ((((index / 1260) % 10) + 0x30) << 16) | ((((index / 10) % 126) + 0x81) << 8) |
   ((index % 10) + 0x30))
end

# The linear form of the code points as themselves (the UTF-8 of the Japanese
# mobile carriers): a code point out of the linear ranges is in the table from
# codes to Unicode, and a character may have a code in both (U+2600 and the
# private use character of an emoji of it).
UNICODE_LINEAR_FORM = 'INK_CHARSET_LINEAR_UNICODE'

# The sets of properties given directly to codes without a Unicode mapping
# (characters not in Unicode yet): the properties of a character of Unicode,
# without the ones of the code point itself (its block, its age, and the
# properties of a list of code points: Unified_Ideograph, Radical).
DIRECT_PROPS_SETS = {
  # An ideograph: Lo, Han, Ideographic (as U+4E00).
  'han-ideograph' => 0x4E00,
  # A radical or a component of ideographs: So, Han (as the Kangxi radical U+2F00).
  'han-component' => 0x2F00,
}.freeze
DIRECT_PROPS_EXCLUDED = /\A(BLOCK_|AGE_|UNIFIED_IDEOGRAPH\z|RADICAL\z)/

# Apple's transcoding hints (U+F860..U+F87F of MacJapanese's JAPANESE.TXT):
# not characters of the text.
APPLE_TRANSCODING_HINTS = 0xF860..0xF87F

cs = CompatRules.charset(name)
case_map = Unicode::CaseMap.shared(version)
unicode_form = cs.linear && cs.linear[:form] == UNICODE_LINEAR_FORM

# Codes mapped to the same Unicode character (e.g. EUC-JP 0x7E and 0x8FA2B7,
# both U+007E): the reverse table (for the case mapping) maps the character to
# the smallest code, and the case folding keeps each uncased one alone
# (`restrict` keeps a code that folds to itself).
code_of = {}
cs.unicode.sort.each { |code, u| code_of[u] ||= code }
folds = []
# The linear area (the four-byte codes of GB18030): `code_of` also finds the characters
# of the linear ranges, and the characters of the ranges that fold have their
# foldings (`build_folds` covers the codes of `unicode` only).
if cs.linear
  linear_code_of = lambda do |u|
    first, _, base = cs.linear[:ranges].find { |a, b, v| u >= v && u - v <= b - a }
    index = first ? first + u - base : cs.linear.fetch(:exceptions, {}).key(u)
    index && linear_code(cs.linear[:form], index)
  end
  code_of.default_proc = proc { |_, u| linear_code_of.call(u) }
  # With the code points as themselves, every character has its own code
  # point as its code (the one its folding goes to), besides the table.
  code_of.clear if unicode_form
  # With the code points as themselves, the codes of the linear ranges fold
  # as in Unicode at run time, and the tables have only the codes out of them.
  unless unicode_form
    explicit = cs.unicode.values.to_set
    linear_unicode = case_map.fold_items.keys.filter_map do |u|
      code = linear_code_of.call(u) unless explicit.include?(u)
      code && [code, u]
    end.to_h
    linear_cs = CompatRules::Charset.new(name: cs.name, encoding: cs.encoding, codes: linear_unicode.keys.sort,
                                         unicode: linear_unicode, place: {})
    folds += CompatRules.build_folds(linear_cs, case_map, code_of)
  end
end
folds += CompatRules.build_folds(cs, case_map, code_of)
# The codes of one cased character (e.g. the Roman numerals of NEC and of IBM
# in Windows-31J) are in one class (only the cased ones: the duplicated codes
# of a kanji do not match each other under `/i`): a code
# other than the smallest one folds to it when its character folds to itself.
cs.unicode.group_by { |_, u| u }.each do |u, entries|
  codes = entries.map(&:first)
  codes << linear_code_of.call(u) if unicode_form && linear_code_of.call(u)
  next if codes.size < 2

  cased = %i[lower upper title].any? { case_map.case_map(it, [u]) != [u] } || case_map.fold([u], mode: :full) != [u]
  next unless cased

  codes.sort.each do |code|
    next if code == code_of[u] || folds.any? { it.code == code }

    folds << CompatCharset::Fold.new(code:, to: [code_of[u]], full_only: false)
  end
end
# The case of a code mapped to a sequence is the case of the sequence: it folds to the code mapped to the folding of its
# sequence, character by character, if the charset has one (e.g. MacJapanese
# 0x85AB "XIII" folds to 0x85BF "xiii"; no sequence of JIS X 0213 has one). As
# for a character, the codes of one cased sequence are one class, and the codes
# of an uncased one (e.g. the same emoji of SJIS-SoftBank at two codes) stay
# apart.
code_of_sequence = cs.sequences.sort.group_by(&:last).transform_values { it.first.first }
cs.sequences.sort.each do |code, seq|
  targets = %i[simple full].map do |mode|
    folded = seq.flat_map { case_map.fold([it], mode:) }
    cased = folded != seq || %i[lower upper title].any? { |type| seq.any? { case_map.case_map(type, [it]) != [it] } }
    cased ? code_of_sequence[folded] : nil
  end
  simple, full = targets
  folds << CompatCharset::Fold.new(code:, to: [simple], full_only: false) if simple && simple != code
  folds << CompatCharset::Fold.new(code:, to: [full], full_only: true) if full && full != code && full != simple
end
folds = folds.sort_by { |fold| [fold.code, fold.full_only ? 1 : 0] }
unfolds = folds.sort_by { |fold| [fold.to.size, *fold.to, fold.code] }
raise 'too long folding' if folds.any? { it.to.size > 3 }

# The Unicode character of a code of the linear ranges of the code points as
# themselves (nil out of them).
linear_unicode_of = lambda do |code|
  first, _, base = cs.linear[:ranges].find { |a, b, _| code.between?(a, b) } if unicode_form
  first && (base + code - first)
end
# With the code points as themselves, the case folding of a code of the linear
# ranges is the one of Unicode without the locales (`nk_encoding_fold` reads
# Unicode for it), and the tables of the case folding and of the constant names
# have only the codes out of the ranges (the codes of the table above). Those
# must have no case in Unicode as code points (the private use characters), so
# that Unicode does not fold them, and fold only to codes of the ranges.
if unicode_form
  catalog = Unicode::CharPropCatalog.shared(version)
  cased_as_code_points = %w[UPPER LOWER].map { |name| catalog.char_props.find { it.constant_name == name } }
  (cs.unicode.keys | cs.sequences.keys).each do |code|
    raise format('U+%04X is out of the linear ranges and in the ranges', code) if linear_unicode_of.call(code)

    folds_itself = %i[simple full].all? { case_map.fold([code], mode: it) == [code] }
    if !folds_itself || cased_as_code_points.any? { it.range_set.include?(code) }
      raise format('U+%04X is out of the linear ranges and has a case in Unicode', code)
    end
  end
  folds.each do |fold|
    raise format('U+%04X folds to a code out of the linear ranges', fold.code) unless fold.to.all? { linear_unicode_of.call(it) == it }
  end
end

user_defined = USER_DEFINED_AREAS.fetch(name, []).flat_map(&:to_a).to_set
valid = cs.codes
private_use = valid.select do |code|
  user_defined.include?(code) && !cs.unicode.key?(code) && !cs.sequences.key?(code) && !cs.direct_props.key?(code)
end
raise 'a code with direct properties has a mapping' if cs.direct_props.any? { |code, _| cs.unicode.key?(code) }

# The case mapping of strings of a mapped charset goes through Unicode, and a
# code without a Unicode character stays as it is (`case_map_any` of
# src/encoding/encoding.c), as its case folding: that is right only because
# such a code has no case. So a code without a mapping has no case in either
# mode: the properties given directly have no case, and a code with case in
# the compat charset of an encoding of this charset has a mapping here.
catalog = Unicode::CharPropCatalog.shared(version)
case_props = %w[UPPER LOWER CASED CHANGES_WHEN_CASEMAPPED GENERAL_CATEGORY_CASED_LETTER].map do |prop_name|
  catalog.char_props.find { it.constant_name == prop_name } or raise "no property #{prop_name}"
end
DIRECT_PROPS_SETS.each do |set, like|
  cased = case_props.any? { it.range_set.include?(like) } ||
          %i[lower upper title].any? { case_map.case_map(it, [like]) != [like] } ||
          %i[simple full].any? { case_map.fold([like], mode: it) != [like] }
  raise "the properties given directly (#{set}) have a case" if cased
end
# The index of a code of the four-byte area of GB18030 (as `linear_code`, reversed).
def linear_index(code)
  bytes = [code >> 24, (code >> 16) & 0xFF, (code >> 8) & 0xFF, code & 0xFF]
  return nil unless bytes[0].between?(0x81, 0xFE) && bytes[1].between?(0x30, 0x39) &&
                    bytes[2].between?(0x81, 0xFE) && bytes[3].between?(0x30, 0x39)

  ((((bytes[0] - 0x81) * 10) + bytes[1] - 0x30) * 1260) + ((bytes[2] - 0x81) * 10) + bytes[3] - 0x30
end
mapped = lambda do |code|
  next true if cs.unicode.key?(code) || cs.sequences.key?(code)
  next false unless cs.linear
  next !linear_unicode_of.call(code).nil? if unicode_form

  index = linear_index(code)
  !index.nil? && (cs.linear[:ranges].any? { |a, b, _| index.between?(a, b) } || cs.linear.fetch(:exceptions, {}).key?(index))
end
consistent_name = symbol.delete_prefix('ink_charset_')
ENCODINGS.values.select { it[3] == consistent_name }.map { it[2] }.uniq.each do |compat|
  # A Unicode compat charset: the codes of the table out of the linear ranges
  # have no case in Unicode (checked above), and the others map to themselves.
  next if compat.start_with?('unicode') || compat == consistent_name

  compat_name, = COMPAT_CHARSETS.find { |_, (compat_symbol, _)| compat_symbol == "ink_charset_#{compat}" }
  raise "no compat charset #{compat}" unless compat_name

  table, case_map_table = CompatRules.build(compat_name, version)
  cased = table.props.select { %w[UPPER LOWER].include?(it.constant_name) }.flat_map { it.ranges.flat_map { |a, b| [*a..b] } }
  cased += table.folds.flat_map { [it.code, *it.to] }
  cased += case_map_table.maps.reject { it.to == [it.code] }.flat_map { [it.code, *it.to] }
  unmapped = cased.uniq.sort.reject { mapped.call(it) }
  next if unmapped.empty?

  raise "codes with case in #{compat} have no Unicode character: #{unmapped.first(8).map { format('0x%X', it) }.join(' ')}"
end

def ranges_of(codes)
  codes.slice_when { |a, b| b != a + 1 }.map { [it.first, it.last] }
end

def hex(code) = format('0x%X', code)

def to_initializer(to) = "{#{(to + ([0] * (3 - to.size))).map { hex(it) }.join(', ')}}"

# The names of the static tables: the symbol without the prefix of the library.
prefix = symbol.delete_prefix('ink_').upcase

puts '// This file is generated by `tools/gen_consistent_charset.rb`. DO NOT EDIT!'
puts "// The consistent charset for #{cs.encoding}: the table from codes to Unicode #{version}"
puts '// (data/mappings with the alignments of tools/lib/compat_rules.rb), and the'
puts '// case folding restricted to the characters of the charset.'
if unicode_form
  puts '// The codes of the linear ranges are the code points as themselves: their case'
  puts '// folding and their constant names are those of Unicode, and the tables of'
  puts '// them have only the codes out of the ranges.'
end
puts
puts '#include <naraku/internal/charset.h>'
puts

# The table from codes to Unicode, by rows of 256 codes (the BMP characters as
# 16-bit values; the others as exceptions).
# The codes mapped to a sequence (JIS X 0213, MacJapanese) have the properties
# of the base character: the first character that
# is not one of Apple's transcoding hints (U+F860..U+F87F of MacJapanese's
# JAPANESE.TXT: the grouping hints come before the characters, and the variant
# tags after them). Their case is by sequence (the folds above, and the case
# mapping below).
forward = cs.unicode.merge(cs.sequences.transform_values { |seq| seq.find { !APPLE_TRANSCODING_HINTS.cover?(it) } })
rows = forward.keys.group_by { it >> 8 }.sort
values = []
row_entries = []
exceptions = []
rows.each do |row, codes|
  first = codes.map { it & 0xFF }.min
  last = codes.map { it & 0xFF }.max
  row_entries << [row, first, last - first + 1, values.size]
  (first..last).each do |b|
    u = forward[(row << 8) | b]
    if u.nil?
      values << 0
    elsif u > 0xFFFE
      values << 0xFFFF
      exceptions << [(row << 8) | b, u]
    else
      raise 'U+0000 is only for the code 0' if u.zero? && ((row << 8) | b) != 0

      values << u
    end
  end
end
puts "static const ink_charset_mapping_row_t #{prefix}_MAPPING_ROWS[] = {"
row_entries.each_slice(4) { |slice| puts "  #{slice.map { |r, f, c, o| "{#{hex(r)}, #{hex(f)}, #{c}, #{o}}," }.join(' ')}" }
puts '};'
puts
puts "static const uint16_t #{prefix}_MAPPING_VALUES[] = {"
values.each_slice(12) { |slice| puts "  #{slice.map { hex(it) }.join(', ')}," }
puts '};'
puts
puts "static const ink_charset_mapping_t #{prefix}_MAPPING_EXCEPTIONS[] = {"
exceptions.each { |code, u| puts "  {#{hex(code)}, #{hex(u)}}," }
puts '  {0, 0},' if exceptions.empty?
puts '};'
puts

# The reverse table: only the characters that a case mapping or the Unicode
# normalization can give (a mapping to the character itself needs no entry:
# the character stays).
targets = Set.new
case_map.mappable_codes.each do |u|
  outputs = %i[lower upper title].flat_map do |type|
    [case_map.case_map(type, [u]), case_map.case_map(type, [u], language: :turkic)]
  end
  outputs += [case_map.fold([u], mode: :full), case_map.fold([u], mode: :simple),
              case_map.fold([u], mode: :full, language: :turkic)]
  outputs.each { |out| out.each { targets << it } unless out == [u] }
end
# The characters of the conditional mappings of SpecialCasing.txt (Final_Sigma and the language rules).
[0x03C2, 0x0069, 0x0307, 0x0300, 0x0301, 0x0303, 0x012F, 0x006A, 0x0131, 0x0130].each { targets << it }
# The characters that the Unicode normalization of a text of the charset can
# give besides the characters of the text: the decompositions of its
# characters and the composites of them, and the characters of the codes
# mapped to a sequence (when the normalization separates them). With the
# linear ranges (GB18030, which has every character of Unicode), the
# decompositions and the composites of all the characters.
normalization = Unicode::Normalization.shared(version)
sequence_chars = cs.sequences.values.flatten.reject { APPLE_TRANSCODING_HINTS.cover?(it) }
charset_chars =
  if cs.linear
    hangul = [*Unicode::Normalization::HANGUL_L, *Unicode::Normalization::HANGUL_V, *Unicode::Normalization::HANGUL_T]
    normalization.decomposable_codes + normalization.compositions.keys +
      normalization.compositions.values.flat_map(&:keys) + hangul
  else
    cs.unicode.values + sequence_chars
  end
targets.merge(normalization.reachable_characters(charset_chars))
targets.merge(sequence_chars)
# With the code points as themselves (the scheme of UTF-8), the bound of the
# normalization of UTF-8 (`nk_encoding_normalize_bound`: at least 3 times the
# bytes in every form) holds for the codes of the table too.
if unicode_form
  cs.unicode.transform_values { [it] }.merge(cs.sequences).each do |code, chars|
    bytes = %i[nfd nfkd].map { |form| normalization.normalize(chars, form).sum { [it].pack('U').bytesize } }.max
    raise format('U+%04X normalizes to %d bytes', code, bytes) if bytes > 3 * [code].pack('U').bytesize
  end
end
# A character of several codes has an entry per slot (`cs.slots`), in the order
# that encoding chooses (the codes out of every slot, then the slots in their
# order; the smallest code in a slot): the first entry is the code of the
# character, and the case mapping takes the entry in the slot of the original
# code when there is one.
slot_of = ->(code) { cs.slots.index { |_, ranges| ranges.any? { it.cover?(code) } } }
# With the code points as themselves, a character of the table has its own
# code point too (a character only of the linear ranges needs no entry).
reverse = cs.unicode.select { |_, u| targets.include?(u) }.group_by(&:last).sort.flat_map do |u, entries|
  entries += [[linear_code_of.call(u), u]] if unicode_form && linear_code_of.call(u)
  entries.map(&:first).sort_by { [slot_of.call(it) || -1, it] }.uniq { slot_of.call(it) }.map { [it, u] }
end
puts "static const ink_charset_mapping_t #{prefix}_REVERSE_MAPPINGS[] = {"
reverse.each_slice(4) { |slice| puts "  #{slice.map { |code, u| "{#{hex(code)}, #{hex(u)}}," }.join(' ')}" }
puts '  {0, 0},' if reverse.empty?
puts '};'
puts

# The slots, as `{first, last, index of the slot}` sorted by `first`.
slot_ranges = cs.slots.each_with_index.flat_map { |(_, ranges), i| ranges.map { [it.begin, it.end, i] } }.sort
puts "static const uint32_t #{prefix}_SLOT_RANGES[] = {"
slot_ranges.each_slice(4) { |slice| puts "  #{slice.map { |a, b, i| "#{hex(a)}, #{hex(b)}, #{i}," }.join(' ')}" }
puts '  0, 0, 0,' if slot_ranges.empty?
puts '};'
puts

# The case mapping of the codes mapped to a sequence: the case of the sequence,
# character by character, when the charset has a
# code of the result (e.g. MacJapanese 0x85BF "xiii" upcases to 0x85AB "XIII").
# Capitalize gives the titlecase of every character, as the titlecase of ⅻ is
# Ⅻ. With :turkic, a result out of the charset falls back to the ordinary one.
sequence_case_maps = []
cs.sequences.sort.each do |code, seq|
  CompatCharset::CASE_MAP_OPS.each do |op|
    %w[none turkic].each do |option|
      to = [option == 'turkic' ? :turkic : nil, nil].uniq.filter_map do |language|
        mapped = seq.flat_map do |c|
          case op
          when 'upcase' then case_map.case_map(:upper, [c], language:)
          when 'downcase' then case_map.case_map(:lower, [c], language:)
          when 'capitalize' then case_map.case_map(:title, [c], language:)
          when 'swapcase' then case_map.case_map(:swap, [c], language:)
          else case_map.fold([c], mode: :full, language:)
          end
        end
        # A sequence that does not change stays at its own code (not the
        # smallest code of the same sequence).
        mapped == seq ? code : code_of_sequence[mapped]
      end.first
      sequence_case_maps << [code, op, option, to] if to && to != code
    end
  end
end
unless sequence_case_maps.empty?
  puts "static const ink_charset_case_map_t #{prefix}_CASE_MAPS[] = {"
  sequence_case_maps.each do |code, op, option, to|
    puts "  {#{hex(code)}, NK_CASE_MAP_#{op.upcase}, INK_CHARSET_CASE_MAP_OPTION_#{option.upcase}, 1, #{to_initializer([to])}},"
  end
  puts '};'
  puts
  puts "static const ink_case_map_table_t #{prefix}_SEQUENCE_CASE_MAPS = {"
  puts '  .format_version = INK_CHARSET_FORMAT_VERSION,'
  puts "  .count = #{sequence_case_maps.size},"
  puts "  .entries = #{prefix}_CASE_MAPS,"
  puts '  .bytes = NULL,'
  puts '};'
  puts
end

puts "static const uint32_t #{prefix}_SEQUENCE_CODES[] = {"
cs.sequences.keys.sort.each_slice(8) { |slice| puts "  #{slice.map { hex(it) }.join(', ')}," }
puts '  0,' if cs.sequences.empty?
puts '};'
puts

# The characters of the codes mapped to a sequence, for the grapheme clusters:
# the sequences without Apple's transcoding hints (they are not characters of
# the text), each after its length, in the order of `sequence_codes`.
unless cs.sequences.empty?
  puts '// The characters of the codes mapped to a sequence (a row per code, in the order'
  puts "// of #{prefix}_SEQUENCE_CODES, ended by 0), without Apple's transcoding hints."
  puts "static const uint32_t #{prefix}_SEQUENCE_CHARS[][INK_CHARSET_SEQUENCE_MAX_CHARS] = {"
  cs.sequences.sort.each do |code, seq|
    chars = seq.reject { APPLE_TRANSCODING_HINTS.cover?(it) }
    raise format('the sequence of 0x%X has no character', code) if chars.empty?
    raise format('the sequence of 0x%X is too long', code) if chars.size > 4 || chars.include?(0)

    puts "  {#{chars.map { hex(it) }.join(', ')}}, // #{hex(code)}"
  end
  puts '};'
  puts
end

ascii_identity = (0x00..0x7F).all? { (cs.unicode[it] || linear_unicode_of.call(it)) == it }

# The valid codes, with the area of the linear ranges (one range of codes;
# the codes of the table in it are not repeated).
linear_valid = cs.linear ? [cs.linear[:valid]].flatten : []
valid_ranges = ranges_of(valid.reject { |code| linear_valid.any? { it.cover?(code) } })
valid_ranges.concat(linear_valid.map { [it.begin, it.end] })
valid_ranges.sort!
if cs.linear
  puts "static const ink_charset_linear_range_t #{prefix}_LINEAR_RANGES[] = {"
  cs.linear[:ranges].each { |first, last, u| puts "  {#{first}, #{last}, #{hex(u)}}," }
  puts '};'
  puts
  linear_exceptions = cs.linear.fetch(:exceptions, {}).sort
  puts "static const ink_charset_mapping_t #{prefix}_LINEAR_EXCEPTIONS[] = {"
  linear_exceptions.each { |index, u| puts "  {#{index}, #{hex(u)}}," }
  puts '  {0, 0},' if linear_exceptions.empty?
  puts '};'
  puts
end
[['VALID', valid_ranges], ['PRIVATE_USE', ranges_of(private_use)]].each do |label, ranges|
  puts "static const uint32_t #{prefix}_#{label}[] = {"
  ranges.each_slice(4) { |slice| puts "  #{slice.map { |a, b| "#{hex(a)}, #{hex(b)}," }.join(' ')}" }
  puts '  0, 0,' if ranges.empty?
  puts '};'
  puts
end

# The sets of properties given directly, and their codes.
direct_sets = cs.direct_props.values.uniq.sort
unless direct_sets.empty?
  catalog = Unicode::CharPropCatalog.shared(version)
  direct_sets.each_with_index do |set, i|
    like = DIRECT_PROPS_SETS.fetch(set)
    char_props = catalog.char_props.select { it.range_set.include?(like) && !DIRECT_PROPS_EXCLUDED.match?(it.constant_name) }
    puts "// #{set}: #{char_props.map(&:constant_name).join(' ')}"
    puts "static const uint16_t #{prefix}_DIRECT_PROPS_#{i}[] = {#{char_props.map(&:id).sort.join(', ')}};"
  end
  puts "static const ink_charset_direct_props_t #{prefix}_DIRECT_PROPS_SETS[] = {"
  direct_sets.each_with_index do |_, i|
    puts "  {sizeof(#{prefix}_DIRECT_PROPS_#{i}) / sizeof(uint16_t), #{prefix}_DIRECT_PROPS_#{i}},"
  end
  puts '};'
  puts
  puts "static const ink_charset_direct_props_code_t #{prefix}_DIRECT_PROPS_CODES[] = {"
  cs.direct_props.sort.each_slice(4) do |slice|
    puts "  #{slice.map { |code, set| "{#{hex(code)}, #{direct_sets.index(set)}}," }.join(' ')}"
  end
  puts '};'
  puts
end

puts "static const ink_charset_fold_t #{prefix}_FOLDS[] = {"
folds.each do |fold|
  flags = fold.full_only ? 'INK_CHARSET_FOLD_FULL_ONLY' : '0'
  puts "  {#{hex(fold.code)}, #{flags}, #{fold.to.size}, #{to_initializer(fold.to)}},"
end
puts '  {0, 0, 0, {0, 0, 0}},' if folds.empty?
puts '};'
puts

puts "static const ink_charset_unfold_t #{prefix}_UNFOLDS[] = {"
unfolds.each do |fold|
  flags = fold.full_only ? 'INK_CHARSET_FOLD_FULL_ONLY' : '0'
  puts "  {#{to_initializer(fold.to)}, #{flags}, #{fold.to.size}, #{hex(fold.code)}},"
end
puts '  {{0, 0, 0}, 0, 0, 0},' if unfolds.empty?
puts '};'
puts

# The codes that begin a constant name: by the Unicode properties Upper and
# Lower of their characters (of the base character for a sequence), or by the
# properties given directly, as the properties of a mapped charset at run time;
# the user-defined and the unassigned codes have neither. With the code points
# as themselves, only the codes out of the linear ranges (the codes of the
# ranges answer by the same rule from Unicode at run time).
catalog ||= Unicode::CharPropCatalog.shared(version)
upper_u = catalog.char_props.find { it.constant_name == 'UPPER' }
lower_u = catalog.char_props.find { it.constant_name == 'LOWER' }
direct_has = lambda do |code, char_prop|
  set = cs.direct_props[code]
  set && char_prop.range_set.include?(DIRECT_PROPS_SETS.fetch(set))
end
unicode_of = lambda do |code|
  forward[code] || (unicode_form ? linear_unicode_of.call(code) : (linear_unicode[code] if cs.linear))
end
has = lambda do |code, char_prop|
  u = unicode_of.call(code)
  u ? char_prop.range_set.include?(u) : direct_has.call(code, char_prop)
end
upper = forward.keys.select { |code| upper_u.range_set.include?(forward[code]) }.map { [it, it] }
upper += cs.direct_props.keys.select { direct_has.call(it, upper_u) }.map { [it, it] }
if cs.linear && !unicode_form
  # The uppercase characters of the linear ranges and of their exceptions.
  cs.linear[:ranges].each do |first, last, base|
    upper_u.range_set.each_range do |r|
      from = [r.begin, base].max
      to = [r.end, base + last - first].min
      (from..to).each do |u|
        code = linear_code(cs.linear[:form], first + u - base)
        upper << [code, code]
      end
    end
  end
  cs.linear.fetch(:exceptions, {}).each do |index, u|
    code = linear_code(cs.linear[:form], index)
    upper << [code, code] if upper_u.range_set.include?(u)
  end
end
constant_start = ConstantStart.set(
  upper:,
  folded: ConstantStart.changed_by_folding(folds),
  lower: ->(code) { has.call(code, lower_u) }
)
# With the code points as themselves, `nk_encoding_starts_constant` looks up
# the set only by its ranges above 0xFF.
raise 'a code below 0x100 begins a constant name out of the linear ranges' if unicode_form && constant_start.any? { |a, _| a <= 0xFF }

ConstantStart.emit(prefix, "#{prefix}_CONSTANT_START", constant_start, static: true)
puts

# The properties of strings of emoji in the codes of the charset (most
# charsets have no string of them, and no table). With the code points as
# themselves, they are the strings of Unicode with the other codes of their
# characters in every combination: they are built at run time into the
# host's cache (`nk_encoding_string_prop_strings_cached`), not listed here.
has_string_props = false
unless unicode_form
  string_props = StringPropsTable.charset_strings(cs, Unicode::StringProps.load(version), linear_code_of:)
  has_string_props = string_props.values.any?(&:any?)
end
if has_string_props
  puts '// The properties of strings of emoji: the strings of Unicode whose characters all'
  puts '// have codes, as every string of codes that maps to one, and the codes mapped to'
  puts '// one of them.'
  StringPropsTable.emit("#{prefix}_STRING_PROPS", string_props)
  puts
end

puts "const ink_charset_t #{symbol} = {"
puts '  .format_version = INK_CHARSET_FORMAT_VERSION,'
puts '  .kind = INK_CHARSET_KIND_MAPPED,'
puts "  .unicode_codes = #{unicode_form ? 'true' : 'false'},"
puts "  .scheme = #{scheme},"
puts "  .fold_count = #{folds.size},"
puts "  .sequence_case_maps = #{sequence_case_maps.empty? ? 'NULL' : "&#{prefix}_SEQUENCE_CASE_MAPS"},"
puts "  .constant_start = &#{prefix}_CONSTANT_START,"
puts "  .folds = #{prefix}_FOLDS,"
puts "  .unfold_count = #{unfolds.size},"
puts "  .unfolds = #{prefix}_UNFOLDS,"
puts "  .mapping_row_count = #{row_entries.size},"
puts "  .mapping_rows = #{prefix}_MAPPING_ROWS,"
puts "  .mapping_values = #{prefix}_MAPPING_VALUES,"
puts "  .mapping_exception_count = #{exceptions.size},"
puts "  .mapping_exceptions = #{prefix}_MAPPING_EXCEPTIONS,"
puts "  .reverse_mapping_count = #{reverse.size},"
puts "  .sequence_count = #{cs.sequences.size},"
puts "  .sequence_codes = #{prefix}_SEQUENCE_CODES,"
puts "  .sequence_chars = #{prefix}_SEQUENCE_CHARS," unless cs.sequences.empty?
puts "  .reverse_mappings = #{prefix}_REVERSE_MAPPINGS,"
puts "  .ascii_identity = #{ascii_identity},"
if cs.linear
  puts "  .linear_form = #{cs.linear[:form]},"
  puts "  .linear_range_count = #{cs.linear[:ranges].size},"
  puts "  .linear_ranges = #{prefix}_LINEAR_RANGES,"
  puts "  .linear_exception_count = #{linear_exceptions.size},"
  puts "  .linear_exceptions = #{prefix}_LINEAR_EXCEPTIONS,"
end
puts "  .valid_count = #{valid_ranges.size},"
puts "  .valid = #{prefix}_VALID,"
puts "  .private_use_count = #{ranges_of(private_use).size},"
puts "  .private_use = #{prefix}_PRIVATE_USE,"
unless direct_sets.empty?
  puts "  .direct_props_code_count = #{cs.direct_props.size},"
  puts "  .direct_props_codes = #{prefix}_DIRECT_PROPS_CODES,"
  puts "  .direct_props_sets = #{prefix}_DIRECT_PROPS_SETS,"
end
puts "  .slot_range_count = #{slot_ranges.size},"
puts "  .slot_ranges = #{prefix}_SLOT_RANGES,"
puts "  .string_props = &#{prefix}_STRING_PROPS," if has_string_props
puts '};'
