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
    # Ruby's converter converts only some of the emoji (missing-in-ruby-converter),
    # and none of the other codes of the user-defined area (user-defined-area: Co).
    unconverted = emoji.to_h { [it, 'missing-in-ruby-converter'] }
    (USER_DEFINED_AREA + vendor).each { unconverted[it] ||= 'user-defined-area' }
    # The slots of CP932 in the order of Ruby's converters from UTF8-DoCoMo and
    # so on (enc/trans/emoji_sjis_*.trans: the emoji, JISX0208VDC:NEC,
    # CP932VDC:NEC_IBM, CP932VDC:IBM, CP932UDA, JISX0208:MS).
    slots = cp932_slots('NEC special characters', 'NEC-selected IBM extensions', 'IBM extensions', 'user-defined area',
                        'JIS X 0208')
    Charset.new(name:, encoding:, codes: base.codes, unicode:, place: base.place, sequences:, unconverted:, slots:)
  end
end
