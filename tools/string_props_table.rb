# frozen_string_literal: true

require_relative 'unicode/string_props'

# The tables of the properties of strings (`ink_string_props_t` of
# `include/internal/naraku_charset_internal.h`): the strings of each part
# (`Unicode::StringProps::PARTS`) one after another, each as its length and its
# codes; the union of the parts (`RGI_Emoji`) is all of them.
module StringPropsTable
  module_function

  # The strings of each part in the codes of the consistent charset `cs` (a
  # `CompatRules::Charset`), from the strings of Unicode `strings`
  # (`Unicode::StringProps.load`):
  #
  # - a string all of whose characters have a code: every string of codes that
  #   maps to it (a character may have several codes);
  # - a code mapped to a string of the part (`cs.sequences`), as a string of
  #   one code.
  #
  # `linear_code_of` gives the code of a character in the linear area, or nil.
  # Each part is sorted (by the codes, a prefix first), without duplicates.
  def charset_strings(cs, strings, linear_code_of: nil)
    codes_of = Hash.new { |h, u| h[u] = [] }
    cs.unicode.each { |code, u| codes_of[u] << code }
    alternatives = lambda do |u|
      codes = codes_of.fetch(u, [])
      linear = linear_code_of&.call(u)
      (linear ? [*codes, linear] : codes).uniq.sort
    end
    code_of_sequence = Hash.new { |h, seq| h[seq] = [] }
    cs.sequences.each { |code, seq| code_of_sequence[seq] << code }
    strings.transform_values do |part|
      coded = part.flat_map do |string|
        choices = string.map { alternatives.call(it) }
        mapped = choices.any?(&:empty?) ? [] : choices[0].product(*choices[1..])
        mapped + code_of_sequence.fetch(string, []).map { [it] }
      end
      coded.uniq.sort
    end
  end

  def hex(code) = format('0x%X', code)

  # Emits the table `name` of the strings of each part (`{part name =>
  # [[code, ...], ...]}`, in the order of the parts).
  def emit(name, strings)
    names = Unicode::StringProps::PARTS.keys
    raise 'the parts are not in order' unless strings.keys == names

    starts = [0]
    puts "static const uint32_t #{name}_DATA[] = {"
    strings.each do |part, list|
      puts "  // #{part}: #{list.size} strings"
      list.each { |string| puts "  #{string.size}, #{string.map { hex(it) }.join(', ')}," }
      starts << (starts.last + list.sum { it.size + 1 })
    end
    puts '  0,' if starts.last.zero?
    puts '};'
    puts
    puts "static const ink_string_props_t #{name} = {"
    puts "  .starts = {#{starts.join(', ')}},"
    puts "  .counts = {#{strings.values.map(&:size).join(', ')}},"
    puts "  .data = #{name}_DATA,"
    puts '};'
  end
end
