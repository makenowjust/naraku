# frozen_string_literal: true

require_relative '../test_helper'

# The prefilters of the programs (`Naraku::Compiler::Prefilter`): a search
# with them finds the matches that it finds without them (without the
# optimizations), from each byte of the string, also where the bytes that
# they look for are in the middle of a character or in an invalid one.
module EnginePrefilterTest
  include NarakuImplementations

  UTF_8 = Naraku::Encoding::UTF_8

  # The patterns and their prefilters in UTF-8: the kind, the distances of
  # the needle, the flags, the least length of a match (`min`), and the most
  # bytes to the end of the string (`end`).
  PREFILTERS = {
    'needle' => 'literal 0 min=6',
    '\bneedle\b' => 'literal 0 min=6',
    '^needle$' => 'literal 0 line_head min=6',
    '(?<=foo)bar' => 'literal 0 min=3',
    'need(?!le )le' => 'literal 0 min=6',
    'foo\Kbar' => 'literal 0 min=6',
    '(?:ab)+c' => 'literal 0 min=3',
    '[ぁ-ん]+' => 'literal 0 min=1',
    'apple|banana|cherry' => 'literals 0 min=5',
    # Literals of one byte each are searched by the table of the first bytes
    # if it has at most 3 bytes.
    '[ab]...' => 'none head min=4',
    'a|b|c' => 'none head min=1',
    '[abcd]...' => 'literals 0 min=4',
    '(?i)cat|dog' => 'literals 0 min=3',
    'あい|うえ' => 'literals 0 min=6',
    '^(?:foo|bar)' => 'literals 0 line_head min=3',
    # A needle at no bounded distance is kept: a search tries no position
    # where it is not after.
    '(?:foo|bar)+baz' => 'literal 3.. head min=6',
    '(?:a|.)b' => 'literal 1..4 head min=2',
    '\Aab' => 'begin_string min=2',
    '(?=a)\Gab' => 'begin_matching min=2',
    '(?i)needle' => 'sets 0 min=6',
    '[Nn]eedle' => 'literals 0 min=6',
    'a[bc]d' => 'sets 0 min=3',
    'need[lL]e' => 'literal 0 min=6',
    '(?i)fork' => 'sets 0 min=4',
    '(?i)é' => 'literal 0 min=2',
    '(?i)straße' => 'none head min=7',
    '(a|bc)foo' => 'literals 0 min=4',
    '\w+@example\.com' => 'literal 1.. head loop_before_needle min=13',
    '\w*@ex' => 'literal 0.. head loop_before_needle min=3',
    # A loop of characters of several bytes, and one with a character
    # between it and the needle.
    '[a-zあ]+@ex' => 'literal 1.. head min=4',
    '\w+\d@ex' => 'literal 2.. head min=5',
    '(?=abcd)..' => 'literal 0 min=2',
    '.*foo' => 'literal 0.. head next_line min=3',
    '.*?foo' => 'literal 0.. head next_line min=3',
    '(?m).*foo' => 'literal 0.. once min=3',
    '(?m)^.*foo' => 'literal 0.. line_head next_line min=3',
    '(.*)x\1' => 'literal 0.. head min=1',
    '\b.*foo' => 'literal 0.. head min=3',
    'abc\z' => 'literal 0 min=3 end=3',
    'a(?:b|cd)\Z' => 'literal 0 min=2 end=4',
    '\d+\z' => 'literals 0 min=1',
  }.freeze
  # The flags of the prefilters, as `describe` names them.
  FLAGS = %i[head line_head next_line once loop_before_needle].freeze

  # The encodings, the patterns and the strings (bytes).
  CASES = [
    [UTF_8, 'needle', ["\x80needle", "\xE3\x81needle", 'neeneedle needle', 'needl', '']],
    [UTF_8, '\bneedle\b', ['needles needle', 'aneedle needle']],
    [UTF_8, '^needle$', ["a needle\nneedle\n", 'needle']],
    [UTF_8, '(?<=foo)bar', ['bar foobar', "foo\x80bar"]],
    [UTF_8, 'need(?!le )le', ['needle needle', 'needle ']],
    [UTF_8, 'foo\Kbar', ['foo foobar']],
    [UTF_8, '(?:ab)+c', %w[abab ababc aabc]],
    [UTF_8, 'あい', ["\xE3あい", 'ああい', "\x81\x82あい"]],
    [UTF_8, '[ぁ-ん]+', ['aあ', "\xE3\x81", "\xE3\x81\x82", "a\xE3"]],
    [UTF_8, 'apple|banana|cherry', ['a banana', 'cherr cherry', 'appl']],
    [UTF_8, '(?:a|.)b', ["\xE3\x81b", 'あb', "\x80b", "\nb"]],
    [UTF_8, '\Aab', %w[ab aab]],
    [UTF_8, '(?=a)\Gab', %w[ab aab]],
    # Under `i`, the characters whose case foldings begin the case folding
    # of the string: `ſ` (to `s`), `ﬆ` (to `st`), `ß` and `ẞ` (to `ss`).
    [UTF_8, '(?i)needle', ['a NeEdLe', 'needl NEEDLE']],
    [UTF_8, '(?i)straße', ['STRASSE', 'ﬆrasse', 'ſtraße', 'a STRAẞE']],
    [UTF_8, '(?i)ss', %w[ß ẞ ſs aSſ]],
    # `K` (U+212A) folds to `k`, in three bytes.
    [UTF_8, '(?i)fork', ['FORK', "for\u212A", 'a forK']],
    # The characters that fold to the same code share their first byte.
    [UTF_8, "(?i)\u00E9", ["\u00C9 \u00E9", "\xC3"]],
    [UTF_8, "(?i)\u043B\u043E\u043A", ["\u041B\u041E\u041A \u043B\u043E\u043A", "\u041B\u043E\u043A"]],
    [UTF_8, '[Nn]eedle', ['a Needle', 'nNeedle']],
    [UTF_8, 'a[bc]d', ['abd acd', 'aad']],
    [UTF_8, 'need[lL]e', %w[needLe needle]],
    # An invalid byte sequence is read as the code 0.
    [UTF_8, '[\0]a', ["\x80a", "\0a", 'a']],
    [Naraku::Encoding::SHIFT_JIS, '(?i)ab', ["\x82\x61b", "\x82AB", 'xAb']],
    [UTF_8, '(a|bc)foo', ['afoo bcfoo', 'xfoo', 'bcfo afoo', "\xE3foo"]],
    [UTF_8, '\w+@example\.com', ['a@example.com', '@example.com x@example.co', "\x80@example.com"]],
    [UTF_8, '(?=abcd)..', %w[xabcd abc]],
    [UTF_8, '\d+(?=px)', ['12px', '1 2px 3p']],
    [UTF_8, '[a-z]{3}\d', ['abc1', 'ab1 abcd2']],
    [UTF_8, '.*foo', ["a\nbfoo\nfoo", "fo\nfoo", "\x80foo", "foo\n"]],
    [UTF_8, '.*?foo', %W[a\nbfoo\nfoo xfofoo]],
    [UTF_8, '(?m).*foo', %W[a\nbfoo fo]],
    [UTF_8, '^.*foo', %W[afoo\nbfoo x\nfoo]],
    [UTF_8, '(?m)^.*foo', %W[ab\nfoo foo\nfoo]],
    [UTF_8, '(.*)x\1', %W[abxab ab\nbxb axbx]],
    [UTF_8, '.*a|.*b', %W[xa\nb \nb]],
    [UTF_8, '\b.*foo', ['a foo', '!foo']],
    [UTF_8, 'abc\z', %W[abcabc abc abc\n ab]],
    [UTF_8, 'abc\Z', %W[abc\n abc abcabc\n abc\n\n]],
    [UTF_8, 'a(?:b|cd)\Z', %W[acd\n ab xab\n acdab]],
    [UTF_8, 'あ\Z', ["あ\n", "\xE3\x81\x82", "\x82\n"]],
    [UTF_8, '^foo', %W[foo\nfoo afoo\n a\nfoo foo\n]],
    [UTF_8, '^', ["a\n", "\n\n", '']],
    [Naraku::Encoding::SHIFT_JIS, '^a', ["\x82\na", "\x82a\na"]],
    [Naraku::Encoding::UTF_16LE, "^\x00b\x00", ["\n\x00b\x00", "b\x00\n\x00b\x00", "\n\nb\x00"]],
    [Naraku::Encoding::UTF_16LE, "b\x00\\\x00Z\x00", ["b\x00\n\x00", "b\x00", "\x00b\x00\n\x00"]],
    [Naraku::Encoding::UTF_16LE, ".\x00*\x00b\x00", ["a\x00\n\x00b\x00", "\n\x00a\x00"]],
    # In Shift_JIS, the second byte of a character may be a letter or `\`.
    [Naraku::Encoding::SHIFT_JIS, 'a', ["\x82\x61", "\x82\x61a", "\x82"]],
    [Naraku::Encoding::SHIFT_JIS, 'ab', ["\x82ab", "\x82\x61b ab"]],
    [Naraku::Encoding::SHIFT_JIS, '\\\\', ["\x83\x5C", "\x83\x5C\\"]],
    # In EUC-JP, the second byte of a character may also begin one.
    [Naraku::Encoding::EUC_JP, "\xA2\xA3", ["\xA5\xA2\xA3\xC2", "\xA5\xA2\xA2\xA3"]],
    # In UTF-16, any byte may be in the middle of a code unit.
    [Naraku::Encoding::UTF_16LE, "b\x00", ["\x3D\xD8\x00\xDEb\x00", "b\x01b\x00", "\x00b\x00"]],
    # Strings longer than the blocks of the searches of the bytes (16 bytes):
    # the two rare bytes of a literal, and the first bytes of a pattern when
    # they are two or three.
    [UTF_8, 'needle', ["#{'x' * 40}needle", "#{'needl' * 8}e needle", "#{'n' * 17}eedle#{'e' * 20}needle"]],
    [UTF_8, 'example', ["#{'e' * 30}xample example", 'ex' * 20]],
    [UTF_8, '[ab]\w*foo', ["#{'-' * 33}a#{'x' * 20}foo", "#{'-' * 40}b-foo afoo", '.' * 50]],
    [UTF_8, '[abc]\w*foo', ["#{'-' * 33}c#{'x' * 20}foo", "#{'-' * 40}b-foo afoo"]],
    [Naraku::Encoding::SHIFT_JIS, '[ab]\w*foo', ["#{"\x82a" * 20}afoo", "#{"\x82b" * 10}foo"]],
    # Sets of literals: alternations (of more literals than the buckets, up
    # to the most of a set), of characters of several bytes, under `i`, with
    # a literal that another begins with, after invalid bytes, and with
    # bytes of the literals after the first byte of a character.
    [UTF_8, 'foo|bar|baz', ["#{'-' * 20}baz", "#{'ba' * 12}r foo", "\x80foo\xE3bar", 'fo ba']],
    [UTF_8, 'one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve',
     ["#{'-' * 30}twelve", "#{'tw' * 10}o eleven", 'seve eigh nin', "#{'e' * 40}leven"]],
    [UTF_8, '(?i)abcd|efgh|ijkl|mnop', ["#{'-' * 30}MnOp", "#{'aBc' * 8}D", 'ijk efgH']],
    [UTF_8, 'あい|うえ|かき', ["\xE3あい", "#{'う' * 8}え", "\x81\x82うえ", "#{'-' * 20}かき"]],
    [UTF_8, '(?i)cat|dog', ["#{'-' * 20}CaT", 'xDOG dOg', 'ca do']],
    [UTF_8, '(?i)ask|tell', ['aſk', 'TELL ASK', "#{'-' * 20}tElL"]],
    [UTF_8, 'ab|abc|de', ['abc', 'xabde', 'd', "#{'a' * 20}bc"]],
    [UTF_8, '(?:fo|ba)?zz', ['fozz bazz zz', "#{'f' * 20}ozz"]],
    [Naraku::Encoding::SHIFT_JIS, 'ab|cd', ["\x82ab", "\x82\x63d cd", "#{"\x82a" * 10}b ab"]],
    # Literals of one byte each, by the table of the first bytes or by
    # Teddy.
    [UTF_8, '[ab]...', ["#{'-' * 20}b-c-a", "xxab\x80a..", 'ab', "\xE3\x81a..."]],
    [UTF_8, 'a|b|c', ["#{'-' * 20}c", "\x80b", '']],
    [UTF_8, '[abcd]...', ["#{'-' * 20}d-c-a", "xxab\x80a..", 'abc']],
    # A loop of characters of one byte right before the needle: a search
    # moves on to the run of the bytes of the loop before the needle that it
    # finds. Several runs and needles, a needle of bytes of the loop, and in
    # Shift_JIS, a byte of the loop that is the second byte of the
    # character before the run.
    [UTF_8, '\w+@example\.com',
     ['ab cd@example.com ef@example.com', 'x@example.co y@example.com', "#{'a' * 30} #{'b' * 20}@example.com",
      'a-b@example.com@example.com', '@example.com']],
    [UTF_8, '\w*@ex', ['@ex a@ex', '-@ex', "\x80@ex", 'ab-@ex']],
    [UTF_8, '\w+?@ex', ['ab@ex cd@ex', 'a b@ex']],
    [UTF_8, '[a-z]{2,}@ex', ['a@ex ab@ex', 'x1ab@ex', 'abc@e abc@ex']],
    [UTF_8, '\w+abc', ['xabcabc', '-abcabc', 'abcabc abc', 'abc' * 10, 'ab-abc', 'abc']],
    [UTF_8, '^\w+@ex', ["a b@ex\nc@ex", "ab@ex\n-cd@ex"]],
    [UTF_8, '[a-zあ]+@ex', ['あa@ex', "\xE3\x81a@ex"]],
    [Naraku::Encoding::SHIFT_JIS, '[a-z]+foo', ["\x82abfoo", "\x82a\x82bfoo", "\x82abc xfoo", "#{"\x82a" * 10}bfoo"]],
    [Naraku::Encoding::SHIFT_JIS, '\w+@example\.com', ["\x82a@example.com", "\x82ab@example.com x@example.com"]],
  ].freeze

  # Long strings, for the searches of a literal by the pair of its two
  # rarest bytes (`needle`: `l` and `d` before it), which go by the first
  # byte where it is rare and by the pair where it is common: the first byte
  # rare, common (with pairs that are not the literal in `ld`), common after
  # rare, rare after common, farther than they go by the pair at once, and
  # at the ends of the string. And literals of one byte each.
  LONG_CASES = [
    [UTF_8, 'needle', [
      "#{"#{'x' * 999}l" * 20}needle",
      "#{'l-' * 10_000}needle#{'ld' * 5000}needle",
      "#{"#{'x' * 999}l" * 20}#{'ld-l' * 5000}needle",
      "#{'ld' * 300}#{'-' * 20_000}needle#{'x' * 30}needle",
      "needle#{'l' * 20_000}needle",
    ]],
    [UTF_8, '[ab]...', ["#{'-' * 20_000}a---", 'ab-' * 5000]],
    [UTF_8, '[abcd]...', ["#{'-' * 20_000}d---", 'cd-' * 5000]],
  ].freeze

  def test_prefilters
    PREFILTERS.each do |pattern, prefilter|
      assert_equal prefilter, describe(pattern, UTF_8), "the prefilter of /#{pattern}/"
    end
    assert_equal 'none', describe('needle', UTF_8, optimize: false)
  end

  def test_searches
    CASES.each do |enc, pattern, strings|
      regexps = [true, false].map { new_regexp(pattern.b, enc, optimize: it) }
      strings.each do |string|
        bytes = string.b
        (0..bytes.bytesize).each do |start|
          expected, actual = regexps.map { it.search(bytes, enc, start)&.to_a }
          assert_equal [expected], [actual], "/#{pattern}/ =~ #{bytes.inspect} at #{start} (#{enc.name})"
        end
        expected, actual = regexps.map { it.matches(bytes, enc).map(&:to_a) }
        assert_equal expected, actual, "the matches of /#{pattern}/ in #{bytes.inspect} (#{enc.name})"
      end
    end
  end

  def test_long_searches
    LONG_CASES.each do |enc, pattern, strings|
      regexps = [true, false].map { new_regexp(pattern.b, enc, optimize: it) }
      strings.each do |string|
        bytes = string.b
        n = bytes.bytesize
        [0, 1, 2, n / 2, n - 7, n - 6, n - 5, n].each do |start|
          expected, actual = regexps.map { it.search(bytes, enc, start)&.to_a }
          assert_equal [expected], [actual], "/#{pattern}/ at #{start} of #{n} bytes"
        end
        expected, actual = regexps.map { it.matches(bytes, enc).map(&:to_a) }
        assert_equal expected, actual, "the matches of /#{pattern}/ in #{n} bytes"
      end
    end
  end

  # The rows of the prefilter end at `Rows::MAX_ROW_LEN` sets: the needle of
  # a long literal is its beginning. The searches on strings where the
  # literal is, where its beginning is without the rest, and where both are,
  # are those without the prefilter.
  def test_needle_of_a_long_literal
    max = Naraku::Compiler::Prefilter::Rows::MAX_ROW_LEN
    literal = Array.new(4 * max) { |i| (97 + ((i * 7) % 26)).chr }.join
    assert_equal [Naraku::Program::PREFILTER_LITERAL, literal[0, max]], needle(literal)
    regexps = [true, false].map { new_regexp(literal.b, UTF_8, optimize: it) }
    beginning = literal[0, max + 10]
    ["#{'-' * 1000}#{literal}", "#{beginning}-#{beginning}#{literal}x", "#{beginning * 3}#{literal[0..-2]}",
     literal * 3].each do |string|
      expected, actual = regexps.map { it.matches(string.b, UTF_8).map(&:to_a) }
      assert_equal expected, actual, "the matches in #{string.bytesize} bytes"
    end
  end

  # The blocks after the negative lookaheads of `(?!ab)a` and `(?!ab).` are a
  # chain, whose rows the prefilter reads from each block: with `a`, a row
  # to the end of the pattern from each, which ends at `Rows::MAX_ROW_LEN`
  # sets, and with `.`, the rows of one byte of the blocks after it, which it
  # reads once (2000 lookaheads took 3 s in Ruby).
  def test_rows_of_chains_of_negative_lookaheads
    max = Naraku::Compiler::Prefilter::Rows::MAX_ROW_LEN
    n = 2 * max
    pattern = '(?!ab)a' * n
    assert_equal [Naraku::Program::PREFILTER_LITERAL, 'a' * max], needle(pattern)
    regexp = new_regexp(pattern.b, UTF_8)
    assert_equal [[1, n + 1]], regexp.search("b#{'a' * (n + 1)}".b, UTF_8).to_a
    assert_nil regexp.search("#{'a' * n}b".b, UTF_8)
    regexp = new_regexp(('(?!ab).' * 2000).b, UTF_8)
    assert_equal [[0, 2000]], regexp.search("#{'a' * 2001}b".b, UTF_8).to_a
    assert_equal [[1, 2001]], regexp.search("a#{'b' * 2000}".b, UTF_8).to_a
  end

  private

  # The kind of the prefilter of the pattern, and its string (that of a
  # literal).
  def needle(pattern)
    parser = Naraku::Parser.new(UTF_8, pattern.b)
    args = lower_tree(parser, parser.parse, UTF_8)
    [args[-2][0], args[1][args[-2][1]]]
  end

  def describe(pattern, enc, optimize: true)
    parser = Naraku::Parser.new(enc, pattern.b)
    kind, _, _, _, min, max, flags, _, min_len, max_to_end = lower_tree(parser, parser.parse, enc, optimize:)[-2]
    words = [constant_name(kind) { !FLAGS.include?(it.to_s.delete_prefix('PREFILTER_').downcase.to_sym) }]
    words << distances(min, max) if %w[literal sets literals].include?(words[0])
    words.concat(FLAGS.select { flags.anybits?(Naraku::Program.const_get("PREFILTER_#{it.upcase}")) })
    words << "min=#{min_len}" if min_len.positive?
    words << "end=#{max_to_end}" unless max_to_end == Naraku::Program::PREFILTER_NO_BOUND
    words.join(' ')
  end

  def constant_name(value)
    name = Naraku::Program.constants.find do |c|
      c.start_with?('PREFILTER_') && c != :PREFILTER_NO_BOUND && Naraku::Program.const_get(c) == value && yield(c)
    end
    name.to_s.delete_prefix('PREFILTER_').downcase
  end

  def distances(min, max)
    return min.to_s if min == max
    return "#{min}.." if max == Naraku::Program::PREFILTER_NO_BOUND

    "#{min}..#{max}"
  end
end

NarakuImplementations.test_classes(EnginePrefilterTest)
