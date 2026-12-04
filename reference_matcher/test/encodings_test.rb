# frozen_string_literal: true

require_relative '../../test/test_helper'
require 'reference_matcher'

# The encoding a string is matched in: a pattern that is ASCII neutral is
# matched in the encoding of the string, and one that is not in its own.
class ReferenceEncodingsTest < Minitest::Test
  UTF_8 = Naraku::Encoding::UTF_8
  US_ASCII = Naraku::Encoding::US_ASCII
  EUC_JP = Naraku::Encoding::EUC_JP
  SHIFT_JIS = Naraku::Encoding::SHIFT_JIS
  UTF_16LE = Naraku::Encoding::UTF_16LE

  def compile(pattern, enc, **)
    ReferenceMatcher::Regexp.new(pattern.encode(enc.name).b, enc, **)
  end

  def search(regexp, string, enc)
    regexp.search(string.encode(enc.name).b, enc)&.to_a
  end

  # The comments and the names of the groups are not read: they do not make
  # a pattern fixed to its encoding.
  def test_neutral_by_what_is_read
    assert_predicate compile('a(?#é)', UTF_8), :ascii_neutral?
    assert_predicate compile('(?<名前>a)', UTF_8), :ascii_neutral?
    assert_predicate compile('\p{Alpha}', UTF_8), :ascii_neutral?
    refute_predicate compile('é', UTF_8), :ascii_neutral?
    refute_predicate compile('é', UTF_8), :ascii_neutral?
    refute_predicate compile('[a-é]', UTF_8), :ascii_neutral?
    refute_predicate compile('\p{Lu}', UTF_8), :ascii_neutral?
    refute_predicate compile('a'.encode('UTF-16LE'), UTF_16LE), :ascii_neutral?
  end

  # A pattern whose encoding is fixed by who made it (as `/a/u` in Ruby) is
  # not ASCII neutral, whatever it reads: it reads a string of another
  # encoding as a pattern that is not.
  def test_fixed_encoding
    a = compile('[[:alpha:]]', UTF_8, fixed_encoding: true)
    refute_predicate a, :ascii_neutral?
    assert_equal [[0, 1]], search(a, 'a', EUC_JP)
    assert_raises(ReferenceMatcher::IncompatibleEncoding) { search(a, 'あ', EUC_JP) }
    assert_equal [[2, 3]], search(compile('[[:alpha:]]', UTF_8), 'あa', EUC_JP)
  end

  # The compat charset of US-ASCII has no names of characters, so a name
  # makes a pattern fixed to its encoding, unless the charset is the
  # consistent one.
  def test_char_names_by_charset
    refute_predicate compile('\N{LATIN SMALL LETTER A}', UTF_8), :ascii_neutral?
    assert_predicate compile('(*unicode_consistent)\N{LATIN SMALL LETTER A}', UTF_8), :ascii_neutral?
  end

  # A pattern that is ASCII neutral reads a string in its encoding: the
  # result depends on the encoding of the string, not on whether the string
  # is of ASCII only.
  def test_neutral_pattern_in_the_encoding_of_the_string
    lower = compile('\A[[:lower:]]x', UTF_8, is_ignore_case: true)
    assert_equal [[0, 3]], search(lower, 'ssx', UTF_8)
    assert_equal [[0, 4]], search(lower, 'ﬁx', UTF_8)
    assert_equal [[0, 3]], search(lower, 'fix', UTF_8)
    assert_nil search(lower, 'ssx', SHIFT_JIS)

    alpha = compile('\p{Alpha}', UTF_8)
    assert_nil search(alpha, 'あ', EUC_JP)
    assert_equal [[2, 3]], search(alpha, 'あa', EUC_JP)
  end

  # A pattern that is not ASCII neutral reads a string of ASCII only of
  # another ASCII compatible encoding in its own encoding; any other string
  # of another encoding is an error.
  def test_fixed_pattern
    e_acute = compile('é', UTF_8)
    assert_nil search(e_acute, 'abc', EUC_JP)
    assert_raises(ReferenceMatcher::IncompatibleEncoding) { search(e_acute, 'é', EUC_JP) }
    assert_equal [[0, 1]], search(compile('\p{Lu}', UTF_8), 'A', EUC_JP)
  end

  # A pattern that is ASCII neutral is a pattern of the encoding of each
  # string, errors included: under `i`, `[:alpha:]` of UTF-8 has `ss` (of
  # `ß`), and its complement is an error.
  def test_neutral_pattern_errors_in_the_encoding_of_the_string
    regexp = compile('(*class_sets)[^[:alpha:]]', UTF_8, is_ignore_case: true)
    assert_predicate regexp, :ascii_neutral?
    assert_equal [[0, 1]], search(regexp, '1', SHIFT_JIS)
    assert_raises(Naraku::ParseError) { search(regexp, '1', UTF_8) }
  end

  def test_encoding_not_ascii_compatible
    assert_raises(ReferenceMatcher::IncompatibleEncoding) { search(compile('a', US_ASCII), 'a', UTF_16LE) }
  end

  def test_subject_is_a_string
    assert_raises(TypeError) { compile('a', US_ASCII).search(:a, US_ASCII) }
  end
end
