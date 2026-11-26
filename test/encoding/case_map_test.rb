# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../tools/compat_rules'

# Tests of case mapping (`nk_encoding_case_map`), with expected values,
# invariants, and the fixed tables of the compat charsets (tests-against-expected-results).
class CaseMapTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8
  ISO_8859_1 = Naraku::Encoding::ISO_8859_1
  SHIFT_JIS = Naraku::Encoding::SHIFT_JIS
  ASCII_8BIT = Naraku::Encoding::ASCII_8BIT
  US_ASCII = Naraku::Encoding::US_ASCII

  NK_ERR_INVALID_BYTE_SEQUENCE = -300

  def map(enc, op, str, *options, **kw)
    read, out, error, modified = enc.case_map(op, str, *options, **kw)
    [read, out, error, modified]
  end

  def mapped(enc, op, str, *options)
    read, out, error, = enc.case_map(op, str, *options)
    assert_equal 0, error
    assert_equal str.bytesize, read
    out
  end

  def u(str) = str.encode('UTF-8').b

  # ==========================================================================
  # Expected values: Unicode
  # ==========================================================================

  def test_unicode_upcase_and_downcase
    assert_equal u('ASS'), mapped(UTF_8, :upcase, u('aß'))
    assert_equal u('ʼN'), mapped(UTF_8, :upcase, u('ŉ'))
    assert_equal u('Ϊ́'), mapped(UTF_8, :upcase, u('ΐ'))
    assert_equal u('Μ'), mapped(UTF_8, :upcase, u('µ'))
    assert_equal u('I'), mapped(UTF_8, :upcase, u('ı'))
    assert_equal u('ài̇ς'), mapped(UTF_8, :downcase, u('ÀİΣ'))
    # Cherokee folds to the uppercase.
    assert_equal u('ꭰ'), mapped(UTF_8, :downcase, u('Ꭰ'))
    assert_equal u('Ꭰ'), mapped(UTF_8, :upcase, u('ꭰ'))
  end

  def test_unicode_capitalize_and_swapcase
    assert_equal u('ǅemal'), mapped(UTF_8, :capitalize, u('ǆEMAL'))
    assert_equal u('Ssa'), mapped(UTF_8, :capitalize, u('ßA'))
    assert_equal u('ǅ'), mapped(UTF_8, :capitalize, u('ǅ'))
    assert_equal u('aBC'), mapped(UTF_8, :swapcase, u('Abc'))
    assert_equal u('dŽ'), mapped(UTF_8, :swapcase, u('ǅ'))
    assert_equal u('SS'), mapped(UTF_8, :swapcase, u('ß'))
  end

  # capitalize-follows-ruby-definition: titlecase for the first character and
  # downcase for the rest, as Ruby.
  def test_unicode_capitalize_definition
    assert_equal u('ǅemal'), mapped(UTF_8, :capitalize, u('ǄEMAL'))
    assert_equal u('ǅemal'), mapped(UTF_8, :capitalize, u('ǆEMAL'))
    # The titlecase of the first character is not that of its downcase.
    { 0x0130 => [0x0130], 0x03F4 => [0x03F4], 0x1E9E => [0x1E9E], 0x2126 => [0x2126], 0x212A => [0x212A],
      0x212B => [0x212B] }.each do |code, expected|
      assert_equal expected, UTF_8.case_map_code(:capitalize, code), format('U+%04X', code)
      assert_equal u([*expected, 0x61].pack('U*')), mapped(UTF_8, :capitalize, u([code, 0x41].pack('U*')))
    end
    assert_equal u('ẞ'), mapped(UTF_8, :capitalize, u('ẞ'))
    # The rule capitalize-georgian-mtavruli-to-mkhedruli: a first Mtavruli is downcased.
    assert_equal u('აბგ'), mapped(UTF_8, :capitalize, u('ᲐᲑᲒ'))
    assert_equal u('აბგ'), mapped(UTF_8, :capitalize, u('Აბგ'))
    assert_equal [0x10D0], UTF_8.case_map_code(:capitalize, 0x1C90)
    # The titlecase of Mkhedruli is itself (UnicodeData).
    assert_equal u('აბგ'), mapped(UTF_8, :capitalize, u('აბგ'))
    # Asomtavruli and Nuskhuri are not in the rule: the titlecase of Nuskhuri is Asomtavruli.
    assert_equal u('Ⴀⴁ'), mapped(UTF_8, :capitalize, u('ႠႡ'))
    assert_equal u('Ⴀⴁ'), mapped(UTF_8, :capitalize, u('ⴀⴁ'))
    # :turkic
    assert_equal u('Iı'), mapped(UTF_8, :capitalize, u('II'), :turkic)
    assert_equal u('İi'), mapped(UTF_8, :capitalize, u('İİ'), :turkic)
    assert_equal u('İ'), mapped(UTF_8, :capitalize, u('i'), :turkic)
  end

  def test_georgian_unassigned
    # U+1CBB and U+1CBC are unassigned in the Mtavruli block: they do not change.
    assert_equal u("\u1CBB"), mapped(UTF_8, :capitalize, u("\u1CBB"))
    assert_equal u("\u1CBC"), mapped(UTF_8, :capitalize, u("\u1CBC"))
  end

  def test_unicode_fold
    assert_equal u('ss'), mapped(UTF_8, :fold, u('ẞ'))
    assert_equal u('ss'), mapped(UTF_8, :fold, u('ß'))
    assert_equal u('ΐ'), mapped(UTF_8, :fold, u('ΐ'))
    assert_equal u('Ꭰ'), mapped(UTF_8, :fold, u('Ꭰ'))
    assert_equal u('i̇'), mapped(UTF_8, :fold, u('İ'))
  end

  def test_unicode_options
    assert_equal u('İ'), mapped(UTF_8, :upcase, u('i'), :turkic)
    assert_equal u('ı'), mapped(UTF_8, :downcase, u('I'), :turkic)
    assert_equal u('i'), mapped(UTF_8, :downcase, u('İ'), :turkic)
    assert_equal u('ı'), mapped(UTF_8, :fold, u('I'), :turkic)
    assert_equal u('İı'), mapped(UTF_8, :swapcase, u('iI'), :turkic)
    assert_equal u('äB'), mapped(UTF_8, :upcase, u('äb'), :ascii)
    assert_equal u('Ä'), mapped(UTF_8, :upcase, u('ä'), :lithuanian)
  end

  # ==========================================================================
  # Expected values: the conditional mappings and the tailorings of the
  # Unicode Standard, 3.13 (SpecialCasing.txt; case-map-follows-unicode)
  # ==========================================================================

  def test_final_sigma
    assert_equal u('σας σας'), mapped(UTF_8, :downcase, u('ΣΑΣ ΣΑΣ'))
    # Not final: not preceded by a cased letter, or followed by one.
    assert_equal u('σ'), mapped(UTF_8, :downcase, u('Σ'))
    assert_equal u('1σ'), mapped(UTF_8, :downcase, u('1Σ'))
    assert_equal u('ασα'), mapped(UTF_8, :downcase, u('ΑΣΑ'))
    # Case-ignorable characters (U+0027 and U+0301) between are skipped.
    assert_equal u("ας'"), mapped(UTF_8, :downcase, u("ΑΣ'"))
    assert_equal u("α'ς"), mapped(UTF_8, :downcase, u("Α'Σ"))
    assert_equal u("ασ'α"), mapped(UTF_8, :downcase, u("ΑΣ'Α"))
    assert_equal u("ας\u0301."), mapped(UTF_8, :downcase, u("ΑΣ\u0301."))
    # capitalize downcases the whole string first; swapcase downcases Σ.
    assert_equal u('Σας'), mapped(UTF_8, :capitalize, u('ΣΑΣ'))
    assert_equal u('ας'), mapped(UTF_8, :swapcase, u('ΑΣ'))
    # The final sigma stays as it is in upcase and fold.
    assert_equal u('ΑΣ'), mapped(UTF_8, :upcase, u('ας'))
    assert_equal u('ασ'), mapped(UTF_8, :fold, u('ΑΣ'))
  end

  def test_turkic
    # After_I: the dot above after I is removed (I followed by the dot is not Not_Before_Dot).
    assert_equal u('i'), mapped(UTF_8, :downcase, u("I\u0307"), :turkic)
    assert_equal u('ix'), mapped(UTF_8, :downcase, u("I\u0307X"), :turkic)
    # Characters of a combining class other than 0 and 230 may be between.
    assert_equal u("i\u0316"), mapped(UTF_8, :downcase, u("I\u0316\u0307"), :turkic)
    # One of the class 230 (Above) blocks them.
    assert_equal u("ı\u0301\u0307"), mapped(UTF_8, :downcase, u("I\u0301\u0307"), :turkic)
    # Without :turkic, nothing special.
    assert_equal u("i\u0307"), mapped(UTF_8, :downcase, u("I\u0307"))
    # The case folding (CaseFolding.txt, status T).
    assert_equal u('ıi'), mapped(UTF_8, :fold, u('Iİ'), :turkic)
    assert_equal u('İ'), mapped(UTF_8, :capitalize, u('i'), :turkic)
  end

  def test_lithuanian
    # More_Above: I, J and Į keep the dot before an accent above.
    assert_equal u("i\u0307\u0300"), mapped(UTF_8, :downcase, u("I\u0300"), :lithuanian)
    assert_equal u("j\u0307\u0301"), mapped(UTF_8, :downcase, u("J\u0301"), :lithuanian)
    assert_equal u("į\u0307\u0303"), mapped(UTF_8, :downcase, u("Į\u0303"), :lithuanian)
    assert_equal u('i'), mapped(UTF_8, :downcase, u('I'), :lithuanian)
    assert_equal u("i\u0316"), mapped(UTF_8, :downcase, u("I\u0316"), :lithuanian)
    # Ì, Í and Ĩ keep the dot.
    assert_equal u("i\u0307\u0300i\u0307\u0301i\u0307\u0303"), mapped(UTF_8, :downcase, u('ÌÍĨ'), :lithuanian)
    # After_Soft_Dotted: upcase removes the dot above after i and j.
    assert_equal u('I'), mapped(UTF_8, :upcase, u("i\u0307"), :lithuanian)
    assert_equal u("J\u0316"), mapped(UTF_8, :upcase, u("j\u0316\u0307"), :lithuanian)
    assert_equal u("I\u0301\u0307"), mapped(UTF_8, :upcase, u("i\u0301\u0307"), :lithuanian)
    assert_equal u("A\u0307"), mapped(UTF_8, :upcase, u("a\u0307"), :lithuanian)
    assert_equal u("I\u0307"), mapped(UTF_8, :upcase, u("i\u0307"))
  end

  NK_ERR_INVALID_CASEMAP_TAILORING = -530

  def test_tailorings
    # The case folding of ASCII only.
    assert_equal u('aÀ'), mapped(UTF_8, :fold, u('AÀ'), :ascii)
    assert_equal 'a'.b + "\xC0".b, mapped(ISO_8859_1, :fold, "A\xC0".b, :ascii)
    # The case folding with the Lithuanian tailoring is the default one.
    assert_equal u('ii̇'), mapped(UTF_8, :fold, u('Iİ'), :lithuanian)
    assert_equal [0x69], UTF_8.case_map_code(:fold, 0x49, :lithuanian)
    assert_raises(ArgumentError) { UTF_8.case_map(:downcase, u('I'), :turkic, :lithuanian) }
    # A value out of nk_casemap_tailoring_t.
    assert_equal NK_ERR_INVALID_CASEMAP_TAILORING, UTF_8.send(:_case_map, 1, 4, 'a', nil, 0, 0)[2]
  end

  def test_state_continues_over_calls
    # The final sigma and capitalize over calls with a small buffer.
    str = u('ΣΑΣ ΣΑΣ')
    out = +''.b
    state = 0
    rest = str
    until rest.empty?
      r, o, e, _, state = UTF_8.case_map(:capitalize, rest, cap: 2, state:)
      assert_equal 0, e
      out << o
      rest = rest.byteslice(r..)
    end
    assert_equal u('Σας σας'), out
  end

  NK_ERR_NO_ROOM = -540

  def test_no_room
    # The output is full after some characters: no error, the caller continues.
    assert_equal [1, 'S'.b, 0], ISO_8859_1.case_map(:upcase, "s\xDF".b, cap: 2)[0, 3]
    # Not even the first character fits: nothing is read or written.
    assert_equal [0, ''.b, NK_ERR_NO_ROOM], ISO_8859_1.case_map(:upcase, "\xDF".b, cap: 1)[0, 3]
    assert_equal [0, ''.b, NK_ERR_NO_ROOM], UTF_8.case_map(:upcase, u('a'), cap: 0)[0, 3]
    # An empty input needs no room.
    assert_equal [0, ''.b, 0], UTF_8.case_map(:upcase, ''.b, cap: 0)[0, 3]
  end

  def test_consistent_bound_of_a_longer_character
    # GB18030: the 1-byte `i` maps to the 4-byte `İ` (U+0130) with :turkic.
    gb18030 = Naraku::Encoding::GB18030
    read, out, error, = gb18030.case_map(:upcase, 'i'.b, :turkic, mode: :consistent)
    assert_equal [1, 0, 4], [read, error, out.bytesize]
    assert_operator out.bytesize, :<=, gb18030.case_map_bound(:upcase, 1)
    assert_equal [0, ''.b, NK_ERR_NO_ROOM], gb18030.case_map(:upcase, 'i'.b, :turkic, cap: 3, mode: :consistent)[0, 3]
  end

  # ==========================================================================
  # Expected values: compat charsets
  # ==========================================================================

  def test_compat_case_maps
    assert_equal 'SS'.b, mapped(ISO_8859_1, :upcase, "\xDF".b)
    assert_equal 'Ss'.b, mapped(ISO_8859_1, :capitalize, "\xDF".b)
    assert_equal 'ss'.b, mapped(ISO_8859_1, :fold, "\xDF".b)
    assert_equal "\xB5\xFF".b, mapped(ISO_8859_1, :upcase, "\xB5\xFF".b) # µ and ÿ have no uppercase in ISO-8859-1
    assert_equal "\xE0".b, mapped(ISO_8859_1, :downcase, "\xC0".b)

    # Shift_JIS changes only ASCII, while `/i` folds full-width letters.
    assert_equal "A\x82\x81".b, mapped(SHIFT_JIS, :upcase, "a\x82\x81".b)
    assert_equal [0x8281], SHIFT_JIS.fold(0x8260)

    assert_equal "\xE9A".b, mapped(ASCII_8BIT, :upcase, "\xE9a".b)
    assert_equal 'A'.b, mapped(US_ASCII, :upcase, 'a'.b)
  end

  # The case mapping of the consistent charset of a non-Unicode encoding: through
  # the table from codes to Unicode and the Unicode case mapping. A character
  # whose mapping has a character that is not in the charset stays as it is.
  def sjis(str) = str.encode('Shift_JIS').b

  def test_consistent_case_map
    # The full-width letters change only in the consistent charset.
    assert_equal sjis('ａｂｃ'), mapped(SHIFT_JIS, :upcase, sjis('ａｂｃ'))
    assert_equal sjis('ＡＢＣ'), mapped_consistent(SHIFT_JIS, :upcase, sjis('ａｂｃ'))
    assert_equal sjis('Αβγ'), mapped_consistent(SHIFT_JIS, :capitalize, sjis('ΑΒΓ'))
    assert_equal sjis('ａＢ'), mapped_consistent(SHIFT_JIS, :swapcase, sjis('Ａｂ'))
    assert_equal sjis('ｘ'), mapped_consistent(SHIFT_JIS, :fold, sjis('Ｘ'))
    # The final sigma ς is not in Shift_JIS: back to the mapping without the condition (σ).
    assert_equal sjis('σασ σασ'), mapped_consistent(SHIFT_JIS, :downcase, sjis('ΣΑΣ ΣΑΣ'))
    # A code without a Unicode character stays.
    assert_equal "\xF0\x40".b, mapped_consistent(SHIFT_JIS, :upcase, "\xF0\x40".b)
    # ISO-8859-1: ÿ (Ÿ, the full and the simple mapping) and µ (Μ) have no
    # uppercase in the charset; ß has SS.
    assert_equal "\xFF\xB5SSA".b, mapped_consistent(ISO_8859_1, :upcase, "\xFF\xB5\xDFa".b)
    # ß: the titlecase Ss is in the charset.
    assert_equal 'Ssa'.b, mapped_consistent(ISO_8859_1, :capitalize, "\xDFA".b)
    assert_equal [0x8281], SHIFT_JIS.case_map_code(:downcase, 0x8260, mode: :consistent)
    assert_equal [0xFF], ISO_8859_1.case_map_code(:upcase, 0xFF, mode: :consistent)
  end

  # The bound holds, and mapping in small pieces with the state gives the same
  # result, also in the consistent charsets.
  def test_consistent_invariants
    [ISO_8859_1, SHIFT_JIS].each do |enc|
      random_strings(enc).each do |str|
        OPS.each do |op|
          read, out, error, = enc.case_map(op, str, mode: :consistent)
          assert_equal [str.bytesize, 0], [read, error]
          assert_operator out.bytesize, :<=, enc.case_map_bound(op, str.bytesize)
          pieces = +''.b
          rest = str
          state = 0
          until rest.empty?
            r, o, _, _, state = enc.case_map(op, rest, cap: 6, state:, mode: :consistent)
            pieces << o
            rest = rest.byteslice(r..)
          end
          assert_equal out, pieces
        end
      end
    end
  end

  def mapped_consistent(enc, op, str, *options)
    read, out, error, = enc.case_map(op, str, *options, mode: :consistent)
    assert_equal 0, error
    assert_equal str.bytesize, read
    out
  end

  # ==========================================================================
  # Capacity, invalid input, and the modified flag
  # ==========================================================================

  def test_capacity
    # Not even the first character fits (test_no_room).
    assert_equal [0, ''.b, NK_ERR_NO_ROOM, false], map(UTF_8, :upcase, u('ß'), cap: 1)
    assert_equal [2, 'SS'.b, 0, true], map(UTF_8, :upcase, u('ß'), cap: 2)
    assert_equal [1, 'A'.b, 0, true], map(UTF_8, :upcase, u('aß'), cap: 2)
  end

  def test_invalid_input
    assert_equal [1, 'A'.b, NK_ERR_INVALID_BYTE_SEQUENCE, true], map(UTF_8, :upcase, "a\xFFb".b)
    assert_equal [1, 'A'.b, NK_ERR_INVALID_BYTE_SEQUENCE, true], map(UTF_8, :upcase, "a\xE3\x81".b)
  end

  def test_modified
    assert_equal [3, 'ABC'.b, 0, false], map(UTF_8, :upcase, 'ABC'.b)
    assert_equal [3, 'Abc'.b, 0, false], map(UTF_8, :capitalize, 'Abc'.b)
  end

  # ==========================================================================
  # Invariants
  # ==========================================================================

  OPS = %i[upcase downcase capitalize swapcase fold].freeze

  # Final_Sigma (the Unicode Standard, 3.13, Table 3-17): preceded by a cased
  # letter and case-ignorable ones, and not followed by case-ignorable ones and
  # a cased letter.
  def final_sigma?(codes, index)
    cased = ->(c) { UTF_8.has?(c, 'Cased') }
    ignorable = ->(c) { UTF_8.has?(c, 'Case_Ignorable') }
    before = codes[0...index].reverse.drop_while { ignorable.call(it) && !cased.call(it) }.first
    after = codes[(index + 1)..].drop_while { ignorable.call(it) && !cased.call(it) }.first
    before && cased.call(before) && !(after && cased.call(after))
  end

  def random_strings(enc)
    random = Random.new(0x6361)
    pool =
      case enc
      when UTF_8 then %w[a Z ß ẞ İ ı ǅ ǆ Σ ΐ ŉ µ Ꭰ ꭰ Ა あ Ａ].map { u(it) }
      when SHIFT_JIS then ['a', 'Z', "\x82\x60", "\x82\x81", "\xB1", "\x83\x41"].map(&:b)
      else ['a', 'Z', "\xDF", "\xC0", "\xE0", "\xB5", "\xFF", "\x80"].map(&:b)
      end
    Array.new(300) { Array.new(random.rand(1..12)) { pool.sample(random:) }.join.b }
  end

  [UTF_8, ISO_8859_1, SHIFT_JIS, ASCII_8BIT].each do |enc|
    define_method(:"test_invariants_#{enc.name.downcase.tr('-', '_')}") do
      random_strings(enc).each do |str|
        OPS.each do |op|
          message = "#{enc.name} #{op} #{str.unpack1('H*')}"
          read, out, error, = enc.case_map(op, str)
          assert_equal [str.bytesize, 0], [read, error], message

          # The bound holds.
          assert_operator out.bytesize, :<=, enc.case_map_bound(op, str.bytesize), message

          # The result is the concatenation of the mappings of the characters,
          # except Σ, which depends on its context (Final_Sigma).
          chars = []
          offset = 0
          while offset < str.bytesize
            _, len, code = enc.next_char(str.byteslice(offset..))
            chars << code
            offset += len
          end
          expected = +''.b
          chars.each_with_index do |code, i|
            char_op = op == :capitalize && !i.zero? ? :downcase : op
            mapping =
              if code == 0x03A3 && enc == UTF_8 && %i[downcase swapcase].include?(char_op)
                [final_sigma?(chars, i) ? 0x03C2 : 0x03C3]
              else
                enc.case_map_code(char_op, code)
              end
            mapping.each { expected << enc.encode(it) }
          end
          assert_equal expected, out, message

          # Mapping in small pieces with the state gives the same result.
          pieces = +''.b
          rest = str
          state = 0
          until rest.empty?
            r, o, e, _, state = enc.case_map(op, rest, cap: 6, state:)
            assert_equal 0, e, message
            assert_operator r, :>, 0, message
            pieces << o
            rest = rest.byteslice(r..)
          end
          assert_equal out, pieces, message
        end
      end
    end
  end

  # ==========================================================================
  # The compat charsets and their specification (tools/compat_rules.rb)
  # ==========================================================================

  # The compat charsets and an encoding of each (add yours in the section of your family).
  COMPAT = {
    'ascii' => US_ASCII,
    'iso_8859_1' => ISO_8859_1,
    # ---- Japanese
    'shift_jis' => SHIFT_JIS,
    'euc_jp' => Naraku::Encoding::EUC_JP,
    'windows_31j' => Naraku::Encoding::WINDOWS_31J,
    # ---- Korean
    'euc_kr' => Naraku::Encoding::EUC_KR,
    'cp949' => Naraku::Encoding::CP949,

    # ---- Simplified Chinese
    'gb2312' => Naraku::Encoding::GB2312,
    'gb12345' => Naraku::Encoding::GB12345,
    'gbk' => Naraku::Encoding::GBK,
    'gb18030' => Naraku::Encoding::GB18030,

    # ---- Traditional Chinese
    'big5' => Naraku::Encoding::BIG5,
    'big5_hkscs' => Naraku::Encoding::BIG5_HKSCS,
    'big5_uao' => Naraku::Encoding::BIG5_UAO,
    'euc_tw' => Naraku::Encoding::EUC_TW,

    # ---- Special
    'emacs_mule' => Naraku::Encoding::EMACS_MULE,

    # ---- Single-byte
    'iso_8859_2' => Naraku::Encoding::ISO_8859_2,
    'iso_8859_3' => Naraku::Encoding::ISO_8859_3,
    'iso_8859_4' => Naraku::Encoding::ISO_8859_4,
    'iso_8859_5' => Naraku::Encoding::ISO_8859_5,
    'iso_8859_6' => Naraku::Encoding::ISO_8859_6,
    'iso_8859_7' => Naraku::Encoding::ISO_8859_7,
    'iso_8859_8' => Naraku::Encoding::ISO_8859_8,
    'iso_8859_9' => Naraku::Encoding::ISO_8859_9,
    'iso_8859_10' => Naraku::Encoding::ISO_8859_10,
    'iso_8859_11' => Naraku::Encoding::ISO_8859_11,
    'iso_8859_13' => Naraku::Encoding::ISO_8859_13,
    'iso_8859_14' => Naraku::Encoding::ISO_8859_14,
    'iso_8859_15' => Naraku::Encoding::ISO_8859_15,
    'iso_8859_16' => Naraku::Encoding::ISO_8859_16,
    'koi8_r' => Naraku::Encoding::KOI8_R,
    'koi8_u' => Naraku::Encoding::KOI8_U,
    'windows_1250' => Naraku::Encoding::WINDOWS_1250,
    'windows_1251' => Naraku::Encoding::WINDOWS_1251,
    'windows_1252' => Naraku::Encoding::WINDOWS_1252,
    'windows_1253' => Naraku::Encoding::WINDOWS_1253,
    'windows_1254' => Naraku::Encoding::WINDOWS_1254,
    'windows_1255' => Naraku::Encoding::WINDOWS_1255,
    'windows_1256' => Naraku::Encoding::WINDOWS_1256,
    'windows_1257' => Naraku::Encoding::WINDOWS_1257,
    'windows_874' => Naraku::Encoding::WINDOWS_874,

  }.freeze

  def test_compat_case_maps_are_the_rules
    COMPAT.each do |name, enc|
      _, table = CompatRules.build(name, '17.0.0')
      maps = table.maps.to_h { [[it.op, it.option, it.code], it.to] }
      CompatRules.charset(name).codes.each do |code|
        CompatCharset::CASE_MAP_OPS.each do |op|
          CompatCharset::CASE_MAP_OPTIONS.each do |option|
            options = option == 'none' ? [] : [option.to_sym]
            expected = maps.fetch([op, option, code], [code])
            assert_equal expected, enc.case_map_code(op.to_sym, code, *options), "#{name} #{op} #{option} #{code.to_s(16)}"
          end
        end
      end
    end
  end

  # :turkic falls back to the ordinary mapping when İ and ı are not in the charset.
  def test_turkic_fallback
    assert_equal 'I'.b, mapped(ISO_8859_1, :upcase, 'i'.b, :turkic)
    assert_equal 'i'.b, mapped(ISO_8859_1, :downcase, 'I'.b, :turkic)
  end
end
