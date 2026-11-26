# frozen_string_literal: true

require_relative '../test_helper'

# Tests of the remaining single-byte encodings (ISO-8859-*, Windows-125*,
# KOI8-*, TIS-620, and the replicas of ASCII-8BIT: IBM*, CP85*, mac*,
# Windows-1258, GB1988), with expected values.
class SingleByteTest < Minitest::Test
  E = Naraku::Encoding

  ENCODINGS = {
    'ISO-8859-2' => E::ISO_8859_2, 'ISO-8859-3' => E::ISO_8859_3, 'ISO-8859-4' => E::ISO_8859_4,
    'ISO-8859-5' => E::ISO_8859_5, 'ISO-8859-6' => E::ISO_8859_6, 'ISO-8859-7' => E::ISO_8859_7,
    'ISO-8859-8' => E::ISO_8859_8, 'ISO-8859-9' => E::ISO_8859_9, 'ISO-8859-10' => E::ISO_8859_10,
    'ISO-8859-11' => E::ISO_8859_11, 'ISO-8859-13' => E::ISO_8859_13, 'ISO-8859-14' => E::ISO_8859_14,
    'ISO-8859-15' => E::ISO_8859_15, 'ISO-8859-16' => E::ISO_8859_16,
    'Windows-1250' => E::WINDOWS_1250, 'Windows-1251' => E::WINDOWS_1251, 'Windows-1252' => E::WINDOWS_1252,
    'Windows-1253' => E::WINDOWS_1253, 'Windows-1254' => E::WINDOWS_1254, 'Windows-1255' => E::WINDOWS_1255,
    'Windows-1256' => E::WINDOWS_1256, 'Windows-1257' => E::WINDOWS_1257, 'Windows-1258' => E::WINDOWS_1258,
    'Windows-874' => E::WINDOWS_874, 'KOI8-R' => E::KOI8_R, 'KOI8-U' => E::KOI8_U, 'TIS-620' => E::TIS_620,
    'IBM437' => E::IBM437, 'IBM720' => E::IBM720, 'IBM737' => E::IBM737, 'IBM775' => E::IBM775,
    'CP850' => E::CP850, 'IBM852' => E::IBM852, 'CP852' => E::CP852, 'IBM855' => E::IBM855, 'CP855' => E::CP855,
    'IBM857' => E::IBM857, 'IBM860' => E::IBM860, 'IBM861' => E::IBM861, 'IBM862' => E::IBM862,
    'IBM863' => E::IBM863, 'IBM864' => E::IBM864, 'IBM865' => E::IBM865, 'IBM866' => E::IBM866,
    'IBM869' => E::IBM869, 'GB1988' => E::GB1988,
    'macCentEuro' => E::MAC_CENT_EURO, 'macCroatian' => E::MAC_CROATIAN, 'macCyrillic' => E::MAC_CYRILLIC,
    'macGreek' => E::MAC_GREEK, 'macIceland' => E::MAC_ICELAND, 'macRoman' => E::MAC_ROMAN,
    'macRomania' => E::MAC_ROMANIA, 'macThai' => E::MAC_THAI, 'macTurkish' => E::MAC_TURKISH,
    'macUkraine' => E::MAC_UKRAINE
  }.freeze

  # The replicas of ASCII-8BIT in Ruby (no property above 0x7F in the compat charset).
  ASCII_8BIT_REPLICAS = %w[
    IBM437 IBM720 IBM737 IBM775 CP850 IBM852 CP852 IBM855 CP855 IBM857 IBM860 IBM861 IBM862 IBM863 IBM864 IBM865
    IBM866 IBM869 Windows-1258 GB1988 macCentEuro macCroatian macCyrillic macGreek macIceland macRoman macRomania
    macThai macTurkish macUkraine
  ].freeze

  def mapped(enc, op, bytes, *options, mode: :compat)
    read, out, error, = enc.case_map(op, bytes.b, *options, mode:)
    assert_equal 0, error
    assert_equal bytes.bytesize, read
    out
  end

  def ci?(enc, a, b) = enc.fold(a) == enc.fold(b)

  # ==========================================================================
  # Every encoding
  # ==========================================================================

  def test_every_byte_is_a_character
    ENCODINGS.each do |name, enc|
      assert_equal name, enc.name
      assert enc.charset?(:consistent), name
      (0x00..0xFF).each do |byte|
        assert_equal [:ok, [byte].pack('C')], [enc.encode_with_status(byte)[0], enc.encode(byte)], "#{name} #{byte}"
      end
    end
  end

  # 0x00..0x7F are ASCII in every charset, as Ruby's encodings are
  # ASCII-compatible (CP864.TXT maps 0x25 to ARABIC PERCENT SIGN, IBM's table of IBM720
  # exchanges 0x1A, 0x1C and 0x7F).
  def test_ascii_range_is_ascii
    ENCODINGS.each do |name, enc|
      %i[compat consistent].each do |mode|
        assert enc.has?(0x25, 'Punct', mode:), "#{name} #{mode}"
        assert enc.has?(0x41, 'Upper', mode:), "#{name} #{mode}"
        assert enc.has?(0x7F, 'Cntrl', mode:), "#{name} #{mode}"
        assert_equal [0x61], enc.fold(0x41, mode:), "#{name} #{mode}"
      end
      assert enc.has?(0x1A, 'Cc', mode: :consistent), name
      assert enc.has?(0x25, 'Po', mode: :consistent), name
    end
  end

  # ==========================================================================
  # The replicas of ASCII-8BIT
  # ==========================================================================

  def test_ascii_8bit_replicas
    ASCII_8BIT_REPLICAS.each do |name|
      enc = ENCODINGS.fetch(name)
      # The compat charset: the bytes 0x80..0xFF have no property and do not fold.
      (0x80..0xFF).each do |byte|
        %w[Alpha Graph Print Cntrl Punct Space Word].each { refute enc.has?(byte, it), "#{name} #{byte} #{it}" }
        assert_equal [byte], enc.fold(byte), "#{name} #{byte}"
      end
      assert_equal "\x82".b, mapped(enc, :upcase, "\x82"), name # é of IBM437
    end

    # The consistent charsets, from the tables.
    assert E::IBM437.has?(0x80, 'Lu', mode: :consistent) # Ç
    assert_equal [0x87], E::IBM437.fold(0x80, mode: :consistent) # ç
    assert_equal "\x80".b, mapped(E::IBM437, :upcase, "\x87", mode: :consistent)
    assert E::MAC_ROMAN.has?(0x8A, 'Ll', mode: :consistent) # ä
    assert E::WINDOWS_1258.has?(0xCC, 'Mn', mode: :consistent) # U+0300 COMBINING GRAVE ACCENT
    assert E::IBM866.has?(0x80, 'Cyrillic', mode: :consistent) # А
    assert E::IBM862.has?(0x80, 'Hebrew', mode: :consistent) # א
    assert E::IBM720.has?(0x98, 'Arabic', mode: :consistent) # ء
    assert E::IBM864.has?(0x25, 'Po', mode: :consistent) # % (ASCII, not ARABIC PERCENT SIGN)
    assert E::MAC_CENT_EURO.has?(0x80, 'Lu', mode: :consistent) # Ä (macCentEuro: no converter in Ruby)
  end

  # GB1988 is ASCII only (GB 1988 defines 7 bits, and its ¥ and ‾ are ASCII in Ruby).
  def test_gb1988
    assert E::GB1988.has?(0x24, 'Sc', mode: :consistent) # $ (not ¥)
    assert E::GB1988.has?(0x7E, 'Sm', mode: :consistent) # ~ (not ‾)
    (0x80..0xFF).each { assert E::GB1988.has?(it, 'Cn', mode: :consistent), it.to_s(16) }
  end

  # macThai maps some bytes to a Thai character with Apple's hint character
  # (THAI.TXT): they have the properties of the Thai character.
  def test_mac_thai_sequences
    assert E::MAC_THAI.has?(0x83, 'Mn', mode: :consistent) # U+0E48 U+F875 (MAI EK, low left position)
    assert E::MAC_THAI.has?(0x83, 'Thai', mode: :consistent)
    assert E::MAC_THAI.has?(0xA1, 'Lo', mode: :consistent) # ก
  end

  # Apple's corporate use characters, which Ruby's converters do not have:
  # private use characters (Co).
  def test_apple_corporate_use
    assert E::MAC_ROMAN.has?(0xF0, 'Co', mode: :consistent) # the Apple logo (U+F8FF)
    assert E::MAC_CROATIAN.has?(0xD8, 'Co', mode: :consistent)
    assert E::MAC_TURKISH.has?(0xF5, 'Co', mode: :consistent) # U+F8A0
  end

  # The alignments to Ruby's converters (where the original table and Ruby's
  # converter disagree, Naraku follows the converter).
  def test_alignments
    assert E::WINDOWS_1255.has?(0xCA, 'Mn', mode: :consistent) # HEBREW POINT HOLAM HASER FOR VAV
    assert E::IBM864.has?(0xA7, 'Sc', mode: :consistent) # €
    assert E::IBM864.has?(0x9F, 'Lo', mode: :consistent) # ARABIC TAIL FRAGMENT
  end

  # The mac encodings follow Apple's current tables (Ruby's converters follow
  # earlier versions, to be fixed on Ruby's side).
  def test_mac_current_apple_tables
    assert E::MAC_ROMAN.has?(0xDB, 'Sc', mode: :consistent) # € (Mac OS 8.5)
    assert E::MAC_ROMAN.has?(0xBD, 'Lu', mode: :consistent) # Ω (GREEK CAPITAL LETTER OMEGA)
    assert E::MAC_CYRILLIC.has?(0xA2, 'Lu', mode: :consistent) # Ґ (Mac OS 9.0)
    assert_equal [0xB6], E::MAC_CYRILLIC.fold(0xA2, mode: :consistent) # ґ
    assert E::MAC_UKRAINE.has?(0xFF, 'Sc', mode: :consistent) # €
    assert E::MAC_GREEK.has?(0x9C, 'Sc', mode: :consistent) # € (Mac OS 9.2.2)
    assert E::MAC_GREEK.has?(0xFF, 'Cf', mode: :consistent) # SOFT HYPHEN
    assert E::MAC_ROMANIA.has?(0xAF, 'Lu', mode: :consistent) # Ș
    assert_equal [0xBF], E::MAC_ROMANIA.fold(0xAF, mode: :consistent) # ș
  end

  # ==========================================================================
  # Fixes of Onigmo's single-byte tables
  # ==========================================================================

  def test_case_fold_fixes
    # × and ÷ are not a case pair (Onigmo's fold table of Windows-1252, also in Windows-1250).
    refute ci?(E::WINDOWS_1252, 0xD7, 0xF7)
    refute ci?(E::WINDOWS_1250, 0xD7, 0xF7)
    # ¯ and ¿ are not a case pair.
    refute ci?(E::WINDOWS_1252, 0xAF, 0xBF)
    # € and „ are not a case pair.
    refute ci?(E::ISO_8859_16, 0xA4, 0xA5)
    # ¶ is not in the class of Ά and ά (Onigmo took the place of Ά in ISO-8859-7).
    refute ci?(E::WINDOWS_1253, 0xB6, 0xA2)
    refute ci?(E::WINDOWS_1253, 0xB6, 0xDC)
    assert ci?(E::WINDOWS_1253, 0xA2, 0xDC) # Ά and ά
    # The final ς folds as σ and Σ (Onigmo's tables lack the pair).
    [E::ISO_8859_7, E::WINDOWS_1253].each do |enc|
      assert ci?(enc, 0xF2, 0xF3), enc.name # ς and σ
      assert ci?(enc, 0xF2, 0xD3), enc.name # ς and Σ
    end
  end

  # The printable characters of 0x80..0x9F (Onigmo marks them as the C1 controls).
  def test_c1_area_printable
    [E::WINDOWS_1250, E::WINDOWS_1252, E::WINDOWS_1253, E::WINDOWS_1254, E::WINDOWS_1257].each do |enc|
      refute enc.has?(0x82, 'Cntrl'), enc.name # ‚
      assert enc.has?(0x82, 'Punct'), enc.name
      assert enc.has?(0x82, 'Print'), enc.name
      assert enc.has?(0x80, 'Graph'), enc.name # €
      refute enc.has?(0x80, 'Punct'), enc.name
    end
    assert E::WINDOWS_1252.has?(0x83, 'Lower') # ƒ
    assert E::WINDOWS_1252.has?(0x8A, 'Upper') # Š (not in the C1 controls before)
    # The unassigned bytes stay as they are (windows-125x-unassigned-c1-cntrl).
    refute E::WINDOWS_1252.has?(0x81, 'Cntrl')
    assert E::WINDOWS_1257.has?(0x81, 'Cntrl')
  end

  # The character types of Windows-1250, 1253 and 1257 are their own (Onigmo's
  # tables keep the ones of Windows-1252, ISO-8859-7 and ISO-8859-13 at some bytes).
  def test_borrowed_character_types
    w1250 = E::WINDOWS_1250
    assert w1250.has?(0xA1, 'Alpha') # ˇ (MODIFIER LETTER CARON; ¡ in Windows-1252)
    refute w1250.has?(0xA1, 'Punct')
    refute w1250.has?(0xB2, 'Word') # ˛ (² in Windows-1252)
    refute w1250.has?(0xBD, 'Word') # ˝ (½ in Windows-1252)
    w1253 = E::WINDOWS_1253
    refute w1253.has?(0xA1, 'Punct') # ΅ (‘ in ISO-8859-7)
    assert w1253.has?(0xA5, 'Graph') # ¥ (unassigned in ISO-8859-7:1987)
    refute w1253.has?(0xB6, 'Upper') # ¶ (Ά in ISO-8859-7)
    refute w1253.has?(0xB6, 'Alpha')
    w1257 = E::WINDOWS_1257
    refute w1257.has?(0xA1, 'Graph') # unassigned (” in ISO-8859-13)
    refute w1257.has?(0xFF, 'Punct') # ˙ (’ in ISO-8859-13)
  end

  # € ™ № of Windows-1251 have their properties (Onigmo's table gives them none).
  def test_windows_1251_euro_trade_mark_numero_printable
    [0x88, 0x99, 0xB9].each do |byte| # € ™ №
      assert E::WINDOWS_1251.has?(byte, 'Graph'), byte.to_s(16)
      assert E::WINDOWS_1251.has?(byte, 'Print'), byte.to_s(16)
    end
  end

  # Windows-1256, Windows-1255 and Windows-874 have their own tables (in Ruby
  # they borrow the ones of ISO-8859-6, ISO-8859-8 and ISO-8859-11).
  def test_own_tables
    w1256 = E::WINDOWS_1256
    assert w1256.has?(0x81, 'Alpha') # پ
    refute w1256.has?(0x81, 'Cntrl')
    assert ci?(w1256, 0x8C, 0x9C) # Œ and œ
    assert_equal "\x9C".b, mapped(w1256, :downcase, "\x8C")
    refute w1256.has?(0xD7, 'Alpha') # × (ط in ISO-8859-6)
    assert w1256.has?(0xAD, 'Punct') # SOFT HYPHEN, as ISO-8859-6 (single-byte-soft-hyphen-punct)

    w1255 = E::WINDOWS_1255
    assert w1255.has?(0xC0, 'Alpha') # HEBREW POINT SHEVA
    assert w1255.has?(0xA4, 'Graph') # ₪
    refute w1255.has?(0xDF, 'Graph') # unassigned (‗ in ISO-8859-8)
    assert w1255.has?(0xB9, 'Word') # ¹, as ISO-8859-8 (single-byte-other-number-word)
    refute w1255.has?(0xFD, 'Graph') # LRM, as ISO-8859-8 (iso-8859-8-directional-marks-no-property)

    w874 = E::WINDOWS_874
    assert w874.has?(0x85, 'Punct') # …
    refute w874.has?(0x85, 'Cntrl')
    assert w874.has?(0x80, 'Graph') # €
    assert w874.has?(0x81, 'Cntrl') # unassigned (windows-125x-unassigned-c1-cntrl)
    assert w874.has?(0xE8, 'Alpha') # ่ (MAI EK), as ISO-8859-11 (thai-characters-alpha-word)
  end

  # TIS-620 has the compat charset of ISO-8859-11 (a replica in Ruby), and its own consistent charset.
  def test_tis620
    assert E::TIS_620.has?(0xA0, 'Space')
    assert E::TIS_620.has?(0x85, 'Cntrl')
    assert E::TIS_620.has?(0xA0, 'Cn', mode: :consistent)
    assert E::TIS_620.has?(0x85, 'Cn', mode: :consistent)
    assert E::ISO_8859_11.has?(0xA0, 'Zs', mode: :consistent)
  end

  # ==========================================================================
  # Quirks (tools/compat/single_byte.rb)
  # ==========================================================================

  def test_quirks
    # single-byte-other-number-word
    assert E::WINDOWS_1252.has?(0xB2, 'Word') # ²
    refute E::WINDOWS_1252.has?(0xB2, 'Word', mode: :consistent)
    assert E::KOI8_R.has?(0x9D, 'Word') # ²
    # single-byte-soft-hyphen-punct, single-byte-section-pilcrow-not-punct
    assert E::ISO_8859_2.has?(0xAD, 'Punct')
    refute E::ISO_8859_2.has?(0xA7, 'Punct') # §
    assert E::ISO_8859_2.has?(0xA7, 'Po', mode: :consistent)
    assert E::WINDOWS_1251.has?(0xA7, 'Punct') # § (Windows-1251 has it as punct)
    # iso-8859-nel-not-space
    refute E::ISO_8859_5.has?(0x85, 'Space')
    assert E::ISO_8859_5.has?(0x85, 'Space', mode: :consistent)
    # turkish-dotted-capital-i-folds-to-i
    assert_equal [0x69], E::ISO_8859_9.fold(0xDD) # İ
    assert_equal [0xDD], E::ISO_8859_9.fold(0xDD, mode: :consistent)
    assert_equal [0x69], E::ISO_8859_3.fold(0xA9)
    assert_equal [0x69], E::WINDOWS_1254.fold(0xDD)
    # koi8-string-case-map-ascii-only
    assert_equal "\xC1".b, mapped(E::KOI8_R, :upcase, "\xC1") # а
    assert_equal "\xE1".b, mapped(E::KOI8_R, :upcase, "\xC1", mode: :consistent) # А
    assert ci?(E::KOI8_R, 0xC1, 0xE1)
    # thai-characters-alpha-word
    assert E::ISO_8859_11.has?(0xF1, 'Alpha') # ๑
    refute E::ISO_8859_11.has?(0xF1, 'Digit')
    assert E::ISO_8859_11.has?(0xF1, 'Nd', mode: :consistent)
    assert E::ISO_8859_11.has?(0xDF, 'Word') # ฿
    # iso-8859-2-4-caron-not-alpha
    refute E::ISO_8859_2.has?(0xB7, 'Alpha') # ˇ
    assert E::ISO_8859_2.has?(0xB7, 'Lm', mode: :consistent)
    # iso-8859-3-one-half-punct
    assert E::ISO_8859_3.has?(0xBD, 'Punct') # ½
    # iso-8859-7-2003-additions-no-property
    refute E::ISO_8859_7.has?(0xA4, 'Graph') # €
    assert E::ISO_8859_7.has?(0xA4, 'Sc', mode: :consistent)
    # iso-8859-8-directional-marks-no-property
    refute E::ISO_8859_8.has?(0xFD, 'Graph')
    # windows-1251-latin-1-symbols-punct, windows-1251-nbsp-not-blank
    assert E::WINDOWS_1251.has?(0xA9, 'Punct') # ©
    refute E::WINDOWS_1251.has?(0xA0, 'Blank')
    assert E::WINDOWS_1251.has?(0xA0, 'Space')
    # windows-125x-unassigned-c1-cntrl
    assert E::WINDOWS_1250.has?(0x83, 'Cntrl') # unassigned
  end

  # ==========================================================================
  # Case mapping
  # ==========================================================================

  # The full lowercase of İ ("i̇") is not in the charset, so the case mapping
  # falls back to the simple one (i).
  def test_dotted_capital_i_case_map
    [[E::ISO_8859_3, 0xA9], [E::ISO_8859_9, 0xDD], [E::WINDOWS_1254, 0xDD]].each do |enc, i|
      assert_equal 'i'.b, mapped(enc, :downcase, i.chr), enc.name
      assert_equal 'i'.b, mapped(enc, :swapcase, i.chr), enc.name
      assert_equal 'i'.b, mapped(enc, :downcase, i.chr, mode: :consistent), enc.name
      # turkish-dotted-capital-i-folds-to-i: the fold of strings too (the consistent charset has no simple folding of İ).
      assert_equal 'i'.b, mapped(enc, :fold, i.chr), enc.name
      assert_equal i.chr.b, mapped(enc, :fold, i.chr, mode: :consistent), enc.name
    end
  end

  # Onigmo's ctype table of Windows-1251 marks TAB as print, but `[[:print:]]`
  # does not match it (an internal contradiction). Naraku answers no to both.
  def test_windows_1251_tab_not_print
    refute E::WINDOWS_1251.has?(0x09, 'Print')
  end

  # Windows-1257 has no İ and ı, so :turkic falls back to the ordinary mapping
  # (Onigmo's windows_1257.c uses the bytes of ISO-8859-3, 0xA9 © and 0xB9 ¹).
  def test_windows_1257_turkic_case_map
    assert_equal 'i'.b, mapped(E::WINDOWS_1257, :downcase, 'I', :turkic)
    assert_equal 'I'.b, mapped(E::WINDOWS_1257, :upcase, 'i', :turkic)
  end
end
