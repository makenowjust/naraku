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
    assert_equal u('ài̇σ'), mapped(UTF_8, :downcase, u('ÀİΣ'))
    # No contexts (as in Ruby): the final sigma stays σ.
    assert_equal u('σσ'), mapped(UTF_8, :downcase, u('ΣΣ'))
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

  # capitalize-follows-ruby-definition: downcase the whole string, then the
  # titlecase of the first character.
  def test_unicode_capitalize_definition
    assert_equal u('ǅemal'), mapped(UTF_8, :capitalize, u('ǄEMAL'))
    # The titlecase of Mkhedruli is itself (UnicodeData), so Mtavruli becomes Mkhedruli.
    assert_equal u('აბგ'), mapped(UTF_8, :capitalize, u('ᲐᲑᲒ'))
    assert_equal u('აბგ'), mapped(UTF_8, :capitalize, u('აბგ'))
    assert_equal u('აბგ'), mapped(UTF_8, :capitalize, u('Აბგ'))
    assert_equal [0x10D0], UTF_8.case_map_code(:capitalize, 0x1C90)
    # Asomtavruli and Nuskhuri: the titlecase of Nuskhuri is Asomtavruli.
    assert_equal u('Ⴀⴁ'), mapped(UTF_8, :capitalize, u('ႠႡ'))
    assert_equal u('Ⴀⴁ'), mapped(UTF_8, :capitalize, u('ⴀⴁ'))
    # :turkic: I downcases to ı, whose titlecase is I.
    assert_equal u('Iı'), mapped(UTF_8, :capitalize, u('II'), :turkic)
    assert_equal u('İi'), mapped(UTF_8, :capitalize, u('İİ'), :turkic)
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

  def test_consistent_charset_not_available
    _, _, error, = map(ISO_8859_1, :upcase, 'a'.b, mode: :consistent)
    refute_equal 0, error
  end

  # ==========================================================================
  # Capacity, invalid input, and the modified flag
  # ==========================================================================

  def test_capacity
    assert_equal [0, ''.b, 0, false], map(UTF_8, :upcase, u('ß'), cap: 1)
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

          # The result is the concatenation of the mappings of the characters.
          expected = +''.b
          offset = 0
          first = true
          while offset < str.bytesize
            _, len, code = enc.next_char(str.byteslice(offset..))
            char_op = op == :capitalize && !first ? :downcase : op
            enc.case_map_code(char_op, code).each { expected << enc.encode(it) }
            offset += len
            first = false
          end
          assert_equal expected, out, message

          # Mapping in small pieces gives the same result.
          pieces = +''.b
          rest = str
          current = op
          until rest.empty?
            r, o, e, = enc.case_map(current, rest, cap: 6)
            assert_equal 0, e, message
            assert_operator r, :>, 0, message
            pieces << o
            rest = rest.byteslice(r..)
            current = :downcase if current == :capitalize
          end
          assert_equal out, pieces, message
        end
      end
    end
  end

  # ==========================================================================
  # The compat charsets and their specification (tools/compat_rules.rb)
  # ==========================================================================

  COMPAT = { 'ascii' => US_ASCII, 'iso_8859_1' => ISO_8859_1, 'shift_jis' => SHIFT_JIS }.freeze

  def test_compat_case_maps_are_the_rules
    COMPAT.each do |name, enc|
      _, table = CompatRules.build(name, '17.0.0')
      maps = table.maps.to_h { [[it.op, it.option, it.code], it.to] }
      CompatRules.charset(name).codes.each do |code|
        CompatCharset::CASE_MAP_OPS.each do |op|
          CompatCharset::CASE_MAP_OPTIONS.each do |option|
            next if op == 'fold' && option != 'none'

            options = option == 'none' ? [] : [option.to_sym]
            expected = maps.fetch([op, option, code], [code])
            if op == 'capitalize'
              # The table has the titlecase of one code; capitalize applies it
              # to the first code of the downcase.
              lower = maps.fetch(['downcase', option, code], [code])
              expected = maps.fetch(['capitalize', option, lower.first], [lower.first]) + lower.drop(1)
            end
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
