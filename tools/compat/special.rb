# frozen_string_literal: true

# Special: MacJapanese (from Apple's JAPANESE.TXT), Emacs-Mule (and its replicas).
# The charsets, quirks and alignments of this family (see tools/compat_rules.rb
# for define_charset, quirk, quirk_charsets and alignment).
module CompatRules
  module_function

  # ---------------------------------------------------------------------------
  # MacJapanese
  # ---------------------------------------------------------------------------

  # Reads Apple's JAPANESE.TXT: `[code, [code points]]` (one or a sequence,
  # written `0xNNNN+0xNNNN`).
  def read_apple_mapping(file)
    File.foreach(File.join(MAPPINGS_DIR, file)).filter_map do |line|
      next if line.start_with?('#')

      code, unicode = line.split("\t")
      next unless unicode&.start_with?('0x')

      [code.hex, unicode.split('+').map(&:hex)]
    end
  end

  # MacJapanese (a replica of Shift_JIS in Ruby; sources-for-encodings-without-converters): Apple's
  # JAPANESE.TXT (Mac OS Japanese, the standard variant). Its compat charset
  # is the one of Shift_JIS (`src/family_special.c`).
  # - 0x00..0x7F are ASCII (sources-for-encodings-without-converters), not the
  #   YEN SIGN of the table at 0x5C.
  # - The single bytes 0x80, 0xA0 and 0xFD..0xFF of the table are not
  #   characters of the Shift_JIS scheme (as Ruby's MacJapanese), so they are
  #   not entries.
  # - 55 codes map to a sequence (56 in the table, with the single byte 0xFF):
  #   52 with Apple's transcoding hints (U+F860..U+F87F; e.g. 0x85AB "XIII" is
  #   U+F862 X I I I), and 3 with COMBINING ENCLOSING CIRCLE. The properties are those of the base
  #   character, and the case is the one of the sequence
  #   (unmappable-codes-by-reason; tools/gen_consistent_charset.rb).
  # - The user-defined area 0xF040..0xFCFC maps to U+E000..U+E98B in order, as
  #   the header of the table states (mac-japanese-user-defined-area-to-private-use).
  define_charset('mac_japanese') do |name|
    unicode = (0x00..0x7F).to_h { [it, it] }
    sequences = {}
    valid = SHIFT_JIS_DOUBLE_CODES.to_set
    read_apple_mapping('JAPANESE.TXT').each do |code, us|
      next if code < 0x80
      next unless code.between?(0xA1, 0xDF) || valid.include?(code)

      us.size == 1 ? unicode[code] = us[0] : sequences[code] = us
    end
    # mac-japanese-user-defined-area-to-private-use
    [*0xF0..0xFC].product([*0x40..0x7E, *0x80..0xFC]).each_with_index do |(lead, trail), index|
      code = (lead << 8) | trail
      raise format('JAPANESE.TXT maps the user-defined code %X', code) if unicode.key?(code) || sequences.key?(code)

      unicode[code] = 0xE000 + index
    end
    align(name, unicode, sequences)
    codes = [*0x00..0x7F, *0xA1..0xDF, *SHIFT_JIS_DOUBLE_CODES]
    Charset.new(name:, encoding: 'MacJapanese', codes:, unicode:, place: {}, sequences:)
  end

  # ---------------------------------------------------------------------------
  # Emacs-Mule and its replicas
  # ---------------------------------------------------------------------------

  # The bytes of a character set in Emacs-Mule (A0..FF).
  EMACS_MULE_BYTES = (0xA0..0xFF).to_a.freeze

  # The ids of the private character sets of one dimension (after 9A or 9B)
  # and of two dimensions (after 9C or 9D), as Emacs reads them (src/scheme.c,
  # emacs-mule-private-leading-codes).
  EMACS_MULE_PRIVATE_IDS = { 1 => 0xA0..0xEF, 2 => 0xF0..0xFE }.freeze

  # Every valid code of the Emacs-Mule scheme (src/scheme.c): ASCII, a leading
  # code 81..8F and one byte, 90..99 and two bytes, 9A..9B with a character set
  # A0..EF and one byte, 9C..9D with F0..FE and two bytes (385,568 codes).
  def emacs_mule_codes
    @emacs_mule_codes ||= begin
      two = EMACS_MULE_BYTES.product(EMACS_MULE_BYTES).map { |a, b| (a << 8) | b }
      codes = [*0x00..0x7F]
      (0x81..0x8F).each { |lead| EMACS_MULE_BYTES.each { codes << ((lead << 8) | it) } }
      (0x90..0x99).each { |lead| two.each { codes << ((lead << 16) | it) } }
      [0x9A, 0x9B].each do |lead|
        EMACS_MULE_PRIVATE_IDS[1].each { |id| EMACS_MULE_BYTES.each { codes << ((lead << 16) | (id << 8) | it) } }
      end
      [0x9C, 0x9D].each do |lead|
        EMACS_MULE_PRIVATE_IDS[2].each { |id| two.each { codes << ((lead << 24) | (id << 16) | it) } }
      end
      codes.freeze
    end
  end

  # The codes of the character set `id` (an emacs-mule-id) for its code
  # `code` (the bytes 0x21..0x7E of the character set, as Emacs's maps write
  # them): the leading code is the id itself below 0xA0; a private character
  # set is after either leading code of its dimension (9A or 9B, 9C or 9D).
  def emacs_mule_codes_of(id, code)
    if id < 0x90 then [(id << 8) | code | 0x80]
    elsif id < 0xA0 then [(id << 16) | code | 0x8080]
    elsif EMACS_MULE_PRIVATE_IDS[1].cover?(id) then [0x9A, 0x9B].map { (it << 16) | (id << 8) | code | 0x80 }
    else [0x9C, 0x9D].map { (it << 24) | (id << 16) | code | 0x8080 }
    end
  end

  # The slots of Emacs-Mule (naming-charset-component-slot): the codes of each id after each of its
  # leading codes. Emacs-Mule has no converter in Ruby, so encoding takes the
  # leading codes that Emacs writes (EMACS_MULE_LEADING_CODES: 9A before
  # A0..DF, 9B before E0..EF, 9C before F0..F4, 9D before F5..FE), and the
  # smallest id.
  def emacs_mule_slot_list
    ids = [*0x81..0x99, *EMACS_MULE_PRIVATE_IDS[1], *EMACS_MULE_PRIVATE_IDS[2]]
    slots = ids.flat_map do |id|
      one = id < 0x90 || EMACS_MULE_PRIVATE_IDS[1].cover?(id)
      lo = emacs_mule_codes_of(id, one ? 0x20 : 0x2020)
      hi = emacs_mule_codes_of(id, one ? 0x7F : 0x7F7F)
      lo.zip(hi).map do |a, b|
        lead = a >> (one ? 16 : 24)
        name = lead.zero? ? format('emacs-mule-id %X', id) : format('emacs-mule-id %<id>X after %<lead>X', id:, lead:)
        [(lead << 8) | id, name, [a..b]]
      end
    end
    written = ->(id, lead) { lead == { 0xA0..0xDF => 0x9A, 0xE0..0xEF => 0x9B, 0xF0..0xF4 => 0x9C, 0xF5..0xFE => 0x9D }.find { |r, _| r.cover?(id) }&.last }
    sorted = slots.sort_by do |key, _, _|
      id = key & 0xFF
      lead = key >> 8
      [id, id < 0xA0 || written.call(id, lead) ? 0 : 1]
    end
    sorted.map { |_, name, ranges| [name, ranges] }
  end

  # JIS C 6226-1978 (jis-c-6226-1978-by-differences): JIS X 0208 with the
  # changes of its revision of 1983 undone, as the standard describes them (JIS
  # X 0208:1997, annex 2 and its commentary; listed in Ken Lunde, CJKV
  # Information Processing, O'Reilly, 1999, appendix Q, files 78-vs-83-1..3 at
  # https://resources.oreilly.com/examples/9781565922242/tree/master/AppQ):
  # - the 39 symbols of row 2 and the 32 box-drawing characters of row 8, and
  #   row 84 (its 4 kanji of 1983 and 2 of 1990), are not in it;
  # - the 22 pairs of variants exchanged between levels 1 and 2 are at their
  #   positions of 1978;
  # - the 4 kanji that 1983 moved to row 84 are at their positions of 1978.
  JIS_C_6226_1978_ADDED_IN_1983 = [
    *[*26..33, *42..48, *60..74, *82..89, 94].map { [2, it] }, *(1..32).map { [8, it] }, *(1..94).map { [84, it] }
  ].freeze
  JIS_C_6226_1978_EXCHANGED = [
    [[16, 19], [82, 45]], [[18, 9], [82, 84]], [[19, 34], [73, 58]], [[19, 41], [57, 88]], [[19, 86], [67, 62]],
    [[20, 35], [62, 85]], [[20, 50], [75, 61]], [[23, 59], [80, 84]], [[25, 60], [66, 72]], [[28, 41], [73, 2]],
    [[31, 57], [80, 55]], [[33, 8], [76, 45]], [[36, 59], [52, 68]], [[37, 55], [66, 74]], [[37, 78], [59, 77]],
    [[37, 83], [62, 25]], [[38, 86], [77, 78]], [[39, 72], [74, 4]], [[41, 16], [59, 56]], [[43, 89], [48, 54]],
    [[44, 89], [73, 14]], [[47, 22], [68, 38]]
  ].freeze
  JIS_C_6226_1978_MOVED_TO_ROW_84 = { [22, 38] => [84, 1], [43, 74] => [84, 2], [45, 58] => [84, 3], [64, 86] => [84, 4] }.freeze

  # The mapping of JIS C 6226-1978 (JIS code => Unicode) from the one of JIS X
  # 0208 (`jisx0208`, JIS code => Unicode).
  def jis_c6226_of1978(jisx0208)
    jis = ->((row, cell)) { ((row + 0x20) << 8) | (cell + 0x20) }
    result = jisx0208.dup
    JIS_C_6226_1978_EXCHANGED.each do |a, b|
      result[jis.call(a)] = jisx0208.fetch(jis.call(b))
      result[jis.call(b)] = jisx0208.fetch(jis.call(a))
    end
    JIS_C_6226_1978_MOVED_TO_ROW_84.each { |from, to| result[jis.call(from)] = jisx0208.fetch(jis.call(to)) }
    JIS_C_6226_1978_ADDED_IN_1983.each { result.delete(jis.call(it)) }
    result
  end

  # The canonical compositions of the UCD (UnicodeData.txt): the full canonical
  # decomposition (the marks in canonical order) => the character.
  def canonical_compositions
    @canonical_compositions ||= begin
      path = File.join(__dir__, '..', '..', 'data', 'unicode', UNICODE_VERSION, 'ucd', 'UnicodeData.txt')
      decomposition = {}
      @ccc = Hash.new(0)
      File.foreach(path) do |line|
        f = line.split(';')
        u = f[0].hex
        @ccc[u] = f[3].to_i
        decomposition[u] = f[5].split.map(&:hex) unless f[5].empty? || f[5].start_with?('<')
      end
      full = ->(u) { decomposition.key?(u) ? decomposition[u].flat_map { full.call(it) } : [u] }
      decomposition.keys.to_h { [full.call(it), it] }
    end
  end

  # The letter of a mnemonic of VIQR (RFC 1456, Table 2): a base letter and
  # its marks ( breve, ^ circumflex, + horn, ' acute, ` grave, ? hook above,
  # ~ tilde, . dot below; DD and dd are D WITH STROKE).
  VIQR_MARKS = { '(' => 0x306, '^' => 0x302, '+' => 0x31B, "'" => 0x301, '`' => 0x300, '?' => 0x309, '~' => 0x303,
                 '.' => 0x323 }.freeze
  def viqr(mnemonic)
    return { 'DD' => 0x110, 'dd' => 0x111 }[mnemonic] if mnemonic.casecmp?('dd')

    base, *marks = mnemonic.chars
    return base.ord if marks.empty?

    compositions = canonical_compositions
    marks = marks.map { VIQR_MARKS.fetch(it) }.sort_by.with_index { |m, i| [@ccc[m], i] }
    compositions.fetch([base.ord, *marks])
  end

  # VISCII (RFC 1456, Table 1): the letters of its bytes (byte => Unicode),
  # composed from their VIQR mnemonics. The table has 8 columns of 4
  # characters at 7 (0x..7x) and 40 (8x..Fx).
  def viscii
    rows = File.readlines(File.join(MAPPINGS_DIR, 'rfc1456.txt')).grep(/\A\| x[0-9A-F] \|/)
    rows.each_with_object({}) do |row, table|
      low = row[3].hex
      { 7 => 0, 40 => 8 }.each do |start, high|
        8.times do |i|
          mnemonic = row[start + (4 * i), 4].strip
          next unless mnemonic.match?(/\A(?:[A-Za-z][(^+'`?~.]*|DD|dd)\z/) && (high + i >= 8 || mnemonic.size > 1)

          table[((high + i) << 4) | low] = viqr(mnemonic)
        end
      end
    end
  end

  # The character sets that only Emacs defines (chinese-sisheng A0, ipa A1,
  # arabic-digit A4, lao A7, ethiopic F5, tibetan FC), the ones without a
  # source to connect (indian-is13194 E1: IS 13194:1991, whose mapping to
  # Unicode has no public source besides Emacs; the Unicode Standard describes
  # Devanagari as isomorphic with ISCII-1988, whose layout differs), and
  # Emacs's glyphs without Unicode (arabic-1-column A5, arabic-2-column E0,
  # indian-glyph F0, tibetan-1-column F1, indian-2-column FB): their codes are private use
  # characters (Co; emacs-mule-emacs-only-character-sets-private-use), by the code-space of each
  # (mule-conf.el: the bytes of one dimension, and of two dimensions the first
  # and the second byte), after either leading code of their dimension.
  EMACS_MULE_EMACS_ONLY = {
    0xA0 => [33..126], 0xA1 => [32..127], 0xA4 => [34..42], 0xA5 => [33..126], 0xA7 => [33..126],
    0xE0 => [33..126], 0xE1 => [33..126], 0xF0 => [32..127, 32..127], 0xF1 => [33..37, 33..126], 0xF5 => [33..126, 33..126],
    0xFB => [33..126, 33..126], 0xFC => [33..37, 33..126]
  }.freeze

  # The codes of EMACS_MULE_EMACS_ONLY, as ranges.
  def emacs_mule_private_use
    EMACS_MULE_EMACS_ONLY.flat_map do |id, (first, second)|
      if second
        first.flat_map do |b1|
          lo = emacs_mule_codes_of(id, (b1 << 8) | second.begin)
          hi = emacs_mule_codes_of(id, (b1 << 8) | second.end)
          lo.zip(hi).map { |a, b| a..b }
        end
      else
        emacs_mule_codes_of(id, first.begin).zip(emacs_mule_codes_of(id, first.end)).map { |a, b| a..b }
      end
    end
  end

  # The 2004 additions of JIS X 0213 plane 1 (the codes marked `[2004]` in
  # euc-jis-2004-std.txt, in the EUC form).
  def jisx0213_2004_additions
    File.foreach(File.join(MAPPINGS_DIR, 'euc-jis-2004-std.txt')).filter_map do |line|
      line.split.first.hex if !line.start_with?('#') && line.include?('[2004]')
    end
  end

  # The slots of the Emacs-Mule charset (sources-for-encodings-without-converters, naming-charset-component-slot):
  # each id (an emacs-mule-id: a leading code, or the character set byte after
  # a private leading code) holds the charset component that Emacs assigns to
  # it. The assignment is Emacs's `:emacs-mule-id` of each charset in
  # lisp/international/mule-conf.el, and the leading codes of an id are
  # EMACS_MULE_LEADING_CODES and emacs_mule_char in src/coding.c (Emacs 30.2;
  # the same in 31.1). A byte after the leading codes is the code of the
  # character set with 0x80 (`code | 0x80`).
  #
  # Only the character sets with a public source besides Emacs are connected
  # (Emacs's tables are under the GPL). The ones that only Emacs defines, and
  # Emacs's glyphs without Unicode, are Co (`emacs_mule_private_use`).
  #
  # Returns `[unicode, sequences]` of the slots made from the charset
  # components of Naraku today. The other slots are connected when their
  # components exist (the list in tools/compat/mappings/README.md); until
  # then their codes are valid characters without a mapping (Cn).
  def emacs_mule_slots
    unicode = (0x00..0x7F).to_h { [it, it] }
    sequences = {}
    put = ->(id, code, u) { emacs_mule_codes_of(id, code).each { unicode[it] = u } }

    # 0x81: latin-iso8859-1 (id 129), the right-hand part of ISO-8859-1
    # (code-space [32 127], code-offset 160: the bytes A0..FF).
    read_mapping('8859-1.TXT', 2).each { |code, u| put.call(0x81, code & 0x7F, u) if code >= 0xA0 }

    # 0x89: katakana-jisx0201 (id 137), the katakana part of JIS X 0201
    # (code-space [33 126], subset of jisx0201 161..254: the bytes A1..FE).
    # 0x8A: latin-jisx0201 (id 138), the Roman part of JIS X 0201 (code-space
    # [33 126], subset of jisx0201 33..126: 0x5C is YEN SIGN and 0x7E is
    # OVERLINE; these are codes of the slot, not ASCII).
    read_mapping('JIS0201.TXT', 2).each do |code, u|
      if code.between?(0xA1, 0xFE)
        put.call(0x89, code & 0x7F, u)
      elsif code.between?(0x21, 0x7E)
        put.call(0x8A, code, u)
      end
    end

    # 0x92: japanese-jisx0208 (id 146) and 0x94: japanese-jisx0212 (id 148),
    # the charset components of EUC-JP (JIS X 0208 in the JIS flavor with the
    # alignments euc-jp-*, and JIS X 0212). 0x90: japanese-jisx0208-1978 (id
    # 144), JIS C 6226-1978 from the same JIS X 0208 (jis-c-6226-1978-by-differences).
    jisx0208 = {}
    charset('euc_jp').unicode.each do |code, u|
      if code.between?(0xA1A1, 0xFEFE)
        jisx0208[code & 0x7F7F] = u
      elsif code.between?(0x8FA1A1, 0x8FFEFE)
        put.call(0x94, code & 0x7F7F, u)
      end
    end
    jisx0208.each { |code, u| put.call(0x92, code, u) }
    jis_c6226_of1978(jisx0208).each { |code, u| put.call(0x90, code, u) }

    # 0x97: japanese-jisx0213-1 (id 151), JIS X 0213:2000 plane 1, and FE:
    # japanese-jisx0213-2 (id 254), plane 2: the charset component of
    # EUC-JIS-2004 (x0213.org, with the alignments jis-x0213-1-*).
    # emacs-mule-jisx0213-plane-1-2000-edition: the 10 characters added by
    # JIS X 0213:2004 (japanese-jisx0213-a, without an emacs-mule-id) are not
    # in the slot of plane 1.
    x0213 = charset('euc_jis_2004')
    additions = jisx0213_2004_additions.to_set
    { x0213.unicode => unicode, x0213.sequences => sequences }.each do |from, to|
      from.each do |code, u|
        next if additions.include?(code)

        id = if code.between?(0xA1A1, 0xFEFE) then 0x97
             elsif code.between?(0x8FA1A1, 0x8FFEFE) then 0xFE
             end
        emacs_mule_codes_of(id, code & 0x7F7F).each { to[it] = u } if id
      end
    end

    # A2 and A3: vietnamese-viscii-lower (id 162) and -upper (id 163), the
    # small and the capital letters of VISCII (RFC 1456) in two sets of 94
    # (mule-conf.el: "VISCII1.1 lower-case", "upper-case"): a small letter is
    # at its byte of VISCII less 0x80, and its capital at the same code of the
    # upper set (emacs-mule-viscii-lower-upper).
    viscii.each do |byte, u|
      next unless byte >= 0xA0 && [u].pack('U').match?(/\p{Ll}/)

      put.call(0xA2, byte & 0x7F, u)
      put.call(0xA3, byte & 0x7F, [u].pack('U').upcase.ord)
    end

    # F2, F3, F4: mule-unicode-2500-33ff (242), mule-unicode-e000-ffff (243)
    # and mule-unicode-0100-24ff (244), Unicode itself: the character
    # code-offset + index, where the index of the code (b1, b2) (each
    # 0x20..0x7F) is (b1 - 0x20) * 96 + (b2 - 0x20), up to the last character
    # of the range (code-space and max-code).
    { 0xF2 => 0x2500..0x33FF, 0xF3 => 0xE000..0xFFFF, 0xF4 => 0x0100..0x24FF }.each do |id, range|
      range.each do |u|
        index = u - range.begin
        put.call(id, (((index / 96) + 0x20) << 8) | ((index % 96) + 0x20), u)
      end
    end

    [unicode, sequences]
  end

  define_charset('emacs_mule') do |name|
    unicode, sequences = emacs_mule_slots
    align(name, unicode, sequences)
    Charset.new(name:, encoding: 'Emacs-Mule', codes: emacs_mule_codes, unicode:, place: {}, sequences:,
                slots: emacs_mule_slot_list)
  end

  # stateless-ISO-2022-JP (a replica of Emacs-Mule in Ruby): the stateless form
  # of ISO-2022-JP that Ruby's converters use between ISO-2022-JP and EUC-JP
  # (enc/trans/iso2022.trans). Its characters are ASCII, JIS X 0208 (0x92,
  # ESC $ B) and JIS X 0208-1978 (0x90, ESC $ @); the other codes of the
  # scheme are characters of Emacs-Mule (character-of-another-encoding, Cn).
  # stateless-iso-2022-jp-jisx0208-1978-as-jisx0208: Ruby's converter to
  # EUC-JP drops the leading code of both, so the codes after 0x90 are the ones
  # of JIS X 0208 after 0x92 (match-ruby-converters-by-explicit-diffs).
  define_charset('stateless_iso_2022_jp') do |name|
    unicode = (0x00..0x7F).to_h { [it, it] }
    charset('euc_jp').unicode.each do |code, u|
      next unless code.between?(0xA1A1, 0xFEFE)

      unicode[0x920000 | code] = u
      unicode[0x900000 | code] = u
    end
    align(name, unicode)
    # The slots in the order of encoding: Ruby's converters encode JIS X 0208
    # after 0x92 (eucjp_to_stateless_iso2022jp in enc/trans/iso2022.trans).
    slots = [['JIS X 0208 (0x92)', [0x92A0A0..0x92FFFF]], ['JIS X 0208-1978 (0x90)', [0x90A0A0..0x90FFFF]]]
    Charset.new(name:, encoding: 'stateless-ISO-2022-JP', codes: emacs_mule_codes, unicode:, place: {}, slots:)
  end

  # stateless-ISO-2022-JP-KDDI (a replica of stateless-ISO-2022-JP in Ruby):
  # the stateless form of ISO-2022-JP-KDDI (enc/trans/emoji_iso2022_kddi.trans:
  # after 0x92, JIS X 0208 of Microsoft with the NEC special characters and the
  # NEC-selected IBM extensions, and the emoji of KDDI). Its characters are
  # the ones of SJIS-KDDI of the rows 1..94 in the JIS form after 0x92, where:
  # - stateless-iso-2022-jp-kddi-emoji-rows: the rows 85..91 (0x75..0x7B) are the emoji of
  #   KDDI, and not the NEC-selected IBM extensions. KDDI's "EZweb絵文字一覧
  #   【タイプD】" (typeD.pdf; the URL is in tools/compat/mappings/README.md)
  #   gives the JIS code of each emoji for e-mail: the Shift_JIS rows 107..110
  #   of an emoji are the JIS rows 85..88, and 101..103 are 89..91, at the same
  #   cell. The emoji are the ones of SJIS-KDDI (EmojiSources.txt); a code of
  #   these rows without one is KDDI's own (Co).
  # - stateless-iso-2022-jp-jisx0208-1978-as-jisx0208: the codes after 0x90 are the
  #   ones after 0x92 of JIS X 0208 (rows 1..84). Ruby's converter to
  #   UTF8-KDDI does not convert them (missing-in-ruby-converter).
  def kddi_jis_row(sjis_row)
    if sjis_row.between?(107, 110) then sjis_row - 22
    elsif sjis_row.between?(101, 103) then sjis_row - 12
    end
  end

  # The codes of stateless-ISO-2022-JP-KDDI that are KDDI's own emoji without
  # a character (Co): the rows 85..91 after 0x92.
  STATELESS_KDDI_EMOJI_ROWS = [0x92F5A1..0x92FBFE].freeze

  define_charset('stateless_iso_2022_jp_kddi') do |name|
    kddi = charset('sjis_kddi')
    windows_31j = charset('windows_31j')
    to_jis = ->(row, cell) { 0x928080 | ((row + 0x20) << 8) | (cell + 0x20) }
    unicode = (0x00..0x7F).to_h { [it, it] }
    sequences = {}
    unconverted = {}
    { kddi.unicode => unicode, kddi.sequences => sequences }.each do |from, to|
      from.each do |code, u|
        next if code < 0x100

        row, cell = sjis_row_cell(code)
        jis_row = kddi_jis_row(row)
        if jis_row
          # Only the emoji (the other codes of these rows are the user-defined area of Windows-31J).
          to[to_jis.call(jis_row, cell)] = u if to.equal?(sequences) || windows_31j.unicode[code] != u
        elsif row <= 84 || row.between?(92, 94)
          to[to_jis.call(row, cell)] = u
          if row <= 84
            to[to_jis.call(row, cell) & ~0x020000] = u # 0x90
            unconverted[to_jis.call(row, cell) & ~0x020000] = 'missing-in-ruby-converter'
          end
        end
      end
    end
    # The emoji that Ruby's converter misses (as SJIS-KDDI).
    kddi.unconverted.each do |code, reason|
      next if code < 0x100

      row, cell = sjis_row_cell(code)
      jis_row = kddi_jis_row(row)
      unconverted[to_jis.call(jis_row, cell)] = reason if jis_row && reason == 'missing-in-ruby-converter'
    end
    align(name, unicode, sequences)
    slots = [['JIS X 0208 (0x92)', [0x92A0A0..0x92FFFF]], ['JIS X 0208-1978 (0x90)', [0x90A0A0..0x90FFFF]]]
    Charset.new(name:, encoding: 'stateless-ISO-2022-JP-KDDI', codes: emacs_mule_codes, unicode:, place: {}, sequences:,
                unconverted:, slots:)
  end

  quirk(
    id: 'emacs-mule-multibyte-word-graph-print-only',
    charsets: %w[emacs_mule],
    rule: 'Every multibyte character (mapped or not) is `[[:word:]]`, `[[:graph:]]` and `[[:print:]]`, and has no ' \
          'other property. The case folding of regular expressions and the case mapping of strings are only among ' \
          'ASCII. (The same rule as cjk-multibyte-word-graph-print-only.)',
    meaning: 'Onigmo does not know the characters of Emacs-Mule: it decides the POSIX classes of non-ASCII by the ' \
             'byte length only, and has only the ASCII case folding and case mapping. Its replicas ' \
             '(stateless-ISO-2022-JP and stateless-ISO-2022-JP-KDDI) share it.',
    source: 'enc/emacs_mule.c: is_code_ctype returns TRUE for word, graph and print (CTYPE_IS_WORD_GRAPH_PRINT) when ' \
            'code_to_mbclen(code) > 1 and FALSE for the others; mbc_case_fold is onigenc_mbn_mbc_case_fold (ASCII ' \
            'only); case_map is onigenc_ascii_only_case_map. Checked on Ruby 4.0.10 (sampled codes of every ' \
            'leading code, in the workspace).',
    props: lambda { |cs, members, _by_const|
      non_ascii = cs.codes.select { it >= 0x80 }
      members.each_key { members[it] -= non_ascii }
      %w[WORD GRAPH PRINT].each { members[it] |= non_ascii }
      # The case mapping of the build keeps the characters whose Unicode
      # character is ASCII (`ascii_only_case_map`), but the letters of the
      # Roman part of JIS X 0201 (0x8A) map to ASCII letters and are not ASCII
      # codes. Onigmo knows no character of the multibyte codes, so the compat
      # charset forgets their mappings (this lambda runs before the folds and
      # the case mappings are built from `cs.unicode`; the charset is made
      # anew for each build).
      cs.unicode.reject! { |code, _| code >= 0x80 }
    },
    folds: ->(_cs, folds) { folds.select { |fold| fold.code < 0x80 && fold.to.all? { it < 0x80 } } },
    ascii_only_case_map: true
  )

  quirk_charsets('punct-property-is-posix-punct', %w[emacs_mule])
end
