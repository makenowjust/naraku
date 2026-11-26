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

  # Every valid code of the Emacs-Mule scheme (as Onigmo's emacs_mule.c, see
  # src/scheme.c): ASCII, a leading code 81..8F and one byte, 90..99 and two
  # bytes, 9A..9B with a character set E0..EF and one byte, 9C with F0..F4 and
  # 9D with F5..FE and two bytes (235,040 codes).
  def emacs_mule_codes
    @emacs_mule_codes ||= begin
      two = EMACS_MULE_BYTES.product(EMACS_MULE_BYTES).map { |a, b| (a << 8) | b }
      codes = [*0x00..0x7F]
      (0x81..0x8F).each { |lead| EMACS_MULE_BYTES.each { codes << ((lead << 8) | it) } }
      (0x90..0x99).each { |lead| two.each { codes << ((lead << 16) | it) } }
      [0x9A, 0x9B].each do |lead|
        (0xE0..0xEF).each { |set| EMACS_MULE_BYTES.each { codes << ((lead << 16) | (set << 8) | it) } }
      end
      { 0x9C => 0xF0..0xF4, 0x9D => 0xF5..0xFE }.each do |lead, sets|
        sets.each { |set| two.each { codes << ((lead << 24) | (set << 16) | it) } }
      end
      codes.freeze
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
  # each leading code (and the character set byte of a private one) holds the
  # charset component that Emacs assigns to it. The assignment is Emacs's
  # `:emacs-mule-id` of each charset in lisp/international/mule-conf.el, and
  # the leading codes of an id are EMACS_MULE_LEADING_CODES in src/coding.c
  # (Emacs 30.2; the same in 31.1): an id below 0xA0 is the leading code
  # itself; an id A0..DF follows 9A, E0..EF follows 9B, F0..F4 follows 9C and
  # F5..FE follows 9D. A byte after the leading codes is the code of the
  # character set with 0x80 (`code | 0x80`).
  #
  # Returns `[unicode, sequences]` of the slots made from the charset
  # components of Naraku today. The other slots are connected when their
  # components exist (the list in tools/compat/mappings/README.md); until
  # then their codes are valid characters without a mapping (Cn).
  def emacs_mule_slots
    unicode = (0x00..0x7F).to_h { [it, it] }
    sequences = {}

    # 0x81: latin-iso8859-1 (id 129), the right-hand part of ISO-8859-1
    # (code-space [32 127], code-offset 160: the bytes A0..FF).
    read_mapping('8859-1.TXT', 2).each { |code, u| unicode[0x8100 | code] = u if code >= 0xA0 }

    # 0x89: katakana-jisx0201 (id 137), the katakana part of JIS X 0201
    # (code-space [33 126], subset of jisx0201 161..254: the bytes A1..FE).
    # 0x8A: latin-jisx0201 (id 138), the Roman part of JIS X 0201 (code-space
    # [33 126], subset of jisx0201 33..126: 0x5C is YEN SIGN and 0x7E is
    # OVERLINE; these are codes of the slot, not ASCII).
    read_mapping('JIS0201.TXT', 2).each do |code, u|
      if code.between?(0xA1, 0xFE)
        unicode[0x8900 | code] = u
      elsif code.between?(0x21, 0x7E)
        unicode[0x8A00 | code | 0x80] = u
      end
    end

    # 0x92: japanese-jisx0208 (id 146) and 0x94: japanese-jisx0212 (id 148),
    # the charset components of EUC-JP (JIS X 0208 in the JIS flavor with the
    # alignments euc-jp-*, and JIS X 0212).
    charset('euc_jp').unicode.each do |code, u|
      if code.between?(0xA1A1, 0xFEFE)
        unicode[0x920000 | code] = u
      elsif code.between?(0x8FA1A1, 0x8FFEFE)
        unicode[0x940000 | (code & 0xFFFF)] = u
      end
    end

    # 0x97: japanese-jisx0213-1 (id 151), JIS X 0213:2000 plane 1, and
    # 9D FE: japanese-jisx0213-2 (id 254), plane 2: the charset component of
    # EUC-JIS-2004 (x0213.org, with the alignments jis-x0213-1-*).
    # emacs-mule-jisx0213-plane-1-2000-edition: the 10 characters added by
    # JIS X 0213:2004 (japanese-jisx0213-a, without an emacs-mule-id) are not
    # in the slot of plane 1.
    x0213 = charset('euc_jis_2004')
    additions = jisx0213_2004_additions.to_set
    { x0213.unicode => unicode, x0213.sequences => sequences }.each do |from, to|
      from.each do |code, u|
        next if additions.include?(code)

        if code.between?(0xA1A1, 0xFEFE)
          to[0x970000 | code] = u
        elsif code.between?(0x8FA1A1, 0x8FFEFE)
          to[0x9DFE0000 | (code & 0xFFFF)] = u
        end
      end
    end

    # 9C F2, F3, F4: mule-unicode-2500-33ff (id 242), mule-unicode-e000-ffff
    # (id 243) and mule-unicode-0100-24ff (id 244), Unicode itself: the
    # character code-offset + index, where the index of the code (b1, b2)
    # (each 0x20..0x7F) is (b1 - 0x20) * 96 + (b2 - 0x20), up to the last
    # character of the range (code-space and max-code).
    { 0xF2 => 0x2500..0x33FF, 0xF3 => 0xE000..0xFFFF, 0xF4 => 0x0100..0x24FF }.each do |set, range|
      range.each do |u|
        index = u - range.begin
        b1 = (index / 96) + 0x20
        b2 = (index % 96) + 0x20
        unicode[0x9C000000 | (set << 16) | ((b1 | 0x80) << 8) | (b2 | 0x80)] = u
      end
    end

    [unicode, sequences]
  end

  define_charset('emacs_mule') do |name|
    unicode, sequences = emacs_mule_slots
    align(name, unicode, sequences)
    Charset.new(name:, encoding: 'Emacs-Mule', codes: emacs_mule_codes, unicode:, place: {}, sequences:)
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
    Charset.new(name:, encoding: 'stateless-ISO-2022-JP', codes: emacs_mule_codes, unicode:, place: {})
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
