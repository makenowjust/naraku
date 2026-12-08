# frozen_string_literal: true

require_relative '../generated_files'
require_relative '../../tools/lib/unicode/char_names'
require_relative '../../tools/lib/unicode/name_hash'

module Generators
  # The names derived by rule (the Hangul syllables and the names of a prefix
  # and a code) are not in the table, nor the names and the aliases of the
  # characters of ASCII, which are in the table of ASCII. The keys of the names
  # (UAX44-LM2) of a table are in a perfect hash whose slots are the records; the
  # key looked up is compared with the key made from the phrase of its slot, so
  # that the names are not kept twice.
  class CharNameTable
    NOTICE = GeneratedFiles.notice(__FILE__)

    RECORD_BLOCK = 32
    WORD_BLOCK = 16
    EMPTY_SLOT = 0xFFFF

    # The names of the records of a table as phrases of the words of its
    # lexicon, and their keys in a perfect hash.
    class Phrases
      attr_reader :words, :one_byte, :lexicon, :word_blocks, :phrases, :record_blocks, :displacements, :slots,
                  :bucket_count

      def initialize(names, keys)
        raise 'too many records for the slots of 16 bits' if names.size >= EMPTY_SLOT
        # A record whose key is the key of another record of the same target (an
        # alias written as its name) would be in no slot: there is none.
        raise 'two records of one key' if keys.uniq.size != keys.size

        build_words(names)
        build_phrases(names)
        build_hash(keys)
      end

      def build_words(names)
        word_counts = names.flat_map(&:split).tally
        @words = word_counts.keys.sort_by { [-word_counts[it], it] }
        # The words 0...one_byte are one byte; the others two bytes, the first one
        # from one_byte.
        @one_byte = [(65_536 - @words.size) / 255, 255].min
        raise 'too many words for two bytes' if @one_byte <= 0

        @lexicon = []
        @word_blocks = []
        @words.each_with_index do |word, id|
          @word_blocks << @lexicon.size if (id % WORD_BLOCK).zero?
          bytes = word.bytes
          bytes[-1] |= 0x80
          @lexicon.concat(bytes)
        end
      end

      def encode_word(id)
        return [id] if id < @one_byte

        rest = id - @one_byte
        [@one_byte + (rest >> 8), rest & 0xFF]
      end

      def build_phrases(names)
        word_id = @words.each_with_index.to_h
        @phrases = []
        @record_blocks = []
        names.each_with_index do |name, r|
          @record_blocks << @phrases.size if (r % RECORD_BLOCK).zero?
          ids = name.split.flat_map { encode_word(word_id.fetch(it)) }
          raise "a phrase too long: #{name}" if ids.size > 255

          @phrases << ids.size
          @phrases.concat(ids)
        end
      end

      def build_hash(keys)
        hashes = keys.each_with_index.to_h { |key, r| [r, Unicode::NameHash.name_hash(key)] }
        raise 'two keys of the same hash' if hashes.values.uniq.size != hashes.size

        slot_count = keys.size + (keys.size / 100)
        @bucket_count = keys.size / 5
        @bucket_count += [keys.size / 64, 1].max until (table = Unicode::NameHash.displace(hashes, @bucket_count, slot_count))
        @displacements, @slots = table
      end

      def hash_sizes = { 'displacements' => @displacements.size * 2, 'slots' => @slots.size * 2 }

      def phrase_sizes
        { 'phrases' => @phrases.size + (@record_blocks.size * 4), 'lexicon' => @lexicon.size + (@word_blocks.size * 4) }
      end

      def hash_arrays(prefix)
        [
          ['uint16_t', "#{prefix}_DISPLACEMENTS", @displacements, 12, 'The displacement of each bucket.'],
          ['uint16_t', "#{prefix}_SLOTS", @slots.map { it || EMPTY_SLOT }, 12,
           'The record of each slot (CHAR_NAME_EMPTY_SLOT for none).'],
        ]
      end

      def phrase_arrays(prefix)
        [
          ['uint32_t', "#{prefix}_RECORD_BLOCKS", @record_blocks, 8,
           'The offset of the phrase of every CHAR_NAME_RECORD_BLOCK records.'],
          ['uint8_t', "#{prefix}_PHRASES", @phrases, 20,
           'The phrase of each record: the number of its bytes, then the numbers of its words.'],
          ['uint32_t', "#{prefix}_WORD_BLOCKS", @word_blocks, 8, 'The offset of every CHAR_NAME_WORD_BLOCK words.'],
          ['uint8_t', "#{prefix}_LEXICON", @lexicon, 20, 'The words, the last byte of each with the high bit.'],
        ]
      end
    end

    def self.generate(out, version) = new(version).write(out)

    def self.generate_ascii(out, version) = new(version).write_ascii(out)

    def initialize(version)
      @version = version
      @names = Unicode::CharNames.new(version)
      build_records
      build_ascii_records
      build_runs_and_sequences
      build_rules
    end

    # A record is [name, target], the target a code or [:sequence, index].
    def build_records
      @name_codes = @names.names.keys.select { it >= 0x80 }.sort
      @aliases = @names.aliases.select { it.code >= 0x80 }
      @records = @name_codes.map { [@names.names[it], it] }
      @records += @aliases.map { [it.name, it.code] }
      @records += @names.sequences.each_with_index.map { |sequence, i| [sequence.name, [:sequence, i]] }

      @hyphen_kept_record = @name_codes.index(Unicode::CharNames::HYPHEN_KEPT)
      @keys = @records.each_with_index.map do |(name, _), r|
        Unicode::CharNames.loose_key(name, keep_medial_hyphens: r == @hyphen_kept_record)
      end
      @table = Phrases.new(@records.map(&:first), @keys)
    end

    # [name, code] of the names and the aliases of the characters of ASCII. A
    # named sequence of ASCII alone would be in neither table.
    def build_ascii_records
      raise 'a named sequence of ASCII' if @names.sequences.any? { |sequence| sequence.codes.all? { it < 0x80 } }

      @ascii_records = @names.names.select { |code, _| code < 0x80 }.sort.map { |code, name| [name, code] }
      @ascii_records += @names.aliases.select { it.code < 0x80 }.map { [it.name, it.code] }
      @ascii_keys = @ascii_records.map { |name, _| Unicode::CharNames.loose_key(name) }
      @ascii_table = Phrases.new(@ascii_records.map(&:first), @ascii_keys)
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
        *@ascii_keys.map(&:bytesize),
        *@patterns.map { |prefix, _| prefix.bytesize + 6 },
        @hangul_key.bytesize + @jamo.sum { |part| part.map(&:bytesize).max },
      ].max
    end

    def sizes
      {
        **@table.hash_sizes,
        'runs' => @runs.size * 6,
        'aliases' => @aliases.size * 4,
        'named sequences' => (@sequence_codes.size * 4) + (@sequence_starts.size * 2),
        **@table.phrase_sizes,
      }
    end

    def ascii_sizes = { **@ascii_table.hash_sizes, 'codes' => @ascii_records.size, **@ascii_table.phrase_sizes }

    def c_array(out, type, name, values, per_line: 16, comment: nil)
      out.puts "// #{comment}" if comment
      out.puts "static const #{type} #{name}[] = {"
      values.each_slice(per_line) { |slice| out.puts "  #{slice.join(', ')}," }
      out.puts '};'
      out.puts
    end

    def hex(value) = format('0x%04X', value)

    def write_sizes(out, sizes)
      out.puts "// The sizes of the arrays (#{sizes.values.sum} bytes):"
      sizes.each { |label, size| out.puts "// - #{label}: #{size} bytes" }
    end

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
      out.puts "// #{@table.words.size} words, #{@table.slots.size} slots and #{@table.bucket_count} buckets."
      out.puts '//'
      write_sizes(out, sizes)
      out.puts
      out.puts "#define CHAR_NAME_MAX_BYTES #{@max_bytes}"
      out.puts "#define CHAR_NAME_NAME_COUNT #{@name_codes.size}"
      out.puts "#define CHAR_NAME_ALIAS_COUNT #{@aliases.size}"
      out.puts "#define CHAR_NAME_SEQUENCE_COUNT #{@names.sequences.size}"
      out.puts "#define CHAR_NAME_RECORD_COUNT #{@records.size}"
      out.puts "#define CHAR_NAME_SEQUENCE_MAX_CODES #{@names.sequences.map { it.codes.size }.max}"
      out.puts "#define CHAR_NAME_SLOT_COUNT #{@table.slots.size}"
      out.puts "#define CHAR_NAME_BUCKET_COUNT #{@table.bucket_count}"
      out.puts "#define CHAR_NAME_RUN_COUNT #{@runs.size}"
      out.puts "#define CHAR_NAME_WORD_COUNT #{@table.words.size}"
      out.puts "#define CHAR_NAME_ONE_BYTE_WORDS #{@table.one_byte}"
      out.puts
      out.puts '// The record of the name whose medial hyphen is kept (U+1180).'
      out.puts "#define CHAR_NAME_HYPHEN_KEPT_RECORD #{@hyphen_kept_record}"
      out.puts
    end

    def write_arrays(out)
      [
        *@table.hash_arrays('CHAR_NAME'),
        ['uint32_t', 'CHAR_NAME_RUN_CODES', @runs.map { hex(it[1]) }, 8,
         'The first code of each run of consecutive codes of the names.'],
        ['uint16_t', 'CHAR_NAME_RUN_RECORDS', @runs.map(&:first), 12, 'The first record of each run.'],
        ['uint32_t', 'CHAR_NAME_ALIAS_CODES', @aliases.map { hex(it.code) }, 8, 'The code of each alias.'],
        ['uint32_t', 'CHAR_NAME_SEQUENCE_CODES', @sequence_codes.map { hex(it) }, 8,
         'The named sequences, each the number of its codes and its codes.'],
        ['uint16_t', 'CHAR_NAME_SEQUENCE_STARTS', @sequence_starts, 12, 'The start of each named sequence.'],
        *@table.phrase_arrays('CHAR_NAME'),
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
      out.puts "// #{NOTICE}"
      out.puts '//'
      out.puts "// The table of the names and the aliases of the characters of ASCII of Unicode #{@version},"
      out.puts "// and the rules of the tables of the names (see #{GeneratedFiles.source_path(__FILE__)}):"
      out.puts "// #{@ascii_records.size} records; #{@ascii_table.words.size} words, #{@ascii_table.slots.size} slots and " \
               "#{@ascii_table.bucket_count} buckets."
      out.puts '//'
      write_sizes(out, ascii_sizes)
      out.puts
      out.puts "#define CHAR_NAME_RECORD_BLOCK #{RECORD_BLOCK}"
      out.puts "#define CHAR_NAME_WORD_BLOCK #{WORD_BLOCK}"
      out.puts "#define CHAR_NAME_EMPTY_SLOT #{hex(EMPTY_SLOT)}"
      out.puts
      out.puts '// The key of the name whose medial hyphen is kept (U+1180) without the hyphen,'
      out.puts '// and the place of the hyphen in its key.'
      out.puts "#define CHAR_NAME_HYPHEN_KEPT_LOOSE_KEY \"#{@hyphen_kept_key.delete('-')}\""
      out.puts "#define CHAR_NAME_HYPHEN_KEPT_AT #{@hyphen_kept_at}"
      out.puts
      out.puts "#define CHAR_NAME_ASCII_MAX_BYTES #{@ascii_keys.map(&:bytesize).max}"
      out.puts "#define CHAR_NAME_ASCII_RECORD_COUNT #{@ascii_records.size}"
      out.puts "#define CHAR_NAME_ASCII_SLOT_COUNT #{@ascii_table.slots.size}"
      out.puts "#define CHAR_NAME_ASCII_BUCKET_COUNT #{@ascii_table.bucket_count}"
      out.puts "#define CHAR_NAME_ASCII_WORD_COUNT #{@ascii_table.words.size}"
      out.puts "#define CHAR_NAME_ASCII_ONE_BYTE_WORDS #{@ascii_table.one_byte}"
      out.puts
      [
        *@ascii_table.hash_arrays('CHAR_NAME_ASCII'),
        ['uint8_t', 'CHAR_NAME_ASCII_CODES', @ascii_records.map { format('0x%02X', it[1]) }, 12, 'The code of each record.'],
        *@ascii_table.phrase_arrays('CHAR_NAME_ASCII'),
      ].each do |type, name, values, per_line, comment|
        c_array(out, type, name, values, per_line:, comment:)
      end
    end
  end
end
