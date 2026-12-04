# frozen_string_literal: true

# The consistent charsets of the Shift_JIS of the Japanese mobile carriers
# (SJIS-DoCoMo, SJIS-KDDI and SJIS-SoftBank, replicas of Windows-31J in Ruby).
module CompatRules
  module_function

  # The user-defined area of Windows-31J (0xF040..0xF9FC).
  USER_DEFINED_AREA = [*0xF0..0xF9].product([*0x40..0x7E, *0x80..0xFC]).map { |l, t| (l << 8) | t }.freeze

  # The private use area of the emoji of SoftBank (UTF8-SoftBank) for their
  # Shift_JIS codes: [first code, first private use code, count].
  SOFTBANK_PRIVATE_USE = [[0xF941, 0xE001, 0x5A], [0xF741, 0xE101, 0x5A], [0xF7A1, 0xE201, 0x5A],
                          [0xF9A1, 0xE301, 0x4D], [0xFB41, 0xE401, 0x4C], [0xFBA1, 0xE501, 0x3E]].freeze

  # The private use characters of SoftBank, and
  # sjis-softbank-user-defined-area-as-softbank-emoji: Ruby's SJIS-SoftBank
  # converter maps the user-defined area to the private use area (as
  # Windows-31J), and then UTF8-SoftBank reads a private use character as the
  # emoji of SoftBank there. So a code of the user-defined area whose private
  # use character is the one of an emoji is that emoji too (e.g. 0xF049 is
  # U+E009, the one of 0xF949, U+260E).
  #
  # sjis-softbank-emoji-area-over-ibm-extensions: the emoji area of SoftBank
  # 0xFB41..0xFBDE is over the IBM extensions of Windows-31J. Its codes
  # without an emoji of EmojiSources.txt are SoftBank's own characters (in the
  # private use area of UTF8-SoftBank, Co), not the kanji of Windows-31J (Ruby
  # converts neither). Returns these codes.
  def softbank_private_use(base, unicode, sequences)
    emoji_of = {}
    SOFTBANK_PRIVATE_USE.each do |first, pua, count|
      code = first
      count.times do |i|
        emoji_of[pua + i] = code
        code += (code & 0xFF) == 0x7E ? 2 : 1 # the trail bytes skip 0x7F
      end
    end
    vendor = emoji_of.filter_map do |pua, code|
      next if USER_DEFINED_AREA.include?(code) || unicode[code] != base.unicode[code] || sequences.key?(code)

      unicode[code] = pua
      code
    end
    USER_DEFINED_AREA.each do |code|
      next unless unicode[code] == base.unicode[code] && !sequences.key?(code)

      emoji = emoji_of[base.unicode[code]] or next
      next if emoji == code

      if sequences.key?(emoji)
        unicode.delete(code)
        sequences[code] = sequences[emoji]
      elsif unicode[emoji] != base.unicode[emoji]
        unicode[code] = unicode[emoji]
      end
    end
    vendor
  end

  # The lines of EmojiSources.txt of the UCD: [Unicode, DoCoMo, KDDI, SoftBank]
  # (the codes of the carriers are their Shift_JIS codes).
  def emoji_sources
    path = File.join(__dir__, '..', '..', 'data', 'unicode', UNICODE_VERSION, 'ucd', 'EmojiSources.txt')
    File.foreach(path).filter_map do |line|
      next if line.start_with?('#') || line.strip.empty?

      line.chomp.split(';', -1)
    end
  end

  # The charset `name`: Windows-31J (`base`), with the emoji of the carrier
  # (in the user-defined area) mapped as EmojiSources.txt of the UCD. An emoji
  # of a sequence of characters (e.g. a keycap) has the properties of its base
  # character.
  def carrier_charset(name, base)
    unicode = base.unicode.dup
    sequences = {}
    column = { 'sjis_docomo' => 1, 'sjis_kddi' => 2, 'sjis_softbank' => 3 }.fetch(name)
    emoji_sources.each do |fields|
      next if fields[column].empty?

      code = fields[column].hex
      us = fields[0].split.map(&:hex)
      if us.size == 1
        unicode[code] = us[0]
      else
        unicode.delete(code)
        sequences[code] = us
      end
    end
    emoji = unicode.keys.reject { unicode[it] == base.unicode[it] } + sequences.keys
    align(name, unicode, sequences)
    vendor = name == 'sjis_softbank' ? softbank_private_use(base, unicode, sequences) : []
    encoding = { 'sjis_docomo' => 'SJIS-DoCoMo', 'sjis_kddi' => 'SJIS-KDDI', 'sjis_softbank' => 'SJIS-SoftBank' }.fetch(name)
    # Ruby's converter converts only some of the emoji, and none of the other
    # codes of the user-defined area (Co).
    unconverted = emoji.to_h { [it, NOT_IN_RUBY_CONVERTER] }
    (USER_DEFINED_AREA + vendor).each { unconverted[it] ||= USER_DEFINED_CODE }
    # The slots of CP932 in the order of Ruby's converters from UTF8-DoCoMo and
    # so on (enc/trans/emoji_sjis_*.trans: the emoji, JISX0208VDC:NEC,
    # CP932VDC:NEC_IBM, CP932VDC:IBM, CP932UDA, JISX0208:MS).
    slots = cp932_slots('NEC special characters', 'NEC-selected IBM extensions', 'IBM extensions', 'user-defined area',
                        'JIS X 0208')
    Charset.new(name:, encoding:, codes: base.codes, unicode:, place: base.place, sequences:, unconverted:, slots:)
  end

  # The UTF-8 of the carriers (UTF8-DoCoMo, UTF8-KDDI, UTF8-SoftBank): the
  # private use characters of each carrier's emoji, from its Shift_JIS codes,
  # as each carrier's documents give them (tools/compat/mappings/README.md):
  #
  # - utf8-docomo-emoji-private-use: the private use character of a Shift_JIS
  #   code in the order of the user-defined area of Windows-31J (0xF89F is
  #   U+E63E).
  # - utf8-kddi-emoji-private-use: the ranges `KDDI_PRIVATE_USE`.
  # - utf8-softbank-emoji-private-use: `SOFTBANK_PRIVATE_USE`.
  #
  # KDDI's ranges: [first Shift_JIS code, last one, first private use character].
  KDDI_PRIVATE_USE = [[0xF340, 0xF352, 0xE5CD], [0xF353, 0xF37E, 0xEA80], [0xF380, 0xF3CE, 0xEAAC],
                      [0xF3CF, 0xF3FC, 0xEB0E], [0xF440, 0xF47E, 0xEB3C], [0xF480, 0xF48D, 0xEB7B],
                      [0xF640, 0xF67E, 0xE468], [0xF680, 0xF6FC, 0xE4A7], [0xF740, 0xF77E, 0xE524],
                      [0xF780, 0xF7D1, 0xE563], [0xF7D2, 0xF7E4, 0xEAFB], [0xF7E5, 0xF7FC, 0xE5B5]].freeze

  # The private use character of the emoji of the Shift_JIS code `code` of the
  # carrier whose Shift_JIS charset is `name`.
  def carrier_private_use(name, code)
    case name
    when 'sjis_docomo'
      # 188 codes per lead byte from 0xF040 (U+E000).
      trail = code & 0xFF
      0xE000 + (((code >> 8) - 0xF0) * 188) + trail - (trail >= 0x80 ? 0x41 : 0x40)
    when 'sjis_kddi'
      first, _, pua = KDDI_PRIVATE_USE.find { |a, b, _| (a..b).cover?(code) }
      raise format('no emoji of KDDI at %X', code) unless first

      pua + code - first
    when 'sjis_softbank'
      SOFTBANK_PRIVATE_USE.each do |first, pua, count|
        c = first
        count.times do |i|
          return pua + i if c == code

          c += (c & 0xFF) == 0x7E ? 2 : 1 # the trail bytes skip 0x7F
        end
      end
      raise format('no emoji of SoftBank at %X', code)
    end
  end

  # The consistent charset of the UTF-8 of a carrier: the code points as
  # themselves (the linear ranges), except the private use characters of the
  # carrier's emoji, which map as its Shift_JIS codes do (by `EmojiSources.txt`
  # of the UCD; a keycap or a flag to its sequence). Its emoji without a
  # mapping there stay private use characters (Co), as in UTF-8.
  #
  # The slots: the carrier's emoji, then the other code points, in the order
  # that encoding a character of both chooses (Ruby's converter from UTF-8
  # gives U+2600 as U+E63E of UTF8-DoCoMo).
  def utf8_carrier_charset(name)
    sjis = name.sub('utf8_', 'sjis_')
    column = { 'sjis_docomo' => 1, 'sjis_kddi' => 2, 'sjis_softbank' => 3 }.fetch(sjis)
    unicode = {}
    sequences = {}
    emoji_sources.each do |fields|
      next if fields[column].empty?

      code = carrier_private_use(sjis, fields[column].hex)
      raise format('two emoji at U+%04X', code) if unicode.key?(code) || sequences.key?(code)

      us = fields[0].split.map(&:hex)
      if us.size == 1
        unicode[code] = us[0]
      else
        sequences[code] = us
      end
    end
    emoji = (unicode.keys + sequences.keys).sort
    # The other code points but the surrogates (not valid in UTF-8).
    gaps = [-1, *(emoji + (0xD800..0xDFFF).to_a).sort, 0x110000].each_cons(2).filter_map do |a, b|
      [a + 1, b - 1] if b > a + 1
    end
    linear = { form: 'INK_CHARSET_LINEAR_UNICODE', ranges: gaps.map { |a, b| [a, b, a] },
               valid: [0..0xD7FF, 0xE000..0x10FFFF] }
    slots = [['carrier emoji', emoji.slice_when { |a, b| b != a + 1 }.map { it.first..it.last }],
             ['Unicode', gaps.map { |a, b| a..b }]]
    encoding = { 'utf8_docomo' => 'UTF8-DoCoMo', 'utf8_kddi' => 'UTF8-KDDI', 'utf8_softbank' => 'UTF8-SoftBank' }
               .fetch(name)
    # Ruby's converter converts only some of the emoji (as for the Shift_JIS).
    unconverted = emoji.to_h { [it, NOT_IN_RUBY_CONVERTER] }
    Charset.new(name:, encoding:, codes: emoji, unicode:, place: {}, sequences:, unconverted:, linear:, slots:)
  end
end
