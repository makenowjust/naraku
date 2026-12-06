# frozen_string_literal: true

module Unicode
  # The properties of strings of emoji (UTS #18, 2.7 Full Properties; their
  # sets are defined by UTS #51, 1.4.6 Emoji Sets: ED-20 to ED-25 and ED-27),
  # from `emoji/emoji-sequences.txt` and `emoji/emoji-zwj-sequences.txt` of
  # each version.
  #
  # The data files list each set under its type field, which is also the name
  # of its property; the short name of each property is its long name (as the
  # header of emoji-sequences.txt says). `RGI_Emoji` is the union of the other
  # six (ED-27).
  module StringProps
    # The properties whose strings are listed by the data files, in the order
    # of their numbers (`NK_STRING_PROP_*`), and the file of each.
    PARTS = {
      'Basic_Emoji' => 'emoji-sequences.txt',
      'Emoji_Keycap_Sequence' => 'emoji-sequences.txt',
      'RGI_Emoji_Modifier_Sequence' => 'emoji-sequences.txt',
      'RGI_Emoji_Flag_Sequence' => 'emoji-sequences.txt',
      'RGI_Emoji_Tag_Sequence' => 'emoji-sequences.txt',
      'RGI_Emoji_ZWJ_Sequence' => 'emoji-zwj-sequences.txt',
    }.freeze

    # The union of the parts: the last number.
    UNION = 'RGI_Emoji'

    # All the properties, in the order of their numbers.
    NAMES = [*PARTS.keys, UNION].freeze

    # The constant name of a property (`NK_STRING_PROP_<constant name>`).
    def self.constant_name(name) = name.upcase

    # The strings of each part (`PARTS`) in the data of `version`: `{name =>
    # [[code point, ...], ...]}`, each sorted (by the code points, a prefix
    # first). A range `A..B` of the data is the strings of one code point.
    # Raises on a type field that is not a part, a part in the wrong file, and
    # a string listed twice.
    def self.load(version)
      strings = PARTS.keys.to_h { [it, []] }
      PARTS.values.uniq.each do |file|
        path = File.join(__dir__, '..', '..', '..', 'data', 'unicode', version, 'emoji', file)
        File.foreach(path) do |line|
          fields = line.sub(/#.*/, '').split(';').map(&:strip)
          next if fields.empty? || fields.all?(&:empty?)

          code_points, type = fields
          raise "#{file}: unknown type field #{type}" unless PARTS[type] == file

          strings[type].concat(parse(code_points))
        end
      end
      all = strings.values.flatten(1)
      raise 'a string listed twice' unless all.uniq.size == all.size

      strings.transform_values(&:sort)
    end

    def self.parse(code_points)
      if (m = code_points.match(/\A(\h+)\.\.(\h+)\z/))
        (m[1].hex..m[2].hex).map { [it] }
      else
        [code_points.split.map(&:hex)]
      end
    end
    private_class_method :parse

    # The tables of the properties of strings (`ink_string_props_t` of
    # `include/naraku/internal/charset.h`), of the Unicode charset and of the
    # consistent charsets: the strings of each part (`PARTS`) one after
    # another, each as its length and its codes; the union of the parts
    # (`RGI_Emoji`) is all of them.

    # The strings of each part in the codes of the consistent charset `cs` (a
    # `CompatRules::Charset`), from the strings of Unicode `strings` (`load`):
    #
    # - a string all of whose characters have a code: every string of codes that
    #   maps to it (a character may have several codes);
    # - a code mapped to a string of the part (`cs.sequences`), as a string of
    #   one code.
    #
    # `linear_code_of` gives the code of a character in the linear area, or nil.
    # Each part is sorted (by the codes, a prefix first), without duplicates.
    def self.charset_strings(cs, strings, linear_code_of: nil)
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

    # Writes to `out` the table `name` of the strings of each part (`{part
    # name => [[code, ...], ...]}`, in the order of the parts).
    def self.write_table(out, name, strings)
      raise 'the parts are not in order' unless strings.keys == PARTS.keys

      hex = ->(code) { format('0x%X', code) }
      starts = [0]
      out.puts "static const uint32_t #{name}_DATA[] = {"
      strings.each do |part, list|
        out.puts "  // #{part}: #{list.size} strings"
        list.each { |string| out.puts "  #{string.size}, #{string.map { hex.call(it) }.join(', ')}," }
        starts << (starts.last + list.sum { it.size + 1 })
      end
      out.puts '  0,' if starts.last.zero?
      out.puts '};'
      out.puts
      out.puts "static const ink_string_props_t #{name} = {"
      out.puts "  .starts = {#{starts.join(', ')}},"
      out.puts "  .counts = {#{strings.values.map(&:size).join(', ')}},"
      out.puts "  .data = #{name}_DATA,"
      out.puts '};'
    end
  end
end
