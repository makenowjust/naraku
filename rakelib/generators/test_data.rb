# frozen_string_literal: true

require 'digest'

require_relative '../generated_files'

module Generators
  # The generators of the case files of the tests in C (test/cases) from the
  # test data and the data files of the UCD themselves (not from the catalogs
  # of the generators of the tables).
  module TestData
    NOTICE = GeneratedFiles.notice(__FILE__)

    module_function

    def ucd_path(version, file) = File.join(GeneratedFiles::ROOT, 'data', 'unicode', version, 'ucd', file)

    # -------------------------------------------------------------------------
    # The normalization forms
    # -------------------------------------------------------------------------
    #
    # NormalizationTest.txt of the UCD (the conformance test of the Unicode
    # normalization forms) as case files of the tests in C:
    #
    # - Each line of the test data is a claim that the invariants of the
    #   conformance hold on its columns (the NFC, NFD, NFKC and NFKD of each column,
    #   and the check of whether it is normalized), in every encoding of Unicode
    #   codes and in GB18030 (in both modes; the UTF-8 of the Japanese mobile
    #   carriers too, whose consistent charsets read their emoji as the characters).
    # - `normalization_unchanged`: the code points not in the part 1 of the test
    #   data are their own normalizations in every form (the second invariant of the
    #   conformance, for the assigned characters; checked for every code point), as
    #   ranges. Not in the UTF-8 of the Japanese mobile carriers, whose emoji are
    #   other characters in the consistent mode. (A file of its own, so that the two run in parallel.)

    # test/cases/normalization_test.txt
    def normalization_test(out, version) = normalization(out, version, unchanged: false)

    # test/cases/normalization_test_unchanged.txt
    def normalization_unchanged(out, version) = normalization(out, version, unchanged: true)

    def normalization(out, version, unchanged:)
      path = ucd_path(version, 'NormalizationTest.txt')
      header = File.foreach(path).first.strip.delete_prefix('# ')

      out.puts "# #{NOTICE}"
      out.puts "# The conformance test of the Unicode normalization forms: #{header} of the UCD"
      out.puts "# (https://www.unicode.org/Public/#{version}/ucd/NormalizationTest.txt, SHA-256"
      out.puts "# #{Digest::SHA256.file(path).hexdigest})."
      out.puts '#'
      if unchanged
        out.puts '#     normalization_unchanged ENCODING FIRST LAST => conformant'
        out.puts '#'
        out.puts '# FIRST..LAST are the ranges of the code points out of the part 1 of the test'
        out.puts '# data (the surrogates only in WTF-8 and WTF-16), each its own normalization.'
      else
        out.puts '#     normalization_test ENCODING C1 C2 C3 C4 C5 => conformant'
        out.puts '#'
        out.puts '# C1..C5 are the columns of a line (the source, its NFC, NFD, NFKC and NFKD).'
      end
      out.puts '# The claims are checked in both modes. GB18030 reads the characters by its'
      out.puts '# mapping to Unicode.'
      out.puts
      carriers = unchanged ? '' : ' UTF8-DoCoMo UTF8-KDDI UTF8-SoftBank'
      out.puts "group unicode = UTF-8 UTF-16LE UTF-16BE UTF-32LE UTF-32BE CESU-8 WTF-8 WTF-16LE WTF-16BE UTF8-MAC#{carriers} GB18030"
      out.puts
      count = 0
      part1 = []
      part = nil
      File.foreach(path) do |line|
        body = line.sub(/#.*/, '').strip
        next if body.empty?

        if body.start_with?('@Part')
          part = body
          out.puts "# #{line.strip.delete_prefix('@')}" unless unchanged
          next
        end
        columns = body.split(';').first(5).map { |column| column.split.join('+') }
        raise "not five columns: #{line}" unless columns.size == 5

        part1 << columns.first.to_i(16) if part == '@Part1'
        out.puts "normalization_test @unicode #{columns.join(' ')} => conformant" unless unchanged
        count += 1
      end
      return unless unchanged

      listed = part1.to_set
      ranges = (0..0x10FFFF).reject { listed.include?(it) }.slice_when { |a, b| b != a + 1 }.map { [it.first, it.last] }
      ranges.each do |first, last|
        out.puts format('normalization_unchanged @unicode %04X %04X => conformant', first, last)
      end
      warn "#{count} lines of the test data, #{ranges.size} ranges out of the part 1"
    end

    # -------------------------------------------------------------------------
    # The names of the characters
    # -------------------------------------------------------------------------

    def each_ucd_line(version, file)
      File.foreach(ucd_path(version, file)) do |line|
        line = line.sub(/#.*/, '').strip
        yield line.split(';').map(&:strip) unless line.empty?
      end
    end

    def hex(code) = format('%04X', code)

    # The names of the characters of the UCD as a case file of the tests in C
    # (test/cases/char_names_ucd.txt; the lookup of
    # `nk_encoding_char_name_lookup`):
    #
    # - Every name of extracted/DerivedName.txt that is listed (the names of
    #   UnicodeData.txt and the names of the Hangul syllables), and the first,
    #   the middle and the last code of each range of its patterns (the names
    #   of a prefix and the code).
    # - Every alias of NameAliases.txt.
    # - Every named sequence of NamedSequences.txt.
    def char_names(out, version)
      files = %w[extracted/DerivedName.txt NameAliases.txt NamedSequences.txt]
      out.puts "# #{NOTICE}"
      out.puts "# The names of the characters of the UCD #{version}:"
      files.each do |file|
        out.puts "# - https://www.unicode.org/Public/#{version}/ucd/#{file} (SHA-256"
        out.puts "#   #{Digest::SHA256.file(ucd_path(version, file)).hexdigest})"
      end
      out.puts '#'
      out.puts '#     ucd_name NAME => CODES'
      out.puts '#'
      out.puts '# NAME is looked up in UTF-8 as it is written in the files (the loose matching'
      out.puts '# is in char_names.txt and test/c/char_names.c): a character (one code) or a'
      out.puts '# named sequence (several codes).'
      out.puts
      out.puts '# The Name property (extracted/DerivedName.txt): the names listed, and the'
      out.puts '# ends and the middle of the ranges of the patterns.'
      count = 0
      each_ucd_line(version, 'extracted/DerivedName.txt') do |range, name|
        first, last = range.split('..').map { it.to_i(16) }
        if name.include?('*')
          last ||= first
          [first, (first + last) / 2, last].uniq.each do |code|
            out.puts "ucd_name '#{name.sub('*', hex(code))}' => #{hex(code)}"
            count += 1
          end
        else
          raise "a range of a name: #{range}" if last

          out.puts "ucd_name '#{name}' => #{hex(first)}"
          count += 1
        end
      end
      out.puts
      out.puts '# The aliases (NameAliases.txt).'
      each_ucd_line(version, 'NameAliases.txt') do |code, name, _type|
        out.puts "ucd_name '#{name}' => #{code}"
        count += 1
      end
      out.puts
      out.puts '# The named sequences (NamedSequences.txt).'
      each_ucd_line(version, 'NamedSequences.txt') do |name, codes|
        out.puts "ucd_name '#{name}' => #{codes}"
        count += 1
      end
      warn "#{count} names"
    end

    # -------------------------------------------------------------------------
    # The boundaries of the grapheme clusters
    # -------------------------------------------------------------------------

    # GraphemeBreakTest.txt of the UCD (the test data of the boundaries of the
    # extended grapheme clusters) as a case file of the tests in C
    # (test/cases/grapheme_break_test.txt): each line of the test data is a
    # claim of the boundaries of its code points, in every encoding of Unicode
    # codes and in both modes.
    def grapheme_breaks(out, version)
      path = ucd_path(version, 'auxiliary/GraphemeBreakTest.txt')
      header = File.foreach(path).first.strip.delete_prefix('# ')

      out.puts "# #{NOTICE}"
      out.puts "# The boundaries of the extended grapheme clusters of #{header} of the UCD:"
      out.puts '# a line of the test data per claim, in every encoding of Unicode codes and in'
      out.puts '# both modes (the encodings of Unicode codes follow UAX #29 in both).'
      out.puts '#'
      out.puts '#     grapheme_breaks ENCODING CODES [mode=] => INDEX ...'
      out.puts '#'
      out.puts '# CODES are the code points of the line (joined with `+`), and the results are'
      out.puts '# the indexes of the code points at the boundaries (0 and the number of the'
      out.puts '# code points included).'
      out.puts
      out.puts 'group unicode = UTF-8 UTF-16LE UTF-16BE UTF-32LE UTF-32BE CESU-8 WTF-8 WTF-16LE WTF-16BE UTF8-MAC UTF8-DoCoMo ' \
               'UTF8-KDDI UTF8-SoftBank'
      out.puts
      count = 0
      File.foreach(path) do |line|
        body = line.sub(/#.*/, '').strip
        next if body.empty?

        tokens = body.split
        raise "a line does not start and end with a boundary: #{line}" unless tokens.first == '÷' && tokens.last == '÷'

        codes = []
        breaks = [0]
        tokens[1..].each_slice(2) do |code, mark|
          codes << code
          raise "unknown mark #{mark}: #{line}" unless %w[÷ ×].include?(mark)

          breaks << codes.size if mark == '÷'
        end
        out.puts "grapheme_breaks @unicode #{codes.join('+')} mode=compat,consistent => #{breaks.join(' ')}"
        count += 1
      end
      warn "#{count} lines of the test data"
    end
  end
end
