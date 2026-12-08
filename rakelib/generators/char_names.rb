# frozen_string_literal: true

require_relative '../generated_files'
require_relative '../../tools/lib/unicode/char_names'
require_relative '../../tools/lib/unicode/name_hash'

module Generators
  # The names derived by rule (the Hangul syllables and the names of a prefix
  # and a code) are not in the table, nor the names and the aliases of the
  # characters of ASCII, which are in the table of ASCII. The keys of the names
  # (UAX44-LM2) are in a perfect hash whose slots are the records; the key looked
  # up is compared with the key made from the phrase of its slot, so that the
  # names are not kept twice.
  class CharNameTable
    NOTICE = GeneratedFiles.notice(__FILE__)

    RECORD_BLOCK = 32
    WORD_BLOCK = 16
    EMPTY_SLOT = 0xFFFF

    def self.generate(out, version) = new(version).write(out)

    def self.generate_ascii(out, version) = new(version).write_ascii(out)

    def initialize(version)
      @version = version
      @names = Unicode::CharNames.new(version)
      build_records
      build_words
      build_runs_and_sequences
      build_rules
      build_hash
    end

    # A record is [name, target], the target a code or [:sequence, index].
    def build_records
      build_ascii_records
      @name_codes = @names.names.keys.select { it >= 0x80 }.sort
      @aliases = @names.aliases.select { it.code >= 0x80 }
      @records = @name_codes.map { [@names.names[it], it] }
      @records += @aliases.map { [it.name, it.code] }
      @records += @names.sequences.each_with_index.map { |sequence, i| [sequence.name, [:sequence, i]] }
      raise 'too many records for the slots of 16 bits' if @records.size >= EMPTY_SLOT

      @hyphen_kept_record = @name_codes.index(Unicode::CharNames::HYPHEN_KEPT)
      @keys = @records.each_with_index.map do |(name, _), r|
        Unicode::CharNames.loose_key(name, keep_medial_hyphens: r == @hyphen_kept_record)
      end
      # A record whose key is the key of another record of the same target (an
      # alias written as its name) would be in no slot: there is none.
      raise 'two records of one key' if @keys.uniq.size != @keys.size
    end

    # [key, code] of the names and the aliases of the characters of ASCII, by
    # the keys. A named sequence of ASCII alone would be in neither table.
    def build_ascii_records
      raise 'a named sequence of ASCII' if @names.sequences.any? { |sequence| sequence.codes.all? { it < 0x80 } }

      names = @names.names.select { |code, _| code < 0x80 }.map { |code, name| [name, code] }
      aliases = @names.aliases.select { it.code < 0x80 }.map { [it.name, it.code] }
      @ascii_records = (names + aliases).map { |name, code| [Unicode::CharNames.loose_key(name), code] }.sort
      raise 'two records of ASCII of one key' if @ascii_records.map(&:first).uniq.size != @ascii_records.size
    end

    def build_words
      word_counts = @records.flat_map { |name, _| name.split }.tally
      @words = word_counts.keys.sort_by { [-word_counts[it], it] }
      word_id = @words.each_with_index.to_h
      # The words 0...one_byte are one byte; the others two bytes, the first one
      # from one_byte.
      one_byte = (65_536 - @words.size) / 255
      raise 'too many words for two bytes' if one_byte <= 0
      raise 'too few words to need two bytes' if one_byte > 255

      @one_byte = one_byte = [one_byte, 255].min
      encode_word = lambda do |id|
        next [id] if id < one_byte

        rest = id - one_byte
        [one_byte + (rest >> 8), rest & 0xFF]
      end

      @lexicon = []
      @word_blocks = []
      @words.each_with_index do |word, id|
        @word_blocks << @lexicon.size if (id % WORD_BLOCK).zero?
        bytes = word.bytes
        bytes[-1] |= 0x80
        @lexicon.concat(bytes)
      end

      @phrases = []
      @record_blocks = []
      @records.each_with_index do |(name, _), r|
        @record_blocks << @phrases.size if (r % RECORD_BLOCK).zero?
        ids = name.split.flat_map { encode_word.call(word_id.fetch(it)) }
        raise "a phrase too long: #{name}" if ids.size > 255

        @phrases << ids.size
        @phrases.concat(ids)
      end
    end

    def build_runs_and_sequences
      # [first record, first code] of each run of consecutive codes.
      @runs = []
      @name_codes.each_with_index do |code, r|
        @runs << [r, code] if r.zero? || code != @name_codes[r - 1] + 1
      end

      # As strings of `nk_strings_t`.
      @sequence_codes = []
      @sequence_starts = @names.sequences.map do |sequence|
        start = @sequence_codes.size
        @sequence_codes << sequence.codes.size
        @sequence_codes.concat(sequence.codes)
        start
      end
      raise 'too many codes of the named sequences' if @sequence_codes.size > 0xFFFF
    end

    def build_rules
      # The key of a prefix is the key of a name of it without the code.
      @patterns = @names.patterns.map do |prefix, ranges|
        code = ranges.first.begin
        key = Unicode::CharNames.key(Unicode::CharNames.derived_name(prefix, code))
        hex = format('%04x', code)
        raise "the key of #{prefix} does not end with the code" unless key.end_with?(hex)

        [key.delete_suffix(hex), ranges]
      end
      @hangul_key = Unicode::CharNames.key(Unicode::CharNames::HANGUL_PREFIX)
      @jamo = @names.jamo.map { |part| part.map { Unicode::CharNames.key(it) } }

      @hyphen_kept_key = @keys[@hyphen_kept_record]
      @hyphen_kept_at = @hyphen_kept_key.index('-')
      raise 'not one hyphen in the key of U+1180' unless @hyphen_kept_key.count('-') == 1

      @max_bytes = [
        *@keys.map(&:bytesize),
        *@ascii_records.map { |key, _| key.bytesize },
        *@patterns.map { |prefix, _| prefix.bytesize + 6 },
        @hangul_key.bytesize + @jamo.sum { |part| part.map(&:bytesize).max },
      ].max
    end

    def build_hash
      hashes = @keys.each_with_index.to_h { |key, r| [r, Unicode::NameHash.name_hash(key)] }
      raise 'two keys of the same hash' if hashes.values.uniq.size != hashes.size

      slot_count = @records.size + (@records.size / 100)
      @bucket_count = @records.size / 5
      @bucket_count += @records.size / 64 until (table = Unicode::NameHash.displace(hashes, @bucket_count, slot_count))
      @displacements, @slots = table
    end

    def sizes
      {
        'displacements' => @displacements.size * 2,
        'slots' => @slots.size * 2,
        'runs' => @runs.size * 6,
        'aliases' => @aliases.size * 4,
        'named sequences' => (@sequence_codes.size * 4) + (@sequence_starts.size * 2),
        'phrases' => @phrases.size + (@record_blocks.size * 4),
        'lexicon' => @lexicon.size + (@word_blocks.size * 4),
      }
    end

    def c_array(out, type, name, values, per_line: 16, comment: nil)
      out.puts "// #{comment}" if comment
      out.puts "static const #{type} #{name}[] = {"
      values.each_slice(per_line) { |slice| out.puts "  #{slice.join(', ')}," }
      out.puts '};'
      out.puts
    end

    def hex(value) = format('0x%04X', value)

    def write(out)
      write_definitions(out)
      write_arrays(out)
      write_rules(out)
    end

    def write_definitions(out)
      out.puts "// #{NOTICE}"
      out.puts '//'
      out.puts "// The table of the names of the characters of Unicode #{@version} (see #{GeneratedFiles.source_path(__FILE__)}):"
      out.puts "// #{@name_codes.size} names, #{@aliases.size} aliases and #{@names.sequences.size} named sequences;"
      out.puts "// #{@words.size} words, #{@slots.size} slots and #{@bucket_count} buckets."
      out.puts '//'
      out.puts "// The sizes of the arrays (#{sizes.values.sum} bytes):"
      sizes.each { |label, size| out.puts "// - #{label}: #{size} bytes" }
      out.puts
      out.puts "#define CHAR_NAME_MAX_BYTES #{@max_bytes}"
      out.puts "#define CHAR_NAME_NAME_COUNT #{@name_codes.size}"
      out.puts "#define CHAR_NAME_ALIAS_COUNT #{@aliases.size}"
      out.puts "#define CHAR_NAME_SEQUENCE_COUNT #{@names.sequences.size}"
      out.puts "#define CHAR_NAME_RECORD_COUNT #{@records.size}"
      out.puts "#define CHAR_NAME_SEQUENCE_MAX_CODES #{@names.sequences.map { it.codes.size }.max}"
      out.puts "#define CHAR_NAME_SLOT_COUNT #{@slots.size}"
      out.puts "#define CHAR_NAME_BUCKET_COUNT #{@bucket_count}"
      out.puts "#define CHAR_NAME_EMPTY_SLOT #{hex(EMPTY_SLOT)}"
      out.puts "#define CHAR_NAME_RUN_COUNT #{@runs.size}"
      out.puts "#define CHAR_NAME_RECORD_BLOCK #{RECORD_BLOCK}"
      out.puts "#define CHAR_NAME_WORD_BLOCK #{WORD_BLOCK}"
      out.puts "#define CHAR_NAME_WORD_COUNT #{@words.size}"
      out.puts "#define CHAR_NAME_ONE_BYTE_WORDS #{@one_byte}"
      out.puts
      out.puts '// The record of the name whose medial hyphen is kept (U+1180).'
      out.puts "#define CHAR_NAME_HYPHEN_KEPT_RECORD #{@hyphen_kept_record}"
      out.puts
    end

    def write_arrays(out)
      [
        ['uint16_t', 'CHAR_NAME_DISPLACEMENTS', @displacements, 12, 'The displacement of each bucket.'],
        ['uint16_t', 'CHAR_NAME_SLOTS', @slots.map { it || EMPTY_SLOT }, 12,
         'The record of each slot (CHAR_NAME_EMPTY_SLOT for none).'],
        ['uint32_t', 'CHAR_NAME_RUN_CODES', @runs.map { hex(it[1]) }, 8,
         'The first code of each run of consecutive codes of the names.'],
        ['uint16_t', 'CHAR_NAME_RUN_RECORDS', @runs.map(&:first), 12, 'The first record of each run.'],
        ['uint32_t', 'CHAR_NAME_ALIAS_CODES', @aliases.map { hex(it.code) }, 8, 'The code of each alias.'],
        ['uint32_t', 'CHAR_NAME_SEQUENCE_CODES', @sequence_codes.map { hex(it) }, 8,
         'The named sequences, each the number of its codes and its codes.'],
        ['uint16_t', 'CHAR_NAME_SEQUENCE_STARTS', @sequence_starts, 12, 'The start of each named sequence.'],
        ['uint32_t', 'CHAR_NAME_RECORD_BLOCKS', @record_blocks, 8,
         'The offset of the phrase of every CHAR_NAME_RECORD_BLOCK records.'],
        ['uint8_t', 'CHAR_NAME_PHRASES', @phrases, 20,
         'The phrase of each record: the number of its bytes, then the numbers of its words.'],
        ['uint32_t', 'CHAR_NAME_WORD_BLOCKS', @word_blocks, 8, 'The offset of every CHAR_NAME_WORD_BLOCK words.'],
        ['uint8_t', 'CHAR_NAME_LEXICON', @lexicon, 20, 'The words, the last byte of each with the high bit.'],
      ].each do |type, name, values, per_line, comment|
        c_array(out, type, name, values, per_line:, comment:)
      end
    end

    def write_rules(out)
      out.puts '// The names derived from a prefix and the code: the key of the prefix, and its'
      out.puts '// ranges (the first and the last code of each).'
      out.puts "#define CHAR_NAME_PATTERN_COUNT #{@patterns.size}"
      pattern_keys = @patterns.map(&:first)
      pattern_ranges = @patterns.map(&:last)
      out.puts 'static const char* const CHAR_NAME_PATTERN_KEYS[] = {'
      pattern_keys.each { out.puts "  \"#{it}\"," }
      out.puts '};'
      out.puts 'static const uint8_t CHAR_NAME_PATTERN_RANGE_STARTS[] = {'
      starts = pattern_ranges.each_with_object([0]) { |ranges, acc| acc << (acc.last + ranges.size) }
      out.puts "  #{starts.join(', ')},"
      out.puts '};'
      out.puts 'static const uint32_t CHAR_NAME_PATTERN_RANGES[] = {'
      pattern_ranges.flatten.each { out.puts "  #{hex(it.begin)}, #{hex(it.end)}," }
      out.puts '};'
      out.puts
      out.puts '// The names of the Hangul syllables: the key of the prefix, and the short names'
      out.puts '// of the jamos as keys.'
      out.puts "#define CHAR_NAME_HANGUL_KEY \"#{@hangul_key}\""
      %w[L V T].each_with_index do |part, i|
        out.puts "static const char* const CHAR_NAME_JAMO_#{part}[] = {"
        @jamo[i].each_slice(10) { |slice| out.puts "  #{slice.map { "\"#{it}\"" }.join(', ')}," }
        out.puts '};'
      end
    end

    def write_ascii(out)
      keys = @ascii_records.map(&:first)
      starts = keys.each_with_object([0]) { |key, acc| acc << (acc.last + key.bytesize) }
      raise 'too many bytes of the keys of ASCII' if starts.last > 0xFFFF

      out.puts "// #{NOTICE}"
      out.puts '//'
      out.puts "// The names and the aliases of the characters of ASCII of Unicode #{@version}, and"
      out.puts "// the rule of the keys of all the names (see #{GeneratedFiles.source_path(__FILE__)}):"
      out.puts "// #{@ascii_records.size} keys, #{starts.last + (starts.size * 2) + keys.size} bytes."
      out.puts
      out.puts '// The key of the name whose medial hyphen is kept (U+1180) without the hyphen,'
      out.puts '// and the place of the hyphen in its key.'
      out.puts "#define CHAR_NAME_HYPHEN_KEPT_LOOSE_KEY \"#{@hyphen_kept_key.delete('-')}\""
      out.puts "#define CHAR_NAME_HYPHEN_KEPT_AT #{@hyphen_kept_at}"
      out.puts
      out.puts "#define CHAR_NAME_ASCII_COUNT #{keys.size}"
      out.puts "#define CHAR_NAME_ASCII_MAX_BYTES #{keys.map(&:bytesize).max}"
      out.puts
      out.puts '// The keys, sorted.'
      out.puts 'static const char CHAR_NAME_ASCII_KEYS[] ='
      keys.each_with_index { |key, i| out.puts "  \"#{key}\"#{';' if i == keys.size - 1}" }
      out.puts
      c_array(out, 'uint16_t', 'CHAR_NAME_ASCII_KEY_STARTS', starts, per_line: 12, comment: 'The start of each key.')
      codes = @ascii_records.map { format('0x%02X', it[1]) }
      c_array(out, 'uint8_t', 'CHAR_NAME_ASCII_CODES', codes, per_line: 12, comment: 'The code of each key.')
    end
  end
end
