# frozen_string_literal: true

# The source of truth of the compat charsets (compat-and-consistent-charsets): correct data and the rules
# of the quirks kept for compatibility with Ruby (Onigmo).
#
# - Correct data: the Unicode Character Database, and the mapping tables of
#   the coded character sets in `tools/compat/mappings/` (taken from their
#   original sources, not from Ruby). A code has the properties, the case
#   folding and the case mapping of its Unicode character, restricted to the
#   characters of the charset (consistent-charset-case-fold).
# - Alignments: where the original tables and Ruby's converters disagree,
#   Naraku follows Ruby's converter (`CONVERTER_ALIGNMENTS`, each with its
#   source in Ruby's conversion tables).
# - Quirks: the behaviors of Onigmo that differ from the correct data and are
#   kept for compatibility (`QUIRKS`). Each quirk has its meaning and where it
#   comes from in Onigmo. The behaviors that `behavior-changes.md` fixes (e.g.
#   shift-jis-halfwidth-katakana-property) are simply not listed as quirks.
#
# Nothing here is extracted from Ruby's behavior. Used by
# `tools/gen_compat_charset.rb` (the build) and by the tests.

require_relative 'unicode/cprop_catalog'
require_relative 'unicode/case_map'
require_relative 'compat_charset'

module CompatRules
  MAPPINGS_DIR = File.expand_path('compat/mappings', __dir__)

  # A quirk: `id`, the charsets it applies to, the rule, its meaning, and its source in Onigmo.
  Quirk = Struct.new(:id, :charsets, :rule, :meaning, :source, keyword_init: true)

  QUIRKS = [
    Quirk.new(
      id: 'punct-property-is-posix-punct',
      charsets: %w[ascii iso_8859_1 shift_jis],
      rule: '`\p{Punct}` is the same set as `[[:punct:]]` (XPosixPunct: punctuation and symbols such as `$+<=>^`|~`).',
      meaning: 'In non-Unicode encodings, Onigmo has only the POSIX classes, and the name `Punct` names the POSIX class. ' \
               'In Unicode encodings, `\p{Punct}` is General_Category=Punctuation.',
      source: 'regenc.c: onigenc_minimum_property_name_to_ctype maps "Punct" to ONIGENC_CTYPE_PUNCT, ' \
              'whose bit in the ctype tables is the POSIX punct.'
    ),
    Quirk.new(
      id: 'iso-8859-1-superscript-fraction-word',
      charsets: %w[iso_8859_1],
      rule: 'The superscripts ¹²³ (0xB9, 0xB2, 0xB3) and the fractions ¼½¾ (0xBC..0xBE), i.e. General_Category=No, are `[[:word:]]`.',
      meaning: 'Onigmo\'s hand-written table of ISO-8859-1 marks them as word characters. In Unicode, `\w` does not contain No.',
      source: 'enc/iso_8859_1.c: EncISO_8859_1_CtypeTable.'
    ),
    Quirk.new(
      id: 'iso-8859-1-soft-hyphen-section-pilcrow-punct',
      charsets: %w[iso_8859_1],
      rule: 'SOFT HYPHEN (0xAD) is `[[:punct:]]`, and § (0xA7) and ¶ (0xB6) are not.',
      meaning: 'Onigmo\'s hand-written table. In Unicode, SOFT HYPHEN is Cf, and § and ¶ are Po.',
      source: 'enc/iso_8859_1.c: EncISO_8859_1_CtypeTable.'
    ),
    Quirk.new(
      id: 'iso-8859-1-nel-not-space',
      charsets: %w[iso_8859_1],
      rule: 'NEXT LINE (0x85) is not `[[:space:]]`.',
      meaning: 'Onigmo\'s hand-written table. In Unicode, U+0085 is White_Space.',
      source: 'enc/iso_8859_1.c: EncISO_8859_1_CtypeTable.'
    ),
    Quirk.new(
      id: 'shift-jis-multibyte-word-graph-print-only',
      charsets: %w[shift_jis],
      rule: 'Every non-ASCII character (the single-byte katakana 0xA1..0xDF and every double-byte character, ' \
            'including the ones without a Unicode mapping) is `[[:word:]]`, `[[:graph:]]` and `[[:print:]]`, ' \
            'and has no other POSIX class (alpha, alnum, digit, upper, lower, punct, space, blank, xdigit, cntrl, ascii).',
      meaning: 'Onigmo does not know the characters of Shift_JIS; it decides the POSIX classes of non-ASCII by the byte length only.',
      source: 'enc/shift_jis.h: is_code_ctype returns TRUE for word, graph and print (CTYPE_IS_WORD_GRAPH_PRINT) ' \
              'and FALSE for the others when code >= 128.'
    ),
    Quirk.new(
      id: 'jis-script-properties-by-jisx0208-rows',
      charsets: %w[shift_jis],
      rule: 'The six JIS properties are the Unicode Script restricted to rows of JIS X 0208: ' \
            'Hiragana to row 4; Katakana to row 5 (and the single-byte katakana); Han to rows 16..84 and 1-24 (仝); ' \
            'Latin to ASCII and row 3; Greek to row 6; Cyrillic to row 7. ' \
            'So the symbols of rows 1 and 2 (ゝゞヽヾ々〆〇Å etc.) are not in them, except 仝.',
      meaning: 'Onigmo has hand-written ranges of these properties for the kana, kanji, and letter rows of JIS X 0208.',
      source: 'enc/shift_jis.h: CR_Hiragana, CR_Katakana, CR_Han, CR_Latin, CR_Greek, CR_Cyrillic ' \
              '(CR_Han starts at 0x8157, which is 1-24).'
    ),
    Quirk.new(
      id: 'shift-jis-string-case-map-ascii-only',
      charsets: %w[shift_jis],
      rule: 'The case mapping of strings (String#upcase and so on) changes only ASCII characters. ' \
            '(The case folding of regular expressions is the correct data: full-width letters, Greek and Cyrillic fold.)',
      meaning: 'Onigmo\'s Shift_JIS has the case folding tables for `/i`, but its case mapping is ASCII-only.',
      source: 'enc/shift_jis.c: the case_map of the encoding is onigenc_ascii_only_case_map.'
    ),
    Quirk.new(
      id: 'georgian-mtavruli-capitalize-to-mkhedruli',
      charsets: %w[unicode],
      rule: 'The titlecase of an assigned Georgian Mtavruli letter (U+1C90..U+1CBF) is its Mkhedruli letter ' \
            '(its lowercase), so String#capitalize turns Mtavruli into Mkhedruli. Unassigned codes do not change.',
      meaning: 'The UCD has no titlecase for Mtavruli (so it is the letter itself); Onigmo special-cases it. ' \
               'It is in the Unicode charset, shared by the compat and the consistent charsets, and applied by ' \
               'tools/unicode/case_map.rb (apply_compat_quirks) when the Unicode tables are generated.',
      source: 'enc/unicode.c: onigenc_unicode_case_map, the branch "Georgian MTAVRULI" for ONIGENC_CASE_TITLECASE.'
    ),
  ].freeze

  # Where the original mapping tables and Ruby's converters disagree, Naraku
  # follows Ruby's converter. Each alignment changes one code of a charset from
  # the Unicode code point of the original table to the one of Ruby's converter.
  Alignment = Struct.new(:id, :charset, :code, :from, :to, :reason, :source, keyword_init: true)

  CONVERTER_ALIGNMENTS = [
    Alignment.new(
      id: 'shift-jis-0x815c-em-dash', charset: 'shift_jis', code: 0x815C, from: 0x2015, to: 0x2014,
      reason: 'JIS X 0208 1-29 (the dash) is HORIZONTAL BAR in JIS0208.TXT, but EM DASH in Ruby. ' \
              'Ruby maps both U+2014 and U+2015 back to 1-29, so the round trip is kept.',
      source: 'Ruby enc/trans/JIS/JISX0208@1990%UCS.src: "0x213D = 0x2014" ' \
              '(the Shift_JIS converter, enc/trans/japanese_sjis.trans, decodes with JISX0208:1990/UCS).'
    ),
    Alignment.new(
      id: 'shift-jis-0x815f-fullwidth-reverse-solidus', charset: 'shift_jis', code: 0x815F, from: 0x005C, to: 0xFF3C,
      reason: 'JIS X 0208 1-32 (the reverse solidus) is U+005C in JIS0208.TXT, which collides with ASCII 0x5C ' \
              '(0x00..0x7F are ASCII in Naraku and Ruby). Ruby maps it to FULLWIDTH REVERSE SOLIDUS.',
      source: 'Ruby enc/trans/JIS/JISX0208@1990%UCS.src: "0x2140 = 0xFF3C".'
    ),
  ].freeze

  # The properties of the compat charsets: [constant name, name of `\p{...}`, named].
  POSIX_PROPS = [
    %w[ALPHA Alpha], %w[BLANK Blank], %w[CNTRL Cntrl], %w[DIGIT Digit], %w[GRAPH Graph], %w[LOWER Lower],
    %w[PRINT Print], ['XPOSIXPUNCT', 'XPosixPunct', false], %w[SPACE Space], %w[UPPER Upper], %w[XDIGIT XDigit],
    %w[WORD Word], %w[ALNUM Alnum], %w[ASCII ASCII], %w[PUNCT Punct]
  ].map { |const, name, named = true| [const, name, named] }.freeze

  JIS_PROPS = [
    %w[SCRIPT_LATIN Latin], %w[SCRIPT_GREEK Greek], %w[SCRIPT_CYRILLIC Cyrillic],
    %w[SCRIPT_HIRAGANA Hiragana], %w[SCRIPT_KATAKANA Katakana], %w[SCRIPT_HAN Han]
  ].map { |const, name| [const, name, true] }.freeze

  # jis-script-properties-by-jisx0208-rows: the rows of JIS X 0208 (or :ascii, :kana, or [row, cell]) of each JIS property.
  JIS_ROWS = {
    'SCRIPT_HIRAGANA' => [4],
    'SCRIPT_KATAKANA' => [5, :kana],
    'SCRIPT_HAN' => [*16..84, [1, 24]],
    'SCRIPT_LATIN' => [:ascii, 3],
    'SCRIPT_GREEK' => [6],
    'SCRIPT_CYRILLIC' => [7],
  }.freeze

  # The characters of a charset: `codes` (all valid codes, sorted), `unicode`
  # (code => Unicode code point, for the mapped ones), and `place` (code =>
  # :ascii, :kana, or [row, cell] of JIS X 0208).
  Charset = Struct.new(:name, :encoding, :codes, :unicode, :place, keyword_init: true)

  CASE_MAP_OPS = {
    'upcase' => :upper, 'downcase' => :lower, 'capitalize' => :title, 'swapcase' => :swap, 'fold' => :fold
  }.freeze

  module_function

  def read_mapping(file, columns)
    File.foreach(File.join(MAPPINGS_DIR, file)).filter_map do |line|
      next if line.start_with?('#')

      fields = line.split
      next if fields.size < columns

      fields.first(columns).map(&:hex)
    end
  end

  def charset(name)
    case name
    when 'ascii'
      codes = (0x00..0x7F).to_a
      Charset.new(name:, encoding: 'US-ASCII', codes:, unicode: codes.to_h { [it, it] }, place: codes.to_h { [it, :ascii] })
    when 'iso_8859_1'
      unicode = read_mapping('8859-1.TXT', 2).to_h
      codes = unicode.keys.sort
      Charset.new(name:, encoding: 'ISO-8859-1', codes:, unicode:, place: {})
    when 'shift_jis'
      unicode = {}
      place = {}
      (0x00..0x7F).each do |code|
        unicode[code] = code
        place[code] = :ascii
      end
      read_mapping('JIS0201.TXT', 2).each do |code, u|
        next unless code.between?(0xA1, 0xDF)

        unicode[code] = u
        place[code] = :kana
      end
      read_mapping('JIS0208.TXT', 3).each do |sjis, jis, u|
        unicode[sjis] = u
        place[sjis] = [(jis >> 8) - 0x20, (jis & 0xFF) - 0x20]
      end
      align(name, unicode)
      # Every double-byte code of the Shift_JIS structure is a valid character, mapped or not.
      double = [*0x81..0x9F, *0xE0..0xFC].product([*0x40..0x7E, *0x80..0xFC]).map { |lead, trail| (lead << 8) | trail }
      codes = (unicode.keys + double).uniq.sort
      Charset.new(name:, encoding: 'Shift_JIS', codes:, unicode:, place:)
    else
      raise ArgumentError, "unknown compat charset: #{name}"
    end
  end

  def quirks_for(name) = QUIRKS.select { it.charsets.include?(name) }

  def alignments_for(name) = CONVERTER_ALIGNMENTS.select { it.charset == name }

  # Applies the alignments to Ruby's converters (`CONVERTER_ALIGNMENTS`).
  def align(name, unicode)
    alignments_for(name).each do |a|
      raise "#{a.id}: the original table maps #{format('%X', a.code)} to #{format('U+%04X', unicode[a.code])}" \
        unless unicode[a.code] == a.from

      unicode[a.code] = a.to
    end
  end

  # Builds the compat charset `name`. Returns `[table, case_map_table]`
  # (`CompatCharset::Table` and `CompatCharset::CaseMapTable`).
  #
  # `quirks` is the list of the ids of the quirks to apply (all by default);
  # the tests use it to check that every quirk has an effect.
  def build(name, unicode_version, quirks: nil)
    cs = charset(name)
    quirks = (quirks || quirks_for(name).map(&:id)).to_set
    catalog = Unicode::CpropCatalog.new(unicode_version)
    case_map = Unicode::CaseMap.new(unicode_version)
    by_const = catalog.cprops.to_h { [it.constant_name, it] }
    code_of = {}
    cs.unicode.each { |code, u| code_of[u] ||= code }

    prop_list = POSIX_PROPS + (name == 'shift_jis' ? JIS_PROPS : [])
    members = prop_list.to_h do |const, _, _|
      range_set = by_const.fetch(const).range_set
      [const, cs.codes.select { |code| (u = cs.unicode[code]) && range_set.include?(u) }.to_set]
    end

    apply_quirks(cs, members, by_const, quirks)

    props = prop_list.map do |const, prop_name, named|
      CompatCharset::Prop.new(constant_name: const, name: prop_name, named:, ranges: ranges_of(cs.codes, members[const]))
    end

    table = CompatCharset::Table.new(encoding: cs.encoding, props:, folds: build_folds(cs, case_map, code_of))
    case_maps = CompatCharset::CaseMapTable.new(encoding: cs.encoding, maps: build_case_maps(cs, case_map, code_of, quirks))
    [table, case_maps]
  end

  def apply_quirks(cs, members, by_const, quirks)
    if quirks.include?('iso-8859-1-superscript-fraction-word')
      other_number = by_const.fetch('GENERAL_CATEGORY_OTHER_NUMBER').range_set
      members['WORD'] |= cs.codes.select { (u = cs.unicode[it]) && other_number.include?(u) }
    end

    members['XPOSIXPUNCT'] = (members['XPOSIXPUNCT'] | [0xAD]) - [0xA7, 0xB6] if quirks.include?('iso-8859-1-soft-hyphen-section-pilcrow-punct')

    members['SPACE'] -= [0x85] if quirks.include?('iso-8859-1-nel-not-space')

    if quirks.include?('shift-jis-multibyte-word-graph-print-only')
      non_ascii = cs.codes.select { it >= 0x80 }
      %w[WORD GRAPH PRINT].each { members[it] |= non_ascii }
      %w[ALPHA ALNUM DIGIT UPPER LOWER XPOSIXPUNCT PUNCT SPACE BLANK XDIGIT CNTRL ASCII].each { members[it] -= non_ascii }
    end

    if quirks.include?('jis-script-properties-by-jisx0208-rows')
      JIS_ROWS.each do |const, places|
        members[const] = members[const].select do |code|
          place = cs.place[code]
          places.include?(place) || (place.is_a?(Array) && places.include?(place[0]))
        end.to_set
      end
    end

    # punct-property-is-posix-punct last, after the quirks of XPosixPunct.
    members['PUNCT'] = members['XPOSIXPUNCT'].dup if quirks.include?('punct-property-is-posix-punct')
  end

  # Returns the ranges of `members` (a subset of `codes`). Codes that are not
  # valid characters are "don't care", so a range may span them.
  def ranges_of(codes, members)
    ranges = []
    current = nil
    codes.each do |code|
      if members.include?(code)
        current ? current[1] = code : current = [code, code]
      elsif current
        ranges << current
        current = nil
      end
    end
    ranges << current if current
    ranges
  end

  # The case folding of Unicode restricted to the charset (consistent-charset-case-fold): a folding is
  # used only when all its codes are in the charset.
  def build_folds(cs, case_map, code_of)
    folds = []
    cs.codes.each do |code|
      u = cs.unicode[code] or next
      simple = restrict(case_map.fold([u], mode: :simple), code, u, code_of)
      full = restrict(case_map.fold([u], mode: :full), code, u, code_of)
      folds << CompatCharset::Fold.new(code:, to: simple, full_only: false) if simple && simple != [code]
      folds << CompatCharset::Fold.new(code:, to: full, full_only: true) if full && full != [code] && full != simple
    end
    folds
  end

  # The case mapping of strings: the case mapping of Unicode (as Ruby does it:
  # without contexts) restricted to the charset. A mapping is used only when
  # all its codes are in the charset; with `:turkic`, a Turkic mapping out of
  # the charset falls back to the ordinary one.
  def build_case_maps(cs, case_map, code_of, quirks)
    maps = []
    cs.codes.each do |code|
      u = cs.unicode[code] or next
      CASE_MAP_OPS.each do |op, type|
        %w[none ascii turkic].each do |option|
          next if op == 'fold' && option != 'none' # Ruby does not accept them
          next if option == 'ascii' && u >= 0x80
          next if quirks.include?('shift-jis-string-case-map-ascii-only') && u >= 0x80

          to = map_case(case_map, type, code, u, option == 'turkic' ? :turkic : nil, code_of)
          to = map_case(case_map, type, code, u, nil, code_of) if to.nil? && option == 'turkic'
          next if to.nil? || to == [code]

          maps << CompatCharset::CaseMap.new(op:, option:, code:, to:)
        end
      end
    end
    maps
  end

  def map_case(case_map, type, code, u, language, code_of)
    to =
      if type == :fold
        case_map.fold([u], mode: :full, language:)
      else
        case_map.case_map(type, [u], language:)
      end
    restrict(to, code, u, code_of)
  end

  # Returns the codes of `to` (the mapping of `code`, whose Unicode code point
  # is `u`) in the charset, or nil if some is not in it. A code that maps to
  # itself stays itself, also when another code has the same Unicode code point.
  def restrict(to, code, u, code_of)
    return [code] if to == [u]

    codes = to.map { code_of[it] }
    codes.any?(&:nil?) ? nil : codes
  end
end
