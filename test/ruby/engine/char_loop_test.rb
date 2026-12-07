# frozen_string_literal: true

require_relative '../test_helper'

# The greedy loops of a character read a run of characters at once, and give
# them back one at a time.
module EngineCharLoopTest
  include NarakuImplementations

  UTF_8 = Naraku::Encoding::UTF_8

  # The last ones keep a choice for each character.
  LOOPS = [
    '.*', '.*foo', '(?m).*b', '"[^"]*"', '\w+ing\b', '\w+\d', 'a*', 'a*a', 'x*', '[a-z]*[a-z]{3}', '[^,]*,[^,]*,x',
    '.*$', '[a-z]*\z', '(.*)b', '(?:.*,){2}x', '(?>.*)a', '(?>a*)a', 'a*+a', '(?=.*b)a', '(?:a|b)*b', 'a.*b.*c',
    '[^é]*é', 'é*e', '\d{2,}x', '\A(?<x>[a-z]*b)\g<x>c', '\((?:[^()]*|\g<0>)*\)',
    '[a-z]+?x', '(a)*b', '\d{2,5}x', '.{0,10}x', '(?i)a*b', '(?<=a[bc]*)d'
  ].freeze

  STRINGS = [
    '', 'a', 'abc', 'aab', 'aaaa', 'foo', 'xfoo foo', "ab\ncd\nb", '"a" "bc" "', 'singing sing', 'ab1 c', 'a,b,c,x',
    'a,,x', 'a,b,x,', '1234x 12345678x', 'abcabcd', 'abbd', '(a(b)c)', '((a)', 'héllo wörld é', 'éee', 'ébé',
    "ab\xFFcfoo", "\xFFa\xC3b", "a\xE3\x81b", 'xyzbbc', 'ab xyzbbc'
  ].freeze

  def test_loops
    STRINGS.each { |string| LOOPS.each { compare(UTF_8, it, string) } }
  end

  # The keys of the memo table at the positions of a run, so that a run
  # reaches some recorded before and fails there.
  MEMO_PATTERNS = [
    '\A(?:a|a)*[ab]*c', '\A(?:aa|a)*[ab]*c', '\A(?:a|ba)*[ab]*c', '\A(?:[ab]*c|a)*d', '\A(?:(?:a|a)[ab]*)*c',
    '\A(?:a|ab){0,3}[ab]*c', '\A(?:a|ab){0,30}[ab]*c', '(?>[ab]*c|a)*d', '\A(?:(?=[ab]*c)a)*b', '(a|b)[cd]*\1',
    '\A(?:ab|a)[ab]*c', '\A(?:a|ab)(?:a|ab)[ab]*c', '\A(?:a|b)[ab]*(?:c|bc)d', '\A(?:a[ab]*){0,5}c',
    '\A(?:(?:a|ab)[ab]*){2,4}c'
  ].freeze

  MEMO_STRINGS = [
    "#{'a' * 12}b", 'ab' * 6, 'aaabaaab', 'aaaacd', 'abcdcdcda', 'ac' * 5, "#{'a' * 20}c", 'abababcaaad', 'bcdcdb'
  ].freeze

  def test_with_memo
    MEMO_STRINGS.each { |string| MEMO_PATTERNS.each { compare(UTF_8, it, string) } }
  end

  ABSENCE = ['(?~abc)', '/\*(?~\*/)\*/', '"(?~")"', '(?~\n\n)', '(?~the)', 'a(?~b)c', '(?~a|bc)d', '(?~é)'].freeze

  ABSENCE_STRINGS = [
    '', 'abc', 'xxabcxx', 'ababc', '/* a */ b */', '/**/', '"ab" "c"', "a\n\nb\n\n", 'the other then', 'aXbc',
    'ac abc', 'abcd', 'bcd ad', 'aéb', "a\xFFbc", "#{'ab' * 40}c"
  ].freeze

  def test_absence
    ABSENCE_STRINGS.each { |string| ABSENCE.each { compare(UTF_8, it, string) } }
  end

  # In Shift_JIS, the second byte of `ソ` is `\`, and in EUC-JP, the bytes of
  # `■` are in `アＢ` across its two characters. In UTF-16, a search that
  # begins at an odd byte reads the surrogate pairs from there.
  ENCODINGS = [
    [Naraku::Encoding::SHIFT_JIS, ['.*\\\\', '[^x]*\\\\', '.*ソ', '(?~ソ)\\\\', '.*.\\\\', '.*[ソ\\\\]x'],
     ['ソソ\\ソソ', 'ソ\\', 'ソソa', 'aソ\\b', 'ソソソ\\x']],
    [Naraku::Encoding::EUC_JP, ['.*■', '[^x]*Ｂ', '(?~■)Ｂ', '.*.Ｂ', '(?~■).Ｂ'], %w[アＢ ア■Ｂ アＢＢア ■■ アアアＢ]],
    [Naraku::Encoding::UTF_16LE, ['.*b', '[^c]*b', '(?~b)c', '\w+b', '.*.b', '(?~c).b'], %w[a😀b😀c 😀😀b bbc ab😀 a😀😀ab]],
  ].freeze

  def test_encodings
    ENCODINGS.each do |enc, patterns, strings|
      strings.each { |string| patterns.each { compare(enc, it.encode(enc.name), string.encode(enc.name)) } }
    end
  end

  def test_heads
    sjis = Naraku::Encoding::SHIFT_JIS
    assert_equal [[0, 5]], search(sjis, '.*\\\\', 'ソソ\\ソソ')
    assert_equal [[2, 3]], search(sjis, '(?~ソ)\\\\', 'ソ\\')
    euc = Naraku::Encoding::EUC_JP
    assert_nil search(euc, '.*■', 'アＢ')
    assert_equal [[0, 4]], search(euc, '.*■', 'ア■Ｂ')
    utf16 = Naraku::Encoding::UTF_16LE
    assert_equal [[0, 8]], search(utf16, '.*b', 'a😀b😀c')
  end

  # In EUC-JP, where the bytes of the run are all second bytes, the heads
  # found back to its beginning are kept.
  def test_long_runs
    {
      UTF_8 => ['.*あ', '(?~いあ)い'], Naraku::Encoding::EUC_JP => ['.*あ', '(?~いあ)い'],
      Naraku::Encoding::SHIFT_JIS => ['.*あ', '[^x]*あ'], Naraku::Encoding::UTF_16LE => ['.*あ', '(?~いあ)い']
    }.each do |enc, patterns|
      string = "#{'い' * 300}あ#{'い' * 300}"
      patterns.each { compare(enc, it.encode(enc.name), string.encode(enc.name), starts: [0, 1, 2]) }
    end
    assert_equal [[0, 602]], search(Naraku::Encoding::EUC_JP, '.*あ', "#{'い' * 300}あ#{'い' * 300}")
  end

  def test_instructions
    {
      '.*foo' => :loop_set, '"[^"]*"' => :loop_set, '\w+ing\b' => :loop_set, '\d{2,}' => :loop_set,
      '/\*(?~\*/)\*/' => :loop_before_shortest_match, '(?~abc)' => :loop_before_shortest_match
    }.each do |source, name|
      assert_includes insn_names(source, optimize: true), name, source
      refute_includes insn_names(source, optimize: false), name, source
    end
    ['[a-z]+?x', '(a)*b', '\d{2,5}x', '.{0,100}x', '(?i)a*b', '(?<=a[bc]*)d', '(?<=(?~ab))c'].each do |source|
      names = insn_names(source, optimize: true)
      refute_includes names, :loop_set, source
      refute_includes names, :loop_before_shortest_match, source
    end
  end

  private

  def compare(enc, pattern, string, starts: nil)
    bytes = string.b
    regexps = [[false, :never], [true, :never], [true, :always], [true, :auto]].map do |optimize, mode|
      regexp = new_regexp(pattern.b, enc, optimize:)
      regexp.engine = :backtrack
      regexp.memo_mode = mode
      [regexp, mode]
    end
    expected = regexps.shift[0]
    (starts || (0..bytes.bytesize)).each do |start|
      want = expected.search(bytes, enc, start)&.to_a
      regexps.each do |regexp, mode|
        where = "/#{pattern.b.inspect}/ =~ #{bytes.inspect} at #{start} (#{enc.name}, #{mode})"
        assert_equal [want], [regexp.search(bytes, enc, start)&.to_a], where
      end
    end
    want = expected.matches(bytes, enc).map(&:to_a)
    regexps.each do |regexp, mode|
      assert_equal want, regexp.matches(bytes, enc).map(&:to_a),
                   "the matches of /#{pattern.b.inspect}/ in #{bytes.inspect} (#{enc.name}, #{mode})"
    end
  end

  def search(enc, pattern, string)
    regexp = new_regexp(pattern.encode(enc.name).b, enc)
    regexp.engine = :backtrack
    regexp.search(string.encode(enc.name).b, enc, 0)&.to_a
  end

  def insn_names(source, optimize:)
    insns = lower_tree(source.b, Naraku.parse(source.b, UTF_8), UTF_8, optimize:)[0].each_slice(4)
    insns.map { Naraku::Program::INSNS[it[0]][0].to_sym }.uniq
  end
end

NarakuImplementations.test_classes(EngineCharLoopTest)
