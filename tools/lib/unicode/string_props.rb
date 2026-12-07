# frozen_string_literal: true

module Unicode
  # The properties of strings of emoji (UTS #18, 2.7 Full Properties; UTS #51,
  # ED-20 to ED-25 and ED-27).
  #
  # The type field of the data files is the name of the property; the short
  # name of each property is its long name, as the header of
  # emoji-sequences.txt says.
  module StringProps
    # In the order of their numbers (`NK_STRING_PROP_*`).
    PARTS = {
      'Basic_Emoji' => 'emoji-sequences.txt',
      'Emoji_Keycap_Sequence' => 'emoji-sequences.txt',
      'RGI_Emoji_Modifier_Sequence' => 'emoji-sequences.txt',
      'RGI_Emoji_Flag_Sequence' => 'emoji-sequences.txt',
      'RGI_Emoji_Tag_Sequence' => 'emoji-sequences.txt',
      'RGI_Emoji_ZWJ_Sequence' => 'emoji-zwj-sequences.txt',
    }.freeze

    UNION = 'RGI_Emoji'

    NAMES = [*PARTS.keys, UNION].freeze

    def self.constant_name(name) = name.upcase

    # A range `A..B` of the data is the strings of one code point.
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

    # The strings of each part in the codes of the consistent charset `cs`: every
    # string of codes that maps to a string of the part (a character may have
    # several codes), and each code mapped to a string of the part.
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
