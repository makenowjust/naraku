# frozen_string_literal: true

require 'json'

# Traditional Chinese: Big5, CP950, Big5-HKSCS, CP951, Big5-UAO and EUC-TW.
#
# Big5 uses CP950.TXT: Ruby's Big5 converter is glibc's BIG5, which follows
# Microsoft's CP950. Big5-HKSCS (HKSCS-2016) and Big5-UAO (2.50) follow the
# current editions, newer than Ruby's converters.
module CompatRules
  module_function

  BIG5_TRAILS = [*0x40..0x7E, *0xA1..0xFE].freeze

  # The lead bytes start as each standard defines them; Onigmo starts all of
  # them at 0xA1.
  def big5_double_codes(first_lead) = [*first_lead..0xFE].product(BIG5_TRAILS).map { |l, t| (l << 8) | t }

  # Microsoft's mapping of the user-defined areas of CP950 to the private use area.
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

  def cp950_double = read_mapping('CP950.TXT', 2).select { |code, _| code > 0xFF }.to_h

  define_charset('big5') do |name|
    unicode = ascii_identity.merge(cp950_double)
    # Ruby's converter maps only the user-defined area 0xC6A1..0xC8FE as CP950.
    unicode.merge!(cp950_user_defined_area.select { |code, _| code.between?(0xC6A1, 0xC8FE) })
    align(name, unicode)
    codes = (unicode.keys + big5_double_codes(0xA1)).uniq.sort
    Charset.new(name:, encoding: 'Big5', codes:, unicode:, place: {})
  end

  define_charset('cp950') do |name|
    unicode = ascii_identity.merge(cp950_double)
    # Ruby's converter, as Microsoft's, maps the user-defined areas to the
    # private use area; 0x8140..0xA0FE are out of the Big5 structure.
    unicode.merge!(cp950_user_defined_area.select { |code, _| code >= 0xA100 })
    align(name, unicode)
    codes = (unicode.keys + big5_double_codes(0xA1)).uniq.sort
    Charset.new(name:, encoding: 'CP950', codes:, unicode:, place: {})
  end

  # The characters of HKSCS with a Big5 code in the HKSCS-2016 open data: code => code point.
  def hkscs_big5(edition: nil)
    path = File.join(MAPPINGS_DIR, 'hkscs', 'HKSCS2016.json')
    JSON.parse(File.read(path, encoding: 'bom|utf-8')).filter_map do |entry|
      next unless entry['H-Source'] =~ /\AH-(\h{4})\z/
      next if edition && entry['hkscs-ver'] > edition

      [Regexp.last_match(1).hex, entry['codepoint'].hex]
    end.to_h
  end

  # Not in the open data, which has one code point per entry; the WHATWG
  # Encoding Standard decodes them so.
  HKSCS_SEQUENCES = {
    0x8862 => [0x00CA, 0x0304], 0x8864 => [0x00CA, 0x030C], 0x88A3 => [0x00EA, 0x0304], 0x88A5 => [0x00EA, 0x030C]
  }.freeze

  # Ruby's table lacks the characters added in HKSCS-2008 and the sequences,
  # and only encodes to the box drawings of 0xF9E9..0xF9EB and 0xF9F9..0xF9FD.
  BIG5_HKSCS_MISSING_IN_RUBY = [*0x877A..0x877E, *0x87A1..0x87DF, *0xF9E9..0xF9EB, *0xF9F9..0xF9FD,
                                *HKSCS_SEQUENCES.keys].freeze

  define_charset('big5_hkscs') do |name|
    unicode = ascii_identity
    # U+FFFD marks the codes BIG5.TXT does not map, and its range
    # 0xC6A1..0xC8FE is uncertain; HKSCS defines that range itself.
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

  # The code points of Unicode 3.0 (ISO/IEC 10646-1:2000).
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
    # The Big5-HKSCS structure of CP951 starts at 0x8740.
    unicode.merge!(cp950_user_defined_area.select { |code, _| code >= 0x8740 })
    # Ruby's converter (ICU's windows-950_hkscs-2001.ucm) has the characters of
    # HKSCS-2001 in Unicode 3.0; the others stay in the private use area.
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

  # Plane 1 has two forms: the double bytes, and 8E A1.
  EUC_TW_PLANES = (1..16)
  EUC_TW_TRAIL = (0xA1..0xFE).to_a.freeze
  EUC_TW_CODES = (EUC_TW_TRAIL.product(EUC_TW_TRAIL).map { |a, b| (a << 8) | b } +
                  EUC_TW_PLANES.to_a.product(EUC_TW_TRAIL, EUC_TW_TRAIL).map do |plane, a, b|
                    0x8E000000 | ((0xA0 + plane) << 16) | (a << 8) | b
                  end).freeze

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

  # The four-byte form.
  def euc_tw_code(plane, code) = 0x8E000000 | ((0xA0 + plane) << 16) | code | 0x8080

  # The ideographs.
  def cns11643_with_radical
    File.foreach(File.join(MAPPINGS_DIR, 'cns11643', 'CNS_radical.txt')).to_set do |line|
      plane, code = line.split("\t").first.split('-')
      [plane.to_i, code.hex]
    end
  end

  # The direct properties of a character of CNS 11643 not in Unicode yet.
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
      next unless EUC_TW_PLANES.cover?(plane)

      euc_codes = [euc_tw_code(plane, code), *(code | 0x8080 if plane == 1)]
      # A character in the supplementary private use area is not in Unicode
      # yet; its properties are given directly when the rules decide them.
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
