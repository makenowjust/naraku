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
  end
end
