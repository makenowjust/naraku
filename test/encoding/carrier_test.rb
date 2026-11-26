# frozen_string_literal: true

require_relative '../test_helper'

# Tests of the consistent charsets of the Shift_JIS of the Japanese mobile
# carriers (replicas of Windows-31J), and of MacJapanese, with expected values.
class CarrierTest < Minitest::Test
  DOCOMO = Naraku::Encoding::SJIS_DOCOMO
  KDDI = Naraku::Encoding::SJIS_KDDI
  SOFTBANK = Naraku::Encoding::SJIS_SOFTBANK
  MAC_JAPANESE = Naraku::Encoding::MAC_JAPANESE

  def test_compat_charset_is_the_one_of_windows31j
    # The emoji area is the user-defined area of Windows-31J: no properties.
    refute DOCOMO.has?(0xF89F, 'Co')
    assert DOCOMO.has?(0xED40, 'Han')
  end

  def test_emoji
    # EmojiSources.txt: DoCoMo 0xF89F, KDDI 0xF660 and SoftBank 0xF98B are U+2600 (☀).
    assert DOCOMO.has?(0xF89F, 'So', mode: :consistent)
    assert KDDI.has?(0xF660, 'So', mode: :consistent)
    assert SOFTBANK.has?(0xF98B, 'So', mode: :consistent)
    # An emoji Ruby's converter does not convert (missing-in-ruby-converter): 🌀.
    assert DOCOMO.has?(0xF8A4, 'So', mode: :consistent)
    # A code of the user-defined area that is no emoji of EmojiSources.txt: Co.
    assert DOCOMO.has?(0xF94A, 'Co', mode: :consistent)
    assert DOCOMO.has?(0xF040, 'Co', mode: :consistent)
  end

  def test_sequences
    # A keycap (# U+20E3) has the properties of its base character.
    assert DOCOMO.has?(0xF985, 'Po', mode: :consistent)
    # A flag (KDDI 0xF3D1, UK in Ruby: carrier-emoji-flag-gb-as-uk): the regional indicator.
    assert KDDI.has?(0xF3D1, 'So', mode: :consistent)
  end

  def test_softbank
    # sjis-softbank-user-defined-area-as-softbank-emoji: 0xF049 is the emoji of 0xF949 (☎).
    assert SOFTBANK.has?(0xF049, 'So', mode: :consistent)
    # sjis-softbank-emoji-area-over-ibm-extensions: 0xFBAA is SoftBank's own
    # character (Co), not the kanji of Windows-31J.
    assert SOFTBANK.has?(0xFBAA, 'Co', mode: :consistent)
    refute SOFTBANK.has?(0xFBAA, 'Han', mode: :consistent)
  end

  def test_mac_japanese_has_no_consistent_charset_yet
    assert MAC_JAPANESE.charset?(:compat)
    refute MAC_JAPANESE.charset?(:consistent)
  end
end
