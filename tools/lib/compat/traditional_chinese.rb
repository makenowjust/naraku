# frozen_string_literal: true

require 'json'

# Traditional Chinese: Big5 (and CP950), Big5-HKSCS (and CP951), Big5-UAO, EUC-TW.
# The charsets, quirks and alignments of this family (see
# tools/lib/compat_rules.rb for define_charset, quirk, quirk_charsets and
# alignment).
#
# The tables of each Ruby encoding (also in data/mappings/README.md):
#
# - Big5: `CP950.TXT` (Ruby's Big5 converter is glibc's BIG5, which follows
#   Microsoft's CP950), and the user-defined area 0xC6A1..0xC8FE mapped to the
#   private use area as Microsoft's (big5-user-defined-area-c6a1-to-private-use).
# - CP950: `CP950.TXT`, and every user-defined area mapped to the private use
#   area as Microsoft's (cp950-user-defined-area-to-private-use).
# - Big5-HKSCS: `BIG5.TXT` (without its U+FFFD lines and its range
#   0xC6A1..0xC8FE, which HKSCS defines itself), the characters with a Big5
#   code of the HKSCS-2016 open data of the Hong Kong government
#   (`hkscs/HKSCS2016.json`; the current edition: Ruby's converter has
#   HKSCS-2008, a difference to fix on Ruby's side), and the
#   four codes of HKSCS mapped to sequences (as the WHATWG Encoding Standard).
# - Big5-UAO: `uao250-b2u.txt` (Big5-UAO 2.50, the current edition: Ruby's
#   converter has 2.41, a difference to fix on Ruby's side).
# - EUC-TW: the CNS 11643 full character set open data of the Taiwan
#   government (`cns11643/`); the characters not in Unicode yet have their
#   properties directly (euc-tw-characters-not-in-unicode).
module CompatRules
  module_function

  # The trail bytes of the Big5 structure.
  BIG5_TRAILS = [*0x40..0x7E, *0xA1..0xFE].freeze

  # The double-byte codes of a Big5 structure whose lead bytes start at `first_lead`
  # (as each standard defines them: 0xA1 for Big5, 0x87 for Big5-HKSCS, 0x81
  # for Big5-UAO; Onigmo's enc/big5.c starts all of them at 0xA1).
  def big5_double_codes(first_lead) = [*first_lead..0xFE].product(BIG5_TRAILS).map { |l, t| (l << 8) | t }

  # Microsoft's mapping of the user-defined areas of CP950 to the private use
  # area, in this order: 0xFA40..0xFEFE to U+E000.., 0x8E40..0xA0FE to
  # U+E311.., 0x8140..0x8DFE to U+EEB8.., and 0xC6A1..0xC8FE to U+F6B1..
  # (0xC6A1..0xC6FE, then 0xC740..0xC8FE).
  def cp950_user_defined_area
    table = {}
    [[0xFA..0xFE, 0xE000], [0x8E..0xA0, 0xE311], [0x81..0x8D, 0xEEB8]].each do |leads, base|
      leads.to_a.product(BIG5_TRAILS).each_with_index { |(l, t), i| table[(l << 8) | t] = base + i }
    end
    ([0xC6].product([*0xA1..0xFE]) + [0xC7, 0xC8].product(BIG5_TRAILS)).each_with_index do |(l, t), i|
      table[(l << 8) | t] = 0xF6B1 + i
    end
    table
  end

  def ascii_identity = (0x00..0x7F).to_h { [it, it] }

  # The double-byte entries of CP950.TXT (its single bytes are ASCII, and its
  # lines without a mapping, such as the lead bytes, are not entries).
  def cp950_double = read_mapping('CP950.TXT', 2).select { |code, _| code > 0xFF }.to_h

  define_charset('big5') do |name|
    unicode = ascii_identity.merge(cp950_double)
    # big5-user-defined-area-c6a1-to-private-use: Ruby's converter (glibc's
    # BIG5) maps the user-defined area 0xC6A1..0xC8FE to the private use area
    # as Microsoft's CP950, but not the one of 0xFA40..0xFEFE.
    unicode.merge!(cp950_user_defined_area.select { |code, _| code.between?(0xC6A1, 0xC8FE) })
    align(name, unicode)
    codes = (unicode.keys + big5_double_codes(0xA1)).uniq.sort
    Charset.new(name:, encoding: 'Big5', codes:, unicode:, place: {})
  end

  define_charset('cp950') do |name|
    unicode = ascii_identity.merge(cp950_double)
    # cp950-user-defined-area-to-private-use: Ruby's converter (as Microsoft's)
    # maps the user-defined areas to the private use area. (0x8140..0xA0FE are
    # out of the Big5 structure of the encoding.)
    unicode.merge!(cp950_user_defined_area.select { |code, _| code >= 0xA100 })
    align(name, unicode)
    codes = (unicode.keys + big5_double_codes(0xA1)).uniq.sort
    Charset.new(name:, encoding: 'CP950', codes:, unicode:, place: {})
  end

  # The characters of HKSCS with a Big5 code in the HKSCS-2016 open data
  # (those of the editions up to `edition`): code => code point.
  def hkscs_big5(edition: nil)
    path = File.join(MAPPINGS_DIR, 'hkscs', 'HKSCS2016.json')
    JSON.parse(File.read(path, encoding: 'bom|utf-8')).filter_map do |entry|
      next unless entry['H-Source'] =~ /\AH-(\h{4})\z/
      next if edition && entry['hkscs-ver'] > edition

      [Regexp.last_match(1).hex, entry['codepoint'].hex]
    end.to_h
  end

  # The four codes of HKSCS mapped to sequences (Ê̄ Ê̌ ê̄ ê̌). They are not in
  # the open data (one code point per entry); the WHATWG Encoding Standard
  # decodes them so (the big5 decoder: the pointers 1133, 1135, 1164 and 1166).
  HKSCS_SEQUENCES = {
    0x8862 => [0x00CA, 0x0304], 0x8864 => [0x00CA, 0x030C], 0x88A3 => [0x00EA, 0x0304], 0x88A5 => [0x00EA, 0x030C]
  }.freeze

  # The codes of Big5-HKSCS that Ruby's converter does not convert, although
  # HKSCS defines their characters. Its table (enc/trans/big5-hkscs-tbl.rb,
  # "HKSCS-2008") lacks the 68 characters added in HKSCS-2008 (0x877A..0x87DF)
  # and the four sequences, and it decodes the box drawings of 0xF9E9..0xF9EB
  # and 0xF9F9..0xF9FD to nothing (it only encodes U+2550 and so on to them).
  BIG5_HKSCS_MISSING_IN_RUBY = [*0x877A..0x877E, *0x87A1..0x87DF, *0xF9E9..0xF9EB, *0xF9F9..0xF9FD,
                                *HKSCS_SEQUENCES.keys].freeze

  define_charset('big5_hkscs') do |name|
    unicode = ascii_identity
    # BIG5.TXT: U+FFFD marks the codes it does not map (duplicates and
    # characters not in Unicode), and its range 0xC6A1..0xC8FE is uncertain
    # (its note 1); HKSCS defines the characters of that range itself.
    read_mapping('BIG5.TXT', 2).each do |code, u|
      next if u == 0xFFFD || code.between?(0xC6A1, 0xC8FE)

      unicode[code] = u
    end
    unicode.merge!(hkscs_big5)
    align(name, unicode)
    unconverted = BIG5_HKSCS_MISSING_IN_RUBY.to_h { [it, NOT_IN_RUBY_CONVERTER] }
    codes = (unicode.keys + big5_double_codes(0x87)).uniq.sort
    Charset.new(name:, encoding: 'Big5-HKSCS', codes:, unicode:, place: {}, sequences: HKSCS_SEQUENCES.dup,
                unconverted:)
  end

  # The code points of the characters of Unicode 3.0 (ISO/IEC 10646-1:2000), by DerivedAge.txt of the UCD.
  def unicode_3_0_code_points
    path = File.join(__dir__, '..', '..', '..', 'data', 'unicode', UNICODE_VERSION, 'ucd', 'DerivedAge.txt')
    File.foreach(path).each_with_object(Set.new) do |line, set|
      next unless line =~ /\A(\h+)(?:\.\.(\h+))?\s*;\s*(\d+)\.(\d+)/
      next unless ([Regexp.last_match(3).to_i, Regexp.last_match(4).to_i] <=> [3, 0]) <= 0

      (Regexp.last_match(1).hex..(Regexp.last_match(2) || Regexp.last_match(1)).hex).each { set << it }
    end
  end

  define_charset('cp951') do |name|
    unicode = ascii_identity.merge(cp950_double)
    # cp950-user-defined-area-to-private-use (in the Big5-HKSCS structure of CP951, from 0x8740).
    unicode.merge!(cp950_user_defined_area.select { |code, _| code >= 0x8740 })
    # cp951-hkscs-2001-in-unicode-3-0: Ruby's converter (ICU's
    # windows-950_hkscs-2001.ucm) replaces them with the characters of HKSCS-2001
    # that ISO/IEC 10646-1:2000 (Unicode 3.0) has; the others stay in the
    # private use area.
    in_unicode30 = unicode_3_0_code_points
    hkscs_big5(edition: 2001).each { |code, u| unicode[code] = u if in_unicode30.include?(u) }
    align(name, unicode)
    codes = (unicode.keys + big5_double_codes(0x87)).uniq.sort
    Charset.new(name:, encoding: 'CP951', codes:, unicode:, place: {})
  end

  define_charset('big5_uao') do |name|
    unicode = ascii_identity.merge(read_mapping('uao250-b2u.txt', 2).select { |code, _| code > 0xFF }.to_h)
    align(name, unicode)
    codes = (unicode.keys + big5_double_codes(0x81)).uniq.sort
    Charset.new(name:, encoding: 'Big5-UAO', codes:, unicode:, place: {})
  end

  # The planes of CNS 11643 that EUC-TW encodes: 1..16 (8E A1..B0). Plane 1
  # has two forms: the double bytes, and 8E A1.
  EUC_TW_PLANES = (1..16)
  EUC_TW_TRAIL = (0xA1..0xFE).to_a.freeze
  EUC_TW_CODES = (EUC_TW_TRAIL.product(EUC_TW_TRAIL).map { |a, b| (a << 8) | b } +
                  EUC_TW_PLANES.to_a.product(EUC_TW_TRAIL, EUC_TW_TRAIL).map do |plane, a, b|
                    0x8E000000 | ((0xA0 + plane) << 16) | (a << 8) | b
                  end).freeze

  # The mapping tables of the CNS 11643 full character set open data (to the
  # planes 0, 2, 3 and 15 of Unicode).
  CNS11643_TABLES = %w[CNS2UNICODE_Unicode_BMP.txt CNS2UNICODE_Unicode_2.txt CNS2UNICODE_Unicode_3.txt
                       CNS2UNICODE_Unicode_15.txt].freeze

  # Returns [plane, code in the plane (0x2121..0x7E7E), code point] of each entry.
  def read_cns11643
    CNS11643_TABLES.flat_map do |file|
      File.foreach(File.join(MAPPINGS_DIR, 'cns11643', file)).map do |line|
        cns, u = line.chomp.split("\t")
        plane, code = cns.split('-')
        [plane.to_i, code.hex, u.hex]
      end
    end
  end

  # The EUC-TW code of a code of CNS 11643 (the four-byte form).
  def euc_tw_code(plane, code) = 0x8E000000 | ((0xA0 + plane) << 16) | code | 0x8080

  # The codes of CNS 11643 with a radical in the attribute data of the open
  # data (`cns11643/CNS_radical.txt`): the ideographs.
  def cns11643_with_radical
    File.foreach(File.join(MAPPINGS_DIR, 'cns11643', 'CNS_radical.txt')).to_set do |line|
      plane, code = line.split("\t").first.split('-')
      [plane.to_i, code.hex]
    end
  end

  # The kind of a character of CNS 11643 that the open data maps to the
  # supplementary private use area (a character not in Unicode yet), for its
  # properties given directly (euc-tw-characters-not-in-unicode): the radicals
  # and components of the rows 0x2B..0x30 of plane 1 are 'han-component', the
  # characters with a radical are 'han-ideograph', and the others nil.
  def cns11643_direct_props(plane, code, with_radical)
    if plane == 1 && (code >> 8).between?(0x2B, 0x30) then 'han-component'
    elsif with_radical.include?([plane, code]) then 'han-ideograph'
    end
  end

  define_charset('euc_tw') do |name|
    unicode = ascii_identity
    direct_props = {}
    with_radical = cns11643_with_radical
    read_cns11643.each do |plane, code, u|
      # The planes from 17 (added for the names of the household registration
      # and so on) are out of EUC-TW.
      next unless EUC_TW_PLANES.cover?(plane)

      euc_codes = [euc_tw_code(plane, code), *(code | 0x8080 if plane == 1)]
      # euc-tw-characters-not-in-unicode: a character mapped to the
      # supplementary private use area has no Unicode mapping, and its
      # properties are given directly (the two characters of plane 1 that the
      # rules do not decide, 1-234F and 1-2575, stay in the private use area).
      set = u >= 0xF0000 && cns11643_direct_props(plane, code, with_radical)
      euc_codes.each { set ? direct_props[it] = set : unicode[it] = u }
    end
    align(name, unicode)
    codes = (unicode.keys + direct_props.keys + EUC_TW_CODES).uniq.sort
    Charset.new(name:, encoding: 'EUC-TW', codes:, unicode:, place: {}, direct_props:)
  end

  [[0x91B5, 0xE53B, 0x3D1D], [0x9D73, 0xEC77, 0x4CA4], [0x9EE5, 0xED64, 0x47B6], [0xC87E, 0x4491, 0xF7EA]].each do |code, from, to|
    alignment(
      id: 'cp951-hkscs-2001-mappings', charset: 'cp951', code:, from:, to:,
      reason: 'The open data has the mappings of HKSCS-2016; Ruby\'s converter has the ones of HKSCS-2001 in ' \
              'ISO/IEC 10646-1:2000 (0x91B5, 0x9D73 and 0x9EE5 changed later; 0xC87E is in the private use area ' \
              'there).',
      source: format('Ruby enc/trans/big5.trans (CP951: ICU windows-950_hkscs-2001.ucm): 0x%<code>X to U+%<to>04X.',
                     code:, to:)
    )
  end
end
