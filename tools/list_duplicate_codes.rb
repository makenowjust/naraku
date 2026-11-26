# frozen_string_literal: true

# Lists the Unicode characters that have several codes in a consistent charset
# (the duplicates), with the slot of each code (`Charset#slots`), so that the
# areas of a charset can be checked: the case mapping maps to a code in the
# slot of the original code (consistent-charset-case-fold), and a cased
# character of several codes in one slot (or out of every slot) is listed as
# such.
#
# Usage:
#
#   ruby tools/list_duplicate_codes.rb UNICODE_VERSION [NAME...]

require_relative 'compat_rules'

version, *names = ARGV
abort 'usage: list_duplicate_codes.rb UNICODE_VERSION [NAME...]' unless version
names = CompatRules.charset_names if names.empty?
case_map = Unicode::CaseMap.new(version)

names.each do |name|
  cs = CompatRules.charset(name)
  slot_of = ->(code) { cs.slots.find { |_, ranges| ranges.any? { it.cover?(code) } }&.first || '(no slot)' }
  duplicates = cs.unicode.group_by(&:last).select { |_, entries| entries.size > 1 }
  cased = duplicates.select do |u, _|
    %i[lower upper title].any? { case_map.case_map(it, [u]) != [u] } || case_map.fold([u], mode: :full) != [u]
  end
  same_slot = cased.select { |_, entries| entries.map { slot_of.call(it.first) }.tally.any? { |_, n| n > 1 } }
  puts "#{name}: #{duplicates.size} characters of several codes, #{cased.size} cased, " \
       "#{same_slot.size} cased with several codes in one slot; #{cs.slots.size} slots"
  cased.sort.each do |u, entries|
    codes = entries.map(&:first).sort.map { format('%X (%s)', it, slot_of.call(it)) }
    puts format('  U+%04X: %s', u, codes.join(', '))
  end
end
