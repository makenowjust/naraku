# frozen_string_literal: true

# Simplified Chinese. GB2312 and GB12345 are replicas of EUC-KR in Ruby.
# GB18030 follows GB 18030-2022 with the details of the UTC recommendation
# L2/23-003.
module CompatRules
  module_function

  EUC_CN_DOUBLE_CODES = (0xA1..0xFE).to_a.product((0xA1..0xFE).to_a).map { |a, b| (a << 8) | b }.freeze
  GBK_DOUBLE_CODES = (0x81..0xFE).to_a.product([*0x40..0x7E, *0x80..0xFE]).map { |a, b| (a << 8) | b }.freeze

  # The pointers of the four-byte codes with a mapping, as in the WHATWG
  # Encoding Standard.
  GB18030_BMP_POINTERS = (0..39_419)
  GB18030_SUPPLEMENTARY_POINTERS = (189_000..1_237_575)
  # 0xFE39FE39.
  GB18030_LAST_POINTER = (126 * 10 * 126 * 10) - 1

  def gb18030_four_byte_code(pointer)
    b4 = pointer % 10
    b3 = (pointer / 10) % 126
    b2 = (pointer / 1260) % 10
    b1 = pointer / 12_600
    ((b1 + 0x81) << 24) | ((b2 + 0x30) << 16) | ((b3 + 0x81) << 8) | (b4 + 0x30)
  end

  def read_whatwg_index(file)
    File.foreach(File.join(MAPPINGS_DIR, file)).filter_map do |line|
      next if line.start_with?('#') || line.strip.empty?

      pointer, u = line.split
      [pointer.to_i, u.hex]
    end
  end

  # `[code, Unicode character, private use code point of 2005]`, from
  # https://www.unicode.org/L2/L2023/23003r-gb18030-recommendations.pdf.
  GB18030_2022_CHANGES = [
    [0xA6D9, 0xFE10, 0xE78D], [0xA6DA, 0xFE12, 0xE78E], [0xA6DB, 0xFE11, 0xE78F], [0xA6DC, 0xFE13, 0xE790],
    [0xA6DD, 0xFE14, 0xE791], [0xA6DE, 0xFE15, 0xE792], [0xA6DF, 0xFE16, 0xE793], [0xA6EC, 0xFE17, 0xE794],
    [0xA6ED, 0xFE18, 0xE795], [0xA6F3, 0xFE19, 0xE796], [0xFE59, 0x9FB4, 0xE81E], [0xFE61, 0x9FB5, 0xE826],
    [0xFE66, 0x9FB6, 0xE82B], [0xFE67, 0x9FB7, 0xE82C], [0xFE6D, 0x9FB8, 0xE832], [0xFE7E, 0x9FB9, 0xE843],
    [0xFE90, 0x9FBA, 0xE854], [0xFEA0, 0x9FBB, 0xE864]
  ].freeze

  def gb18030_2022_changes = GB18030_2022_CHANGES

  # The WHATWG index follows GB 18030-2022.
  def gb18030_two_byte(edition)
    unicode = read_whatwg_index('index-gb18030.txt').to_h do |pointer, u|
      lead = (pointer / 190) + 0x81
      trail = pointer % 190
      [(lead << 8) | (trail + (trail < 0x3F ? 0x40 : 0x41)), u]
    end
    if edition == 2005
      gb18030_2022_changes.each do |code, u, private_use|
        raise format('index-gb18030.txt: %<code>X is not U+%<u>04X', code:, u:) unless unicode[code] == u

        unicode[code] = private_use
      end
    end
    unicode
  end

  # The same in 2005 and 2022. GB 18030-2005 gave 0x8135F437 (pointer 7457) to
  # U+E7C7 against the ranges, so the range is split there.
  def gb18030_four_byte
    entries = read_whatwg_index('index-gb18030-ranges.txt')
    bmp, supplementary = entries.partition { |pointer, _| pointer <= GB18030_BMP_POINTERS.end }
    raise 'index-gb18030-ranges.txt: unexpected supplementary entries' unless supplementary == [[189_000, 0x10000]]

    ranges = bmp.each_with_index.map do |(pointer, u), i|
      last = i + 1 < bmp.size ? bmp[i + 1][0] - 1 : GB18030_BMP_POINTERS.end
      [pointer, last, u]
    end
    exceptions = { 7457 => 0xE7C7 }
    exceptions.each_key do |pointer|
      i = ranges.index { |first, last, _| pointer.between?(first, last) }
      first, last, u = ranges[i]
      ranges[i, 1] = [[first, pointer - 1, u], [pointer + 1, last, u + (pointer + 1 - first)]].reject { |a, b, _| a > b }
    end
    ranges << [GB18030_SUPPLEMENTARY_POINTERS.begin, GB18030_SUPPLEMENTARY_POINTERS.end, 0x10000]
    check_gb18030_four_byte(ranges, exceptions)
    [ranges, exceptions]
  end

  def check_gb18030_four_byte(ranges, exceptions)
    increasing = ranges.all? { |first, last, _| first <= last } &&
                 ranges.each_cons(2).all? do |(first, last, u), (next_first, _, next_u)|
                   last < next_first && u + (last - first) < next_u
                 end
    raise 'the four-byte ranges of GB18030 do not increase in both the pointer and Unicode' unless increasing

    exceptions.each do |pointer, u|
      next if ranges.none? { |first, last, v| pointer.between?(first, last) || u.between?(v, v + last - first) }

      raise format('the four-byte exception of GB18030 at the pointer %d is in the ranges', pointer)
    end
  end

  def gb18030_four_byte_unicode(ranges, exceptions, pointer)
    return exceptions[pointer] if exceptions.key?(pointer)

    first, _, u = ranges.find { |a, b, _| pointer.between?(a, b) }
    first && (u + pointer - first)
  end

  # All the four-byte codes of the BMP part, which check_mappings compares
  # with Ruby's converter, and only the ends of the rest; the ranges of the
  # compat charset cover the codes between.
  def gb18030_charset(name, edition)
    unicode = (0x00..0x7F).to_h { [it, it] }.merge(gb18030_two_byte(edition))
    ranges, exceptions = gb18030_four_byte
    pointers = [*GB18030_BMP_POINTERS, GB18030_BMP_POINTERS.end + 1, GB18030_SUPPLEMENTARY_POINTERS.begin - 1,
                GB18030_SUPPLEMENTARY_POINTERS.begin, GB18030_SUPPLEMENTARY_POINTERS.end,
                GB18030_SUPPLEMENTARY_POINTERS.end + 1, GB18030_LAST_POINTER]
    four_byte = pointers.map do |pointer|
      code = gb18030_four_byte_code(pointer)
      u = gb18030_four_byte_unicode(ranges, exceptions, pointer)
      unicode[code] = u if u
      code
    end
    align(name, unicode)
    codes = ((0x00..0x7F).to_a + GBK_DOUBLE_CODES + four_byte).sort
    Charset.new(name:, encoding: 'GB18030', codes:, unicode:, place: {})
  end

  # Every double-byte code of the EUC-KR structure is a valid character, mapped or not.
  define_charset('gb2312', 'gb12345') do |name|
    unicode = (0x00..0x7F).to_h { [it, it] }
    read_mapping("#{name.upcase}.TXT", 2).each { |gb, u| unicode[gb | 0x8080] = u }
    align(name, unicode)
    codes = ((0x00..0x7F).to_a + EUC_CN_DOUBLE_CODES).sort
    Charset.new(name:, encoding: name.upcase, codes:, unicode:, place: {})
  end

  # CP936.TXT maps 0x80 to U+20AC. Every double-byte code of the GBK structure
  # is a valid character, mapped or not.
  define_charset('gbk') do |name|
    unicode = read_mapping('CP936.TXT', 2).to_h
    align(name, unicode)
    codes = ((0x00..0x80).to_a + GBK_DOUBLE_CODES).sort
    Charset.new(name:, encoding: 'GBK', codes:, unicode:, place: {})
  end

  # The consistent charset is `gb18030_2022`.
  define_charset('gb18030') { |name| gb18030_charset(name, 2022) }

  # Not an encoding of Naraku yet; check_mappings compares it with Ruby's converter.
  define_charset('gb18030_2005') { |name| gb18030_charset(name, 2005) }

  define_charset('gb18030_2022') do |name|
    unicode = (0x00..0x7F).to_h { [it, it] }.merge(gb18030_two_byte(2022))
    align(name, unicode)
    raise 'a four-byte code of GB18030 is in the mapping table' if unicode.each_key.any? { it > 0xFFFF }

    ranges, exceptions = gb18030_four_byte
    codes = ((0x00..0x7F).to_a + GBK_DOUBLE_CODES).sort
    linear = { form: 'INK_CHARSET_LINEAR_GB18030_FOUR_BYTE', ranges:, exceptions:,
               valid: gb18030_four_byte_code(0)..gb18030_four_byte_code(GB18030_LAST_POINTER) }
    Charset.new(name:, encoding: 'GB18030', codes:, unicode:, place: {}, linear:)
  end

  [%w[gb2312 GB2312], %w[gb12345 GB12345]].each do |name, table|
    alignment(
      id: "#{name}-0xa1a4-middle-dot", charset: name, code: 0xA1A4, from: 0x30FB, to: 0x00B7,
      reason: "#{table} 1-04 (the middle dot) is KATAKANA MIDDLE DOT in #{table}.TXT, but MIDDLE DOT in Ruby, as in " \
              'GBK (CP936.TXT) and GB 18030.',
      source: "Ruby enc/trans/GB/#{table}%UCS.src: \"0x2124 = 0x00B7\" (the converter of enc/trans/chinese.trans)."
    )
    alignment(
      id: "#{name}-0xa1aa-em-dash", charset: name, code: 0xA1AA, from: 0x2015, to: 0x2014,
      reason: "#{table} 1-10 (the dash) is HORIZONTAL BAR in #{table}.TXT, but EM DASH in Ruby, as in GBK " \
              '(CP936.TXT) and GB 18030.',
      source: "Ruby enc/trans/GB/#{table}%UCS.src: \"0x212A = 0x2014\"."
    )
  end

  alignment(
    id: 'gb12345-0xa1ac-double-vertical-line', charset: 'gb12345', code: 0xA1AC, from: 0x2225, to: 0x2016,
    reason: 'GB12345 1-12 is PARALLEL TO in GB12345.TXT, but DOUBLE VERTICAL LINE in Ruby, as GB2312 1-12 in ' \
            'GB2312.TXT, GBK (CP936.TXT) and GB 18030.',
    source: 'Ruby enc/trans/GB/GB12345%UCS.src: "0x212C = 0x2016".'
  )

  %w[gb18030 gb18030_2005 gb18030_2022].each do |name|
    alignment(
      id: "#{name.tr('_', '-')}-0xa3a0-private-use", charset: name, code: 0xA3A0, from: 0x3000, to: 0xE5E5,
      reason: 'GB 18030 (2000, 2005 and 2022) maps 0xA3A0 to the private use U+E5E5, and so does Ruby. The WHATWG ' \
              'index maps it to IDEOGRAPHIC SPACE for the compatibility of the web (noted in the description of ' \
              'index-gb18030.txt), which is not a part of GB 18030 or L2/23-003.',
      source: 'Ruby enc/trans/gb18030-tbl.rb: ["A3A0",0xE5E5] (the converter of enc/trans/gb18030.trans).'
    )
  end
end
