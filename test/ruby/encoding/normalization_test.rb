# frozen_string_literal: true

require_relative '../test_helper'

# Tests of the Ruby binding of the Unicode normalization (`normalize`,
# `normalized?` and `normalized_span` of `Naraku::Encoding`): the arguments and
# the results pass through, and the errors are raised. The normalization itself
# is tested in C: the expected values in test/cases/normalization.txt and
# test/cases/normalization_test.txt, and the invariants in
# test/c/normalization_invariants.c (`rake test:c`).
class NormalizationTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8
  SHIFT_JIS = Naraku::Encoding::SHIFT_JIS

  # U+00E9 LATIN SMALL LETTER E WITH ACUTE, and its canonical decomposition.
  E_ACUTE = "\u{E9}"
  E_ACUTE_NFD = "e\u{301}"
  # U+FB01 LATIN SMALL LIGATURE FI, which has a compatibility decomposition.
  FI = "\u{FB01}"

  def test_normalize
    assert_equal [2, E_ACUTE_NFD.b, 0, true, false], UTF_8.normalize(:nfd, E_ACUTE)
    assert_equal [3, E_ACUTE.b, 0, true, false], UTF_8.normalize(:nfc, E_ACUTE_NFD)
    assert_equal [2, E_ACUTE.b, 0, false, false], UTF_8.normalize(:nfc, E_ACUTE)
  end

  # Each form is its own: the ligature is changed only by the compatibility
  # forms, and the accented letter only by the decompositions.
  def test_normalize_forms
    text = FI + E_ACUTE
    results = Naraku::Encoding::NORMALIZATION_FORMS.keys.to_h { [it, UTF_8.normalize(it, text)[1]] }
    expected = { nfc: FI + E_ACUTE, nfd: FI + E_ACUTE_NFD, nfkc: "fi#{E_ACUTE}", nfkd: "fi#{E_ACUTE_NFD}" }
    assert_equal expected.transform_values(&:b), results
    assert_raises(KeyError) { UTF_8.normalize(:nfx, 'a') }
  end

  # Without room for the first piece, nothing is read: `no_room`.
  def test_normalize_capacity
    read, written, error, _, no_room = UTF_8.normalize(:nfd, E_ACUTE, cap: 2)
    assert_equal [0, ''.b, 0, true], [read, written, error, no_room]
    assert_equal [2, E_ACUTE_NFD.b, 0, true, false], UTF_8.normalize(:nfd, E_ACUTE, cap: 3)
    assert_raises(ArgumentError) { UTF_8.normalize(:nfd, E_ACUTE, cap: -1) }
  end

  # The errors are in the result, with what was read before them.
  def test_normalize_errors
    assert_equal [1, 'a'.b, Naraku::ErrorCode::INVALID_BYTE_SEQUENCE, false, false], UTF_8.normalize(:nfc, "a\xFFb".b)
    assert_equal [0, ''.b, Naraku::ErrorCode::UNSUPPORTED_ENCODING, false, false], SHIFT_JIS.normalize(:nfc, 'a')
  end

  # Shift_JIS has the normalization only in the consistent mode: the halfwidth
  # KA and voiced sound mark, FULLWIDTH LATIN CAPITAL LETTER A and FULLWIDTH
  # DIGIT ONE (B6 DE 8260 8250) to KATAKANA LETTER GA, A and 1 (834B 41 31).
  def test_normalize_mode
    assert_equal [6, "\x83\x4BA1".b, 0, true, false], SHIFT_JIS.normalize(:nfkc, "\xB6\xDE\x82\x60\x82\x50".b, mode: :consistent)
  end

  def test_normalized
    assert UTF_8.normalized?(:nfc, E_ACUTE)
    refute UTF_8.normalized?(:nfd, E_ACUTE)
    refute SHIFT_JIS.normalized?(:nfkc, "\xB6\xDE".b, mode: :consistent)
  end

  def test_normalized_errors
    error = assert_raises(Naraku::Error) { UTF_8.normalized?(:nfd, "#{E_ACUTE}\xFF".b) }
    assert_equal Naraku.error_message(Naraku::ErrorCode::INVALID_BYTE_SEQUENCE), error.message
    error = assert_raises(Naraku::Error) { SHIFT_JIS.normalized?(:nfc, 'a') }
    assert_equal Naraku.error_message(Naraku::ErrorCode::UNSUPPORTED_ENCODING), error.message
  end

  def test_normalized_span
    assert_equal 1, UTF_8.normalized_span(:nfd, "a#{E_ACUTE}")
    assert_equal 3, UTF_8.normalized_span(:nfc, "a#{E_ACUTE}")
    assert_equal 1, SHIFT_JIS.normalized_span(:nfkc, "a\xB6\xDE".b, mode: :consistent)
  end

  def test_normalized_span_errors
    error = assert_raises(Naraku::Error) { UTF_8.normalized_span(:nfc, "\xFF".b) }
    assert_equal Naraku.error_message(Naraku::ErrorCode::INVALID_BYTE_SEQUENCE), error.message
    assert_raises(Naraku::Error) { SHIFT_JIS.normalized_span(:nfc, 'a') }
  end
end
