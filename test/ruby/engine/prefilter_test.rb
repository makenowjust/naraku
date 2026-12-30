# frozen_string_literal: true

require_relative '../test_helper'

module EnginePrefilterTest
  include NarakuImplementations

  UTF_8 = Naraku::Encoding::UTF_8

  # `min` is the least length of a match, `end` the most bytes to the end of
  # the string.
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
    '[ab]...' => 'none head min=4',
    'a|b|c' => 'none head min=1',
    '[abcd]...' => 'literals 0 min=4',
    '(?i)cat|dog' => 'literals 0 set_literals min=3',
    'あい|うえ' => 'literals 0 min=6',
    '^(?:foo|bar)' => 'literals 0 line_head min=3',
    '(?:foo|bar)+baz' => 'literal 3.. head min=6',
    '(?:a|.)b' => 'literal 1..4 head min=2',
    '\Aab' => 'begin_string min=2',
    '(?=a)\Gab' => 'end_previous_match min=2',
    '(?i)needle' => 'sets 0 min=6',
    '[Nn]eedle' => 'literals 0 min=6',
    'a[bc]d' => 'sets 0 min=3',
    'need[lL]e' => 'literal 0 min=6',
    '(?i)fork' => 'sets 0 min=4',
    '(?i)é' => 'literal 0 min=2',
    '(?i)straße' => 'literals 0 set_literals min=7',
    '(a|bc)foo' => 'literals 0 min=4',
    '\w+@example\.com' => 'literal 1.. head loop_before_needle min=13',
    '\w*@ex' => 'literal 0.. head loop_before_needle min=3',
    '[a-zあ]+@ex' => 'literal 1.. head min=4',
    '\w+\d@ex' => 'literal 2.. head min=5',
    '(?=abcd)..' => 'literal 0 min=2',
    '.*foo' => 'literal 0.. head next_line min=3',
    '.*?foo' => 'literal 0.. head next_line min=3',
    '(?m).*foo' => 'literal 0.. once min=3',
    '(?m)^.*foo' => 'literal 0.. line_head next_line once_from_line min=3',
    '(?m)^(.*)foo' => 'literal 0.. line_head next_line once_from_line min=3',
    '(.*)x\1' => 'literal 0.. head min=1',
    '\b.*foo' => 'literal 0.. head min=3',
    'abc\z' => 'literal 0 min=3 end=3',
    'ab\Z' => 'literal 0 min=2 end=3',
    'a(?:b|cd)\Z' => 'literal 0 min=2 end=4',
    '\d+\z' => 'literals 0 min=1',
    '[a-q][^u-z]{23}x' => 'literal 24..93 head min=25',
    '[a-q][b-y]{23}x' => 'literal 24 head min=25',
    '[a-q][b-y]{20,30}x' => 'literal 21..31 head min=22',
    '[a-q](?:[b-y][c-x]){20,}x' => 'sets 0 min=42',
    '[a-q]([b-y]|[b-y][c-x]){20}x' => 'literal 21..41 head min=22',
    '[a-q](?:[b-y]{20}){30}x' => 'literal 601 head min=602',
    '[a-q](?:(?:[b-y][b-y]|[c-x]){17}[0-9]){20}x' => 'literal 361..701 head min=362',
    '[a-q](?:bc){0,20}x' => 'literal 1..41 head min=2',
    '[a-q](?:a?b?){20}x' => 'literal 1..41 head min=2',
    '[a-q](?:a(?!bcd)){20}x' => 'literal 21 head min=22',
    '([a-q])(?:\1[b-y]){20}x' => 'literal 21.. head min=22',
    '[a-q](?:[b-y]{20,30}){2,3}\z' => 'literals 0 min=41 end=91',
    '\s+\d' => 'literals 0 set_literals min=2',
    '\s+(?:foo|bar)' => 'literals 0 set_literals min=4',
    '\s*\d' => 'literals 0 min=1',
    '[a-z]+\d' => 'literals 0 min=2',
    '.{0,2}(Tom|Sawyer)' => 'literals 0..8 head min=3',
    '([A-Za-z]awyer|[A-Za-z]inn)\s' => 'literals 1 head min=5',
  }.freeze
  FLAGS = %i[head line_head next_line once once_from_line loop_before_needle head_by_units set_literals].freeze

  # The formats of `pack` for the units of the schemes of 16 and 32-bit units.
  UNITS = {
    Naraku::Encoding::UTF_16LE => 'v*', Naraku::Encoding::UTF_16BE => 'n*', Naraku::Encoding::WTF_16LE => 'v*',
    Naraku::Encoding::WTF_16BE => 'n*', Naraku::Encoding::UTF_32LE => 'V*', Naraku::Encoding::UTF_32BE => 'N*'
  }.freeze

  # The units of the strings: a non-ASCII character whose byte is that of a
  # comma or a space, surrogates alone and in a pair, and NUL.
  UNIT_STRINGS = [
    [0x61, 0x2C, 0x20, 0x120, 0x63, 0x20, 0x20, 0x2C00, 0x64, 0x2C, 0xD83D, 0xDE00, 0x31, 0x32, 0x20],
    [0x20, 0xD800, 0x61, 0xDC00, 0x20, 0xDC00, 0xD800, 0x62, 0x2C],
    [0x00, 0x62, 0x20, 0x00, 0x2000, 0x20],
  ].freeze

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
    # `ſ`, `ﬆ`, `ß` and `ẞ` fold to the beginnings of the case foldings.
    [UTF_8, '(?i)needle', ['a NeEdLe', 'needl NEEDLE']],
    [UTF_8, '(?i)straße', ['STRASSE', 'ﬆrasse', 'ſtraße', 'a STRAẞE']],
    [UTF_8, '(?i)ss', %w[ß ẞ ſs aSſ]],
    # `K` (U+212A) folds to `k`, in three bytes.
    [UTF_8, '(?i)fork', ['FORK', "for\u212A", 'a forK']],
    [UTF_8, "(?i)\u00E9", ["\u00C9 \u00E9", "\xC3"]],
    [UTF_8, "(?i)\u043B\u043E\u043A", ["\u041B\u041E\u041A \u043B\u043E\u043A", "\u041B\u043E\u043A"]],
    # `Ј` has the bytes of `Ш` and `ш` in turn, and `ᲂ` (U+1C82) folds to `о`.
    [UTF_8, "(?i)\u0448\u0435\u0440\u043B\u043E\u043A",
     ["\u0428\u0415\u0420\u041B\u041E\u041A", "\u0408\u0435\u0440\u043B\u043E\u043A \u0448\u0435\u0440\u043B\u1C82\u043A",
      "#{'-' * 20}\u0448\u0415\u0440\u041B\u043E\u043A"]],
    [Naraku::Encoding::ASCII_8BIT, '(?i)sherlock holmes', ['a SHERLOCK holmes', "Sherlock Holme#{'-' * 20}sherLOCK HOLMES"]],
    # `ᲁ` (U+1C81) folds to `д`, in three bytes.
    [UTF_8, "(?i)\u0434\u0436\u043E\u043D|\u0438\u0440\u0435\u043D",
     ["\u1C81\u0436\u043E\u043D", "\u0414\u0416\u041E\u041D \u0418\u0440\u0435\u043D", "#{'-' * 30}\u0438\u0420\u0435\u041D"]],
    [UTF_8, '(?i)sher[a-z]+|hol[a-z]+', ['SHERlock Holmes', "#{'-' * 20}hOLm", 'sher hol', "\u017Fher"]],
    [UTF_8, '(?i)ss|kk', ['ß', "a \u1E9E", "K\u212A", 'ſS', "#{'-' * 20}Kk"]],
    [UTF_8, '[Nn]eedle', ['a Needle', 'nNeedle']],
    [UTF_8, 'a[bc]d', ['abd acd', 'aad']],
    [UTF_8, '\d{4}-\d\d-\d\d', ['on 2026-12-10', 'ab-cd-ef 1234-5x-67 1234-56-78', "#{'-' * 20}2026-12-10", '12-34-56']],
    [UTF_8, '\d{4}-\d\d-\d\d', ["#{'1-' * 7}2026-12-10", "#{'1-' * 7}x2026-12-10", "#{'1-' * 8}2026-12-10", '1-2' * 9]],
    [UTF_8, '(\d{4})-(\d\d)-(\d\d)', [
      '2026-xx-19 2026-12-19 2026-12-20',
      '-----2026-xx-19 2026-12-19',
      '----------------------2026-12-19',
      'released on 2026-xx-19 at noon',
    ]],
    [UTF_8, '\d\d:\d\d', ['at 12:34', 'a:b 1:23 12:3x 98:76', "#{':' * 30}11:22", '1:2']],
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
    [UTF_8, '(?m)^(.*)foo', %W[ab\nfoo a\nb\nfo foo\nfoo x\n\n\nfoo]],
    [UTF_8, '(.*)x\1', %W[abxab ab\nbxb axbx]],
    [UTF_8, '.*a|.*b', %W[xa\nb \nb]],
    [UTF_8, '\b.*foo', ['a foo', '!foo']],
    [UTF_8, 'abc\z', %W[abcabc abc abc\n ab]],
    [UTF_8, 'abc\Z', %W[abc\n abc abcabc\n abc\n\n]],
    [UTF_8, 'a(?:b|cd)\Z', %W[acd\n ab xab\n acdab]],
    [UTF_8, 'あ\Z', ["あ\n", "\xE3\x81\x82", "\x82\n"]],
    [UTF_8, '^foo', %W[foo\nfoo afoo\n a\nfoo foo\n]],
    [UTF_8, '[a-q][^u-z]{23}x', ["a#{'b' * 23}x", "a#{'あ' * 23}x", "a#{'b' * 22}x", "#{'-' * 30}a#{'b' * 22}xx", "a#{'u' * 23}x"]],
    [UTF_8, '[a-q][b-y]{20,30}x', ["a#{'b' * 19}x", "a#{'b' * 20}x", "a#{'z' * 30}x", "#{'-' * 5}a#{'b' * 31}x"]],
    [UTF_8, '[a-q](?:(?:[b-y][b-y]|[c-x]){17}[0-9]){3}x',
     ["a#{"#{'c' * 17}0" * 3}x", "a#{"#{'bb' * 17}0" * 3}x", "a#{"#{'c' * 17}0" * 2}x"]],
    [UTF_8, '[a-q](?:bc){0,20}x', ['ax', "a#{'bc' * 20}x", "a#{'bc' * 21}x"]],
    [UTF_8, '([a-q])(?:\1[b-y]){20}x', ["a#{'ab' * 20}x", "a#{'ab' * 19}x", "-a#{'ab' * 20}x"]],
    [UTF_8, '[a-q](?:[b-y]{20,30}){2,3}\z', ["a#{'b' * 90}", "a#{'b' * 39}", "-a#{'b' * 91}\n", "a#{'b' * 50}x"]],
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
    [Naraku::Encoding::UTF_16LE, "b\x00", ["\x00\xD8b\x00", "\x00\xDCb\x00", "\x00\xD8\x00\xD8b\xDCb\x00", "#{'xb' * 20}b\x00"]],
    [Naraku::Encoding::UTF_16BE, "\x00b", ["\xD8\x3D\xDE\x00\x00b", "\x01b\x00b", "\xD8\x00b\x00\x00b", "#{'bx' * 20}\x00b"]],
    [Naraku::Encoding::UTF_32LE, "b\x00\x00\x00", ["\x00b\x00\x00\x00b\x00\x00\x00", "bb\x00\x00\x00\x00\x00\x00"]],
    # Strings longer than the blocks of the searches of the bytes (16 bytes).
    [UTF_8, 'needle', ["#{'x' * 40}needle", "#{'needl' * 8}e needle", "#{'n' * 17}eedle#{'e' * 20}needle"]],
    [UTF_8, 'needle', ["#{'dl' * 7}needle", "#{'dl' * 7}xneedle", "#{'dl' * 8}needle", 'ldl' * 9]],
    [UTF_8, 'example', ["#{'e' * 30}xample example", 'ex' * 20]],
    [UTF_8, '[ab]\w*foo', ["#{'-' * 33}a#{'x' * 20}foo", "#{'-' * 40}b-foo afoo", '.' * 50]],
    [UTF_8, '[abc]\w*foo', ["#{'-' * 33}c#{'x' * 20}foo", "#{'-' * 40}b-foo afoo"]],
    [Naraku::Encoding::SHIFT_JIS, '[ab]\w*foo', ["#{"\x82a" * 20}afoo", "#{"\x82b" * 10}foo"]],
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
    [UTF_8, '\s+\d', [
      "#{'x' * 14} 1", "#{'x' * 15} 2", "#{'x' * 16} 3",
      "#{'x' * 38} 1 2", "#{'x' * 39} 2 3", "#{'x' * 40} 3 4",
      "#{'x' * 70}\t7", "#{'x' * 71} 8", "#{'x' * 72} ",
      "#{'x' * 38}  x#{'x' * 29} 9", "#{'x' * 38}  5"
    ]],
    [UTF_8, '\s+\d', ["#{'ab ' * 10}  1", "a \t\n7 x", ' x1 2', ' ' * 20, "1 \u3000 2", "\t9"]],
    [UTF_8, '[ab]...', ["#{'-' * 20}b-c-a", "xxab\x80a..", 'ab', "\xE3\x81a..."]],
    [UTF_8, 'a|b|c', ["#{'-' * 20}c", "\x80b", '']],
    [UTF_8, '[abcd]...', ["#{'-' * 20}d-c-a", "xxab\x80a..", 'abc']],
    # A loop of characters of one byte right before the needle.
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
    # Literals after operations of many bytes.
    [UTF_8, '.{0,2}(Tom|Sawyer)', ['xxxTom', "\nTom ab Sawyer", 'あTom', "\x80\x80Sawyer", 'To Sawye']],
    [UTF_8, '([A-Za-z]awyer|[A-Za-z]inn)\s', ['Sawyer Finn ', "awyer inn Xinn\n", "\xE3inn "]],
    [UTF_8, '.{1,2}(あい|うえ)', ['xあい', 'あいうえ', "\xE3うえ", 'うえ']],
  ].freeze

  # A search by the DFA reads back from the needle, or from the end of the
  # string, for where a match may begin.
  READ_BACK_CASES = [
    [UTF_8, '\w+\s+Holmes', ['Mr. Holmes and Sherlock Holmes', 'Sherlock-Holmes a  Holmes', 'Holmes Holmes Holmes',
                             "x\nHolmes", "\x80 Holmes", "ab\xE3\x81 Holmes", 'é Holmes', "#{'ab ' * 30}Holmes"]],
    [UTF_8, '\w+\s+Holmes\s+\w+', ['Sherlock Holmes was', 'a Holmes. b Holmes c', 'Holmes Holmes Holmes']],
    [UTF_8, '\b\w+\s+Holmes\s+\w+\b', ['Sherlock Holmes was', 'aHolmes Holmes x', '-a Holmes b-', 'あ Holmes い']],
    [UTF_8, '(?:a.L..|b)L', %w[abLxxL xbLabLxxL abLxL bLbL]],
    [UTF_8, '(?:a.L..|b)L\w*', %w[abLxxLy xbLabLxxL]],
    [UTF_8, '(.*?,){3}z', ['a,b,c,z', "a,b,\nc,d,e,z", ',,,,z', ",,z\n,,,z", 'z,,,z']],
    [UTF_8, 'a\w*bc', ['abcbc a-bc axbc', 'bcbc abc', 'a-bc']],
    [UTF_8, '[a-z]+ing\b', ['sing a song of singing', 'ing ringing-ing', "\xE3ing ping"]],
    [UTF_8, '(?<=a)\w+X', ['abX bX aX', 'baaXX']],
    [UTF_8, '\w+(?=X)Xy', ['abXy Xy aXXy']],
    [UTF_8, '[ -~]*ABC\z', ["xABC\nab ABC", "ABC\n", 'ABCABC', "a\nABC", "\x80ABC"]],
    [UTF_8, '(?:a|b\w*)\z', ["a\nb", 'xb', 'ba', '']],
    [UTF_8, '\w+\s+Holmes', ["#{'word ' * 300}Holmes", 'Holmes ' * 200, '-Holmes' * 200, "#{'a' * 2000} Holmes"]],
    [UTF_8, '[ -~]*ABC\z', ["#{'x' * 2000}ABC", "#{"a\n" * 500}ABC", "#{'ABC' * 500}x"]],
    [UTF_8, '(.*?,){13}z', ["#{'a,' * 500}z", "#{"a,z\n" * 300}#{',' * 13}z"]],
    [UTF_8, '(?u)\w+\s+ホームズ', ["#{'слово ' * 50}ホームズ", "#{'漢字 ' * 60}ホームズ", "#{'é' * 300} ホームズ",
                                   "#{"\xE3\x81" * 40}a ホームズ", "#{'😀a ' * 40}ホームズ", "#{'a' * 100}\xF0\x9F\x98 ホームズ"]],
  ].freeze

  # `l` and `d` are the rarest bytes of `needle`.
  LONG_CASES = [
    [UTF_8, 'needle', [
      "#{"#{'x' * 999}l" * 20}needle",
      "#{'l-' * 10_000}needle#{'ld' * 5000}needle",
      "#{"#{'x' * 999}l" * 20}#{'ld-l' * 5000}needle",
      "#{'ld' * 300}#{'-' * 20_000}needle#{'x' * 30}needle",
      "needle#{'l' * 20_000}needle",
    ]],
    [UTF_8, '[ab]...', ["#{'-' * 20_000}a---", 'ab-' * 5000]],
    [UTF_8, "(?i)\u0448\u0435\u0440\u043B\u043E\u043A", ["#{'\u0448\u0435\u0440' * 5000}\u0428\u0415\u0420\u041B\u041E\u041A"]],
    [UTF_8, '(?i)sherlock|holmes', ["#{'sher-' * 5000}HOLMES", "#{'-' * 20_000}SherLock"]],
    [UTF_8, '[abcd]...', ["#{'-' * 20_000}d---", 'cd-' * 5000]],
    [UTF_8, '\d{4}-\d\d-\d\d', ["#{'x' * 20_000}2026-12-10", "#{'1-2-' * 5000}1234-56-78", '12-34-5' * 3000]],
  ].freeze

  def test_prefilters
    PREFILTERS.each do |pattern, prefilter|
      assert_equal prefilter, describe(pattern, UTF_8), "the prefilter of /#{pattern}/"
    end
    assert_equal 'none', describe('needle', UTF_8, optimize: false)
  end

  def test_searches
    [*CASES, *READ_BACK_CASES].each do |enc, pattern, strings|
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

  def test_searches_by_the_dfa_reading_back
    READ_BACK_CASES.each do |enc, pattern, strings|
      vm = new_regexp(pattern.b, enc)
      vm.engine = :backtrack
      dfa = new_regexp(pattern.b, enc)
      strings.each do |string|
        bytes = string.b
        [vm, dfa].each { it.program_for(bytes, enc).upgrade }
        [0, 1, 2, bytes.bytesize / 2, bytes.bytesize].uniq.select { it <= bytes.bytesize }.each do |start|
          expected, actual = [vm, dfa].map { it.search(bytes, enc, start)&.to_a }
          assert_equal [expected], [actual], "/#{pattern}/ =~ #{bytes.inspect[0, 80]} at #{start} (#{enc.name})"
        end
        expected, actual = [vm, dfa].map { it.matches(bytes, enc).map(&:to_a) }
        assert_equal expected, actual, "the matches of /#{pattern}/ in #{bytes.inspect[0, 80]} (#{enc.name})"
      end
    end
  end

  # After `^.*` that reads the newline too, a try that fails at the head of a line has read each later line already, so
  # the matching stops there; a try at a position that does not begin a line fails by `^` alone and says nothing.
  def test_dot_star_after_line_head_stops_after_a_failed_line
    lines = "foo bar\n" * 4000
    strings = ["abc\nzzz", "abc\nxzzz", "ab\ncd\nzzz", "ab\ncd\nzz", "x\n", 'zzz', "\nzzz", "a\n\n\nzzz", lines, "#{lines}zzz"]
    %w[^.*zzz ^(.*)zzz ^.*zzz$].each do |pattern|
      regexp = new_regexp(pattern.b, UTF_8, dot_allows_newline: true)
      strings.each do |string|
        bytes = string.b
        starts = bytes.bytesize > 100 ? [0, 1, bytes.bytesize - 5] : (0..bytes.bytesize).to_a
        starts.each do |start|
          regexp.engine = :backtrack
          want = regexp.search(bytes, UTF_8, start)&.to_a
          %i[auto pike dfa].each do |engine|
            regexp.engine = engine
            assert_equal [want], [regexp.search(bytes, UTF_8, start)&.to_a], "/#{pattern}/ at #{start} in #{bytes.inspect[0, 40]} (#{engine})"
          end
        end
      end
    end
  end

  # A match at the position the prefilter lets through first is found from
  # there; a search where none is there goes on as before.
  def test_matches_at_the_first_positions
    { ['\w+', 'ab cd-e'] => [[0, 2], [3, 5], [6, 7]],
      ['\d{2}-\d', 'x12-3 45-67'] => [[1, 5], [6, 10]],
      ['a.*z|b', 'ab ab'] => [[1, 2], [4, 5]],
      ['a.*z|b', 'b ab az'] => [[0, 1], [2, 7]],
      ['(?:ab|a)c|b', 'abd ac'] => [[1, 2], [4, 6]] }.each do |(pattern, string), expected|
      regexp = new_regexp(pattern.b, UTF_8)
      assert_equal expected, regexp.matches(string.b, UTF_8).map(&:range), "/#{pattern}/ in #{string.inspect}"
    end
  end

  def test_searches_by_units
    assert_equal 'none head_by_units min=2', describe('\\w+'.encode('UTF-16LE'), Naraku::Encoding::UTF_16LE)
    UNITS.each do |enc, format|
      assert_includes describe('[^ ,]+'.unpack('C*').pack(format), enc), 'head_by_units', enc.name
      ['[a-z\\x{120}\\x{2C00}]+', '[a-z]+', '[^ ,]+', '\\d+|\\x{1F600}', '\\x{0}b', '\\x{2000}|\\x{0}\\x{0}'].each do |pattern|
        regexps = [true, false].map { new_regexp(pattern.unpack('C*').pack(format), enc, optimize: it) }
        UNIT_STRINGS.each do |units|
          units = units.map { it == 0xD83D ? 0x1F600 : it }.reject { it == 0xDE00 } if format.start_with?('V', 'N')
          bytes = units.pack(format).b
          boundaries(units, format.start_with?('v', 'n') ? 2 : 4).each do |start|
            expected, actual = regexps.map { it.search(bytes, enc, start)&.to_a }
            assert_equal [expected], [actual], "/#{pattern}/ =~ #{bytes.inspect} at #{start} (#{enc.name})"
          end
        end
        bytes = [*[0x20] * 5000, 0x2C00, 0x61].pack(format).b
        expected, actual = regexps.map { it.matches(bytes, enc).map(&:to_a) }
        assert_equal expected, actual, "the matches of /#{pattern}/ in #{format} (#{enc.name})"
      end
    end
  end

  # A string of a class is cut by bytes in the trie, into parts shorter than a unit.
  def test_searches_strings_of_classes_by_units
    cases = {
      '(*string_escapes)(*class_sets)[\\x{2615}\\q{\\x{2623}y|#x|\\x{2624}}]' => [[0x23, 0x78], [0x2623, 0x79], [0x61, 0x23, 0x78]],
      '(*string_escapes)(*class_sets)\\p{RGI_Emoji}' => [[0x23, 0xFE0F, 0x20E3], [0x61, 0x38, 0xFE0F, 0x20E3], [0x31, 0xFE0F, 0x20E3]],
    }
    UNITS.each do |enc, format|
      cases.each do |pattern, strings|
        regexps = [{ optimize: false }, {}, { fast_compile: true }].map do |options|
          new_regexp(pattern.unpack('C*').pack(format), enc, **options)
        end
        strings.each do |units|
          bytes = units.pack(format).b
          expected, *actuals = regexps.map { it.matches(bytes, enc).map(&:to_a) }
          refute_empty expected, "the matches of /#{pattern}/ in #{bytes.inspect} (#{enc.name})"
          actuals.each { assert_equal expected, it, "the matches of /#{pattern}/ in #{bytes.inspect} (#{enc.name})" }
        end
      end
    end
  end

  # The emoji below U+FF are the keycaps of `#`, `*` and the digits, `©` and `®`.
  def test_heads_by_units_of_strings_of_classes
    heads = [0x23, 0x2A, *0x30..0x39, 0xA9, 0xAE, 0xFF]
    UNITS.each do |enc, format|
      next if enc.name.start_with?('WTF')

      pattern = '(*string_escapes)(*class_sets)\\p{RGI_Emoji}'.unpack('C*').pack(format).b
      [{}, { fast_compile: true }].each do |options|
        args = lower_tree(pattern, Naraku.parse(pattern, enc), enc, **options)
        assert_includes describe_args(args), 'head_by_units', "#{enc.name} #{options}"
        assert_equal heads, head_units(args), "#{enc.name} #{options}"
      end
    end
  end

  def test_searches_by_units_from_0x80
    heads = { '[\\x{C0}-\\x{D6}]+' => [*0xC0..0xD6], '\\x{FE}|\\x{FF}|\\x{100}' => [0xFE, 0xFF], '[\\x{0}\\x{A0}]' => [0x00, 0xA0, 0xFF] }
    UNITS.each do |enc, format|
      size = format.start_with?('v', 'n') ? 2 : 4
      heads.each do |pattern, units|
        [{}, { fast_compile: true }].each do |options|
          bytes = pattern.unpack('C*').pack(format).b
          assert_equal units, head_units(lower_tree(bytes, Naraku.parse(bytes, enc), enc, **options)), "/#{pattern}/ (#{enc.name}) #{options}"
        end
      end
      {
        ['[\\x{C0}-\\x{D6}]+', [0x80, 0xBF, 0xC0, 0xD7, 0x1C0, 0xC000, 0xFE, 0xD6, 0xFF, 0xC5, 0xC6, 0x20]] => [[2, 3], [7, 8], [9, 11]],
        ['\\x{FE}|\\x{FF}|\\x{100}', [0xFD, 0x1FE, 0xFE00, 0xFE, 0x200, 0x100]] => [[3, 4], [5, 6]],
        # In WTF-16, a surrogate alone is a character.
        ['[\\x{0}\\x{A0}]', [0x80, 0xDC00, 0x1A0, 0xA0, 0xA1]] => enc.name.start_with?('WTF') ? [[3, 4]] : [[1, 2], [3, 4]],
      }.each do |(pattern, units), expected|
        bytes = units.pack(format).b
        [{ optimize: false }, {}, { fast_compile: true }].each do |options|
          regexp = new_regexp(pattern.unpack('C*').pack(format), enc, **options)
          assert_equal expected.map { |first, last| [first * size, last * size] }, regexp.matches(bytes, enc).map(&:range),
                       "/#{pattern}/ in #{bytes.inspect} (#{enc.name}) #{options}"
        end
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

  # The most bytes that a match reads from where it begins.
  def test_reaches
    { 'abc' => 3, 'a.c' => 6, '\d{4}-\d\d-\d\d' => 10, '(?i)ss' => 4, 'ab|cde' => 3, '(?<=ab)c' => 1 }.each do |pattern, reach|
      assert_equal reach, reach_of(pattern), "the reach of /#{pattern}/"
    end
    assert_equal Naraku::Compiler::Runtime::PREFILTER_NO_BOUND, reach_of('a\w*')
  end

  def test_rarest_bytes_of_the_long_cases
    assert_equal %w[l d], rarest_bytes('needle')
  end

  def test_rarest_sets
    { '\d{4}-\d\d-\d\d' => [4, 7], '\d{2}-\d' => [2, 2], 'a[bc]d' => [1, 2], '(?i)needle' => [4, 3] }.each do |pattern, offsets|
      assert_equal [Naraku::Compiler::Runtime::PREFILTER_SETS, *offsets], sets_offsets(pattern), "/#{pattern}/"
    end
  end

  def test_literals_of_sets
    {
      '(?i)ss' => %W[ss sS Ss SS s\u017F S\u017F \u017Fs \u017FS \u017F\u017F \u00DF \u1E9E \u{1DF95}],
      '(?i)k|xy' => %W[k K \u212A xy xY Xy XY],
      "(?i)\u0434" => %W[\u0434 \u0414 \u1C81],
      "(?i)\u0448|xy" => %W[\u0448 \u0428 \u0408 \u0468 xy xY Xy XY],
    }.each do |pattern, strings|
      assert_equal strings.map(&:b).sort, strings_of_set_literals(pattern), "/#{pattern}/"
    end
  end

  def test_needle_of_a_long_literal
    max = Naraku::Compiler::Prefilter::Rows::MAX_ROW_LEN
    literal = Array.new(4 * max) { |i| (97 + ((i * 7) % 26)).chr }.join
    assert_equal [Naraku::Compiler::Runtime::PREFILTER_LITERAL, literal[0, max]], needle(literal)
    regexps = [true, false].map { new_regexp(literal.b, UTF_8, optimize: it) }
    beginning = literal[0, max + 10]
    ["#{'-' * 1000}#{literal}", "#{beginning}-#{beginning}#{literal}x", "#{beginning * 3}#{literal[0..-2]}",
     literal * 3].each do |string|
      expected, actual = regexps.map { it.matches(string.b, UTF_8).map(&:to_a) }
      assert_equal expected, actual, "the matches in #{string.bytesize} bytes"
    end
  end

  def test_literals_without_repeats_and_longer_ones
    expected = [Naraku::Compiler::Runtime::PREFILTER_LITERALS, "\x02ab\x03pqr\x02xy"]
    assert_equal expected, needle('xyz|abc|pqr|ab|xy|ab|abd|xy')
    assert_equal expected, needle('ab|pqr|xyz|xy|abc')
  end

  def test_rows_of_chains_of_negative_lookaheads
    max = Naraku::Compiler::Prefilter::Rows::MAX_ROW_LEN
    n = 2 * max
    pattern = '(?!ab)a' * n
    assert_equal [Naraku::Compiler::Runtime::PREFILTER_LITERAL, 'a' * max], needle(pattern)
    regexp = new_regexp(pattern.b, UTF_8)
    assert_equal [[1, n + 1]], regexp.search("b#{'a' * (n + 1)}".b, UTF_8).to_a
    assert_nil regexp.search("#{'a' * n}b".b, UTF_8)
    regexp = new_regexp(('(?!ab).' * 2000).b, UTF_8)
    assert_equal [[0, 2000]], regexp.search("#{'a' * 2001}b".b, UTF_8).to_a
    assert_equal [[1, 2001]], regexp.search("a#{'b' * 2000}".b, UTF_8).to_a
  end

  private

  def needle(pattern)
    args = lower_tree(pattern.b, Naraku.parse(pattern.b, UTF_8), UTF_8)
    [args[-2][0], args[1][args[-2][1]]]
  end

  def strings_of_set_literals(pattern)
    args = lower_tree(pattern.b, Naraku.parse(pattern.b, UTF_8), UTF_8)
    kind, str, _, _, _, _, flags = args[-2]
    assert_equal Naraku::Compiler::Runtime::PREFILTER_LITERALS, kind
    assert flags.anybits?(Naraku::Compiler::Runtime::PREFILTER_SET_LITERALS)
    bytes = args[1][str].bytes
    strings = []
    until bytes.empty?
      n = bytes.shift
      sets = bytes.shift(32 * n).each_slice(32).map { |set| (0..255).select { set[it / 8][it % 8] == 1 } }
      strings.concat(sets.first.product(*sets.drop(1)).map { it.pack('C*') })
    end
    strings.sort
  end

  def reach_of(pattern)
    lower_tree(pattern.b, Naraku.parse(pattern.b, UTF_8), UTF_8)[-2][10]
  end

  def rarest_bytes(pattern)
    args = lower_tree(pattern.b, Naraku.parse(pattern.b, UTF_8), UTF_8)
    _, str, offset, offset2 = args[-2]
    [args[1][str][offset], args[1][str][offset2]]
  end

  def sets_offsets(pattern)
    kind, _, offset, offset2 = lower_tree(pattern.b, Naraku.parse(pattern.b, UTF_8), UTF_8)[-2]
    [kind, offset, offset2]
  end

  def boundaries(units, size)
    starts = []
    k = 0
    while k < units.size
      starts << (k * size)
      pair = size == 2 && units[k].between?(0xD800, 0xDBFF) && units[k + 1]&.between?(0xDC00, 0xDFFF)
      k += pair ? 2 : 1
    end
    starts << (units.size * size)
  end

  def describe(pattern, enc, optimize: true) = describe_args(lower_tree(pattern.b, Naraku.parse(pattern.b, enc), enc, optimize:))

  def describe_args(args)
    kind, _, _, _, min, max, flags, _, min_len, max_to_end = args[-2]
    words = [constant_name(kind) { !FLAGS.include?(it.to_s.delete_prefix('PREFILTER_').downcase.to_sym) }]
    words << distances(min, max) if %w[literal sets literals].include?(words[0])
    words.concat(FLAGS.select { flags.anybits?(Naraku::Compiler::Runtime.const_get("PREFILTER_#{it.upcase}")) })
    words << "min=#{min_len}" if min_len.positive?
    words << "end=#{max_to_end}" unless max_to_end == Naraku::Compiler::Runtime::PREFILTER_NO_BOUND
    words.join(' ')
  end

  def head_units(args)
    table = args[1][args[-2][7]]
    (0..0xFF).select { table.getbyte(it).positive? }
  end

  def constant_name(value)
    name = Naraku::Compiler::Runtime.constants.find do |c|
      c.start_with?('PREFILTER_') && c != :PREFILTER_NO_BOUND && Naraku::Compiler::Runtime.const_get(c) == value && yield(c)
    end
    name.to_s.delete_prefix('PREFILTER_').downcase
  end

  def distances(min, max)
    return min.to_s if min == max
    return "#{min}.." if max == Naraku::Compiler::Runtime::PREFILTER_NO_BOUND

    "#{min}..#{max}"
  end
end

NarakuImplementations.test_classes(EnginePrefilterTest)
