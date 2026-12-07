# frozen_string_literal: true

# Special: MacJapanese, and Emacs-Mule with its replicas.
module CompatRules
  module_function

  # ---------------------------------------------------------------------------
  # MacJapanese
  # ---------------------------------------------------------------------------

  # Reads Apple's JAPANESE.TXT: `[code, [code points]]`.
  def read_apple_mapping(file)
    File.foreach(File.join(MAPPINGS_DIR, file)).filter_map do |line|
      next if line.start_with?('#')

      code, unicode = line.split("\t")
      next unless unicode&.start_with?('0x')

      [code.hex, unicode.split('+').map(&:hex)]
    end
  end

  # MacJapanese is a replica of Shift_JIS in Ruby, without a converter.
  # 0x00..0x7F are ASCII, not the YEN SIGN of the table at 0x5C. The
  # user-defined area maps to the private use area in order, as the header of
  # the table states.
  define_charset('mac_japanese') do |name|
    unicode = (0x00..0x7F).to_h { [it, it] }
    sequences = {}
    valid = SHIFT_JIS_DOUBLE_CODES.to_set
    read_apple_mapping('JAPANESE.TXT').each do |code, us|
      next if code < 0x80
      next unless code.between?(0xA1, 0xDF) || valid.include?(code)

      us.size == 1 ? unicode[code] = us[0] : sequences[code] = us
    end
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

  # The bytes of a character set in Emacs-Mule.
  EMACS_MULE_BYTES = (0xA0..0xFF).to_a.freeze

  # The ids of the private character sets of one and two dimensions. Emacs
  # reads them after either leading code of their dimension.
  EMACS_MULE_PRIVATE_IDS = { 1 => 0xA0..0xEF, 2 => 0xF0..0xFE }.freeze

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

  # The codes of the character set `id` for its code `code`, in the bytes
  # 0x21..0x7E as Emacs's maps write them.
  def emacs_mule_codes_of(id, code)
    if id < 0x90 then [(id << 8) | code | 0x80]
    elsif id < 0xA0 then [(id << 16) | code | 0x8080]
    elsif EMACS_MULE_PRIVATE_IDS[1].cover?(id) then [0x9A, 0x9B].map { (it << 16) | (id << 8) | code | 0x80 }
    else [0x9C, 0x9D].map { (it << 24) | (id << 16) | code | 0x8080 }
    end
  end

  # Emacs-Mule has no converter in Ruby, so encoding takes the leading codes
  # that Emacs writes, and the smallest id.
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

  # JIS C 6226-1978: JIS X 0208 with the changes of 1983 undone, as JIS X
  # 0208:1997, annex 2 describes them (listed in Ken Lunde, CJKV Information
  # Processing, appendix Q).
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

  # The full canonical decomposition => the character.
  def canonical_compositions
    @canonical_compositions ||= begin
      path = File.join(__dir__, '..', '..', '..', 'data', 'unicode', UNICODE_VERSION, 'ucd', 'UnicodeData.txt')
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

  # The letter of a mnemonic of VIQR (RFC 1456, Table 2).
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

  # VISCII (RFC 1456, Table 1): byte => Unicode. The table has 8 columns of 4
  # characters at 7 and 40.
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

  # The character sets that only Emacs defines or that have no public source
  # besides Emacs, and Emacs's glyphs without Unicode: their codes are private
  # use characters (Co), by the code-space of each in mule-conf.el. Emacs
  # itself reads them as private characters above U+10FFFF.
  EMACS_MULE_EMACS_ONLY = {
    0xA0 => [33..126], 0xA1 => [32..127], 0xA4 => [34..42], 0xA5 => [33..126], 0xA7 => [33..126],
    0xE0 => [33..126], 0xE1 => [33..126], 0xF0 => [32..127, 32..127], 0xF1 => [33..37, 33..126], 0xF5 => [33..126, 33..126],
    0xFB => [33..126, 33..126], 0xFC => [33..37, 33..126]
  }.freeze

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

  # The 2004 additions of JIS X 0213 plane 1, in the EUC form.
  def jisx0213_2004_additions
    File.foreach(File.join(MAPPINGS_DIR, 'euc-jis-2004-std.txt')).filter_map do |line|
      line.split.first.hex if !line.start_with?('#') && line.include?('[2004]')
    end
  end

  # Emacs-Mule is a container of other character sets: each id holds the
  # charset component that Emacs assigns to it (`:emacs-mule-id` in
  # lisp/international/mule-conf.el). Only the character sets with a public
  # source besides Emacs are connected, as Emacs's tables are under the GPL.
  # The codes of the slots not connected yet are valid without a mapping (Cn).
  def emacs_mule_slots
    unicode = (0x00..0x7F).to_h { [it, it] }
    sequences = {}
    put = ->(id, code, u) { emacs_mule_codes_of(id, code).each { unicode[it] = u } }

    # latin-iso8859-1: the right-hand part of ISO-8859-1.
    read_mapping('8859-1.TXT', 2).each { |code, u| put.call(0x81, code & 0x7F, u) if code >= 0xA0 }

    # katakana-jisx0201 and latin-jisx0201. 0x5C and 0x7E of the Roman part
    # are YEN SIGN and OVERLINE, not ASCII.
    read_mapping('JIS0201.TXT', 2).each do |code, u|
      if code.between?(0xA1, 0xFE)
        put.call(0x89, code & 0x7F, u)
      elsif code.between?(0x21, 0x7E)
        put.call(0x8A, code, u)
      end
    end

    # japanese-jisx0208 and japanese-jisx0212 from EUC-JP, and
    # japanese-jisx0208-1978 from the same JIS X 0208.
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

    # japanese-jisx0213-1 and -2 from EUC-JIS-2004. Plane 1 is the 2000
    # edition: the characters added in 2004 have no emacs-mule-id.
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

    # vietnamese-viscii-lower and -upper: a small letter is at its byte of
    # VISCII less 0x80, and its capital at the same code of the upper set.
    viscii.each do |byte, u|
      next unless byte >= 0xA0 && [u].pack('U').match?(/\p{Ll}/)

      put.call(0xA2, byte & 0x7F, u)
      put.call(0xA3, byte & 0x7F, [u].pack('U').upcase.ord)
    end

    # The mule-unicode character sets: Unicode itself, in rows of 96.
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

  # stateless-ISO-2022-JP is the form that Ruby's converters use between
  # ISO-2022-JP and EUC-JP. The converter to EUC-JP drops the leading code, so
  # the codes after 0x90 are the ones of JIS X 0208 after 0x92.
  define_charset('stateless_iso_2022_jp') do |name|
    unicode = (0x00..0x7F).to_h { [it, it] }
    charset('euc_jp').unicode.each do |code, u|
      next unless code.between?(0xA1A1, 0xFEFE)

      unicode[0x920000 | code] = u
      unicode[0x900000 | code] = u
    end
    align(name, unicode)
    # Ruby's converters encode JIS X 0208 after 0x92.
    slots = [['JIS X 0208 (0x92)', [0x92A0A0..0x92FFFF]], ['JIS X 0208-1978 (0x90)', [0x90A0A0..0x90FFFF]]]
    Charset.new(name:, encoding: 'stateless-ISO-2022-JP', codes: emacs_mule_codes, unicode:, place: {}, slots:)
  end

  # The JIS row of KDDI's emoji for e-mail, by KDDI's typeD.pdf.
  def kddi_jis_row(sjis_row)
    if sjis_row.between?(107, 110) then sjis_row - 22
    elsif sjis_row.between?(101, 103) then sjis_row - 12
    end
  end

  # KDDI's own emoji without a character (Co).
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
            unconverted[to_jis.call(row, cell) & ~0x020000] = NOT_IN_RUBY_CONVERTER
          end
        end
      end
    end
    # The emoji that Ruby's converter misses.
    kddi.unconverted.each do |code, reason|
      next if code < 0x100

      row, cell = sjis_row_cell(code)
      jis_row = kddi_jis_row(row)
      unconverted[to_jis.call(jis_row, cell)] = reason if jis_row && reason == NOT_IN_RUBY_CONVERTER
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
            'leading code).',
    props: lambda { |cs, members, _by_const|
      non_ascii = cs.codes.select { it >= 0x80 }
      members.each_key { members[it] -= non_ascii }
      %w[WORD GRAPH PRINT].each { members[it] |= non_ascii }
    },
    folds: ->(_cs, folds) { folds.select { |fold| fold.code < 0x80 && fold.to.all? { it < 0x80 } } },
    ascii_only_case_map: true
  )

  quirk_charsets('punct-property-is-posix-punct', %w[emacs_mule])
end
