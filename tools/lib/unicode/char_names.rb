# frozen_string_literal: true

module Unicode
  # The names of the characters of the UCD: the names (with those derived by
  # NR1 and NR2 of the Unicode Standard, 4.8), the aliases and the named
  # sequences, in one namespace matched by UAX44-LM2.
  class CharNames
    # The character whose medial hyphen is not ignored (UAX44-LM2).
    HYPHEN_KEPT = 0x1180

    # The ASCII characters with White_Space: the names are looked up as ASCII
    # bytes.
    WHITE_SPACE = "\t\n\v\f\r "

    # The Hangul syllables (the Unicode Standard, 3.12).
    HANGUL_BASE = 0xAC00
    HANGUL_L_COUNT = 19
    HANGUL_V_COUNT = 21
    HANGUL_T_COUNT = 28
    HANGUL_COUNT = HANGUL_L_COUNT * HANGUL_V_COUNT * HANGUL_T_COUNT
    HANGUL_PREFIX = 'HANGUL SYLLABLE '

    Alias = Data.define(:code, :name, :type)
    Sequence = Data.define(:name, :codes)

    # `names` does not have the names derived by rule.
    attr_reader :names, :aliases, :sequences, :patterns, :jamo

    def initialize(version)
      @version = version
      load_patterns
      load_jamo
      load_names
      load_aliases
      load_sequences
      check_derived_names
      check_keys
    end

    # The loose form of a name as it is written (UAX44-LM2).
    def self.loose_key(name, keep_medial_hyphens: false)
      name = name.gsub(/(?<=[A-Za-z0-9])-(?=[A-Za-z0-9])/, '') unless keep_medial_hyphens
      name.delete("_#{WHITE_SPACE}").tr('A-Z', 'a-z')
    end

    def self.key(name, code = nil) = loose_key(name, keep_medial_hyphens: code == HYPHEN_KEPT)

    def self.derived_name(prefix, code) = "#{prefix}#{format('%04X', code)}"

    def hangul_name(code)
      index = code - HANGUL_BASE
      l = index / (HANGUL_V_COUNT * HANGUL_T_COUNT)
      v = (index % (HANGUL_V_COUNT * HANGUL_T_COUNT)) / HANGUL_T_COUNT
      t = index % HANGUL_T_COUNT
      "#{HANGUL_PREFIX}#{@jamo[0][l]}#{@jamo[1][v]}#{@jamo[2][t]}"
    end

    def hangul_range = HANGUL_BASE...(HANGUL_BASE + HANGUL_COUNT)

    # Yields each name and its target: a code, or the codes of a named
    # sequence.
    def each_name
      return enum_for(:each_name) unless block_given?

      @names.each { |code, name| yield name, code }
      hangul_range.each { yield hangul_name(it), it }
      @patterns.each do |prefix, ranges|
        ranges.each { |range| range.each { |code| yield CharNames.derived_name(prefix, code), code } }
      end
      @aliases.each { yield it.name, it.code }
      @sequences.each { yield it.name, it.codes }
    end

    private

    def path(file) = File.join(__dir__, '..', '..', '..', 'data', 'unicode', @version, 'ucd', file)

    def each_line(file)
      File.foreach(path(file)) do |line|
        line = line.sub(/#.*/, '').strip
        yield line.split(';', -1).map(&:strip) unless line.empty?
      end
    end

    def parse_range(text)
      first, last = text.split('..').map { it.to_i(16) }
      first..(last || first)
    end

    def load_patterns
      patterns = Hash.new { |hash, key| hash[key] = [] }
      each_line('extracted/DerivedName.txt') do |range, name|
        next unless name.include?('*')
        raise "a pattern not of a prefix: #{name}" unless name.end_with?('*') && name.count('*') == 1

        patterns[name.delete_suffix('*')] << parse_range(range)
      end
      @patterns = patterns.map { |prefix, ranges| [prefix, ranges.sort_by(&:begin)] }
      raise 'no pattern of NR2' if @patterns.empty?
    end

    def load_jamo
      jamo = [[], [], []]
      each_line('Jamo.txt') do |code, short_name|
        code = code.to_i(16)
        part = case code
               when 0x1100..0x1112 then 0
               when 0x1161..0x1175 then 1
               when 0x11A8..0x11C2 then 2
               else raise format('a jamo out of the syllables: %04X', code)
               end
        jamo[part] << short_name
      end
      jamo[2].unshift('')
      raise 'the jamos of Jamo.txt are not 19, 21 and 27' unless jamo.map(&:size) == [19, 21, 28]

      @jamo = jamo
    end

    def pattern_name(code)
      @patterns.each do |prefix, ranges|
        return CharNames.derived_name(prefix, code) if ranges.any? { it.cover?(code) }
      end
      nil
    end

    def load_names
      @names = {}
      each_line('UnicodeData.txt') do |code, name|
        next if name.start_with?('<')

        code = code.to_i(16)
        derived = pattern_name(code)
        if derived
          raise format('%04X: %s is not the name by its pattern', code, name) unless name == derived

          next
        end
        check_name(name)
        @names[code] = name
      end
      raise 'U+1180 is not HANGUL JUNGSEONG O-E' unless @names[HYPHEN_KEPT] == 'HANGUL JUNGSEONG O-E'
    end

    def check_name(name)
      return if name.match?(/\A[A-Z0-9-]+(?: [A-Z0-9-]+)*\z/) && !name.include?('--')

      raise "a name of characters other than A-Z, 0-9 and single spaces and hyphens: #{name}"
    end

    def load_aliases
      @aliases = []
      each_line('NameAliases.txt') do |code, name, type|
        check_name(name)
        @aliases << Alias.new(code: code.to_i(16), name:, type:)
      end
    end

    def load_sequences
      @sequences = []
      each_line('NamedSequences.txt') do |name, codes|
        codes = codes.split.map { it.to_i(16) }
        raise "a named sequence of one character: #{name}" if codes.size < 2

        check_name(name)
        @sequences << Sequence.new(name:, codes:)
      end
    end

    def check_derived_names
      listed = {}
      each_line('extracted/DerivedName.txt') do |range, name|
        next if name.include?('*')

        range = parse_range(range)
        raise "a range of a name: #{range}" unless range.size == 1

        listed[range.begin] = name
      end
      hangul_range.each do |code|
        raise format('%04X: %s is not %s', code, hangul_name(code), listed[code]) unless listed.delete(code) == hangul_name(code)
      end
      raise 'the names of UnicodeData.txt are not the names of DerivedName.txt' unless listed == @names
    end

    def check_keys
      target_of = {}
      each_name do |name, target|
        key = CharNames.key(name, target)
        raise "two targets of the key #{key}: #{target_of[key].inspect} and #{target.inspect}" if
          target_of.key?(key) && target_of[key] != target

        target_of[key] = target
      end
      loose = CharNames.loose_key(@names.fetch(HYPHEN_KEPT))
      raise 'the hyphen of U+1180 is not needed' unless target_of.key?(loose)
    end
  end
end
