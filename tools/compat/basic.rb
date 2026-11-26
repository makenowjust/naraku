# frozen_string_literal: true

# The compat charsets of US-ASCII, ASCII-8BIT and ISO-8859-1, and the quirks
# shared by every non-Unicode encoding.
module CompatRules
  define_charset('ascii') do |name|
    codes = (0x00..0x7F).to_a
    Charset.new(name:, encoding: 'US-ASCII', codes:, unicode: codes.to_h { [it, it] }, place: codes.to_h { [it, :ascii] })
  end

  define_charset('iso_8859_1') do |name|
    unicode = read_mapping('8859-1.TXT', 2).to_h
    Charset.new(name:, encoding: 'ISO-8859-1', codes: unicode.keys.sort, unicode:, place: {})
  end

  # Every non-Unicode encoding: add the charset to its `charsets` (in its
  # family's file, with `quirk_charsets`).
  quirk(
    id: 'punct-property-is-posix-punct',
    charsets: %w[ascii iso_8859_1],
    rule: '`\p{Punct}` is the same set as `[[:punct:]]` (XPosixPunct: punctuation and symbols such as `$+<=>^`|~`).',
    meaning: 'In non-Unicode encodings, Onigmo has only the POSIX classes, and the name `Punct` names the POSIX class. ' \
             'In Unicode encodings, `\p{Punct}` is General_Category=Punctuation.',
    source: 'regenc.c: onigenc_minimum_property_name_to_ctype maps "Punct" to ONIGENC_CTYPE_PUNCT, ' \
            'whose bit in the ctype tables is the POSIX punct.',
    last: true,
    props: ->(_cs, members, _by_const) { members['PUNCT'] = members['XPOSIXPUNCT'].dup }
  )

  quirk(
    id: 'iso-8859-1-superscript-fraction-word',
    charsets: %w[iso_8859_1],
    rule: 'The superscripts ¹²³ (0xB9, 0xB2, 0xB3) and the fractions ¼½¾ (0xBC..0xBE), i.e. General_Category=No, are `[[:word:]]`.',
    meaning: 'Onigmo\'s hand-written table of ISO-8859-1 marks them as word characters. In Unicode, `\w` does not contain No.',
    source: 'enc/iso_8859_1.c: EncISO_8859_1_CtypeTable.',
    props: lambda { |cs, members, by_const|
      other_number = by_const.fetch('GENERAL_CATEGORY_OTHER_NUMBER').range_set
      members['WORD'] |= cs.codes.select { (u = cs.unicode[it]) && other_number.include?(u) }
    }
  )

  quirk(
    id: 'iso-8859-1-soft-hyphen-section-pilcrow-punct',
    charsets: %w[iso_8859_1],
    rule: 'SOFT HYPHEN (0xAD) is `[[:punct:]]`, and § (0xA7) and ¶ (0xB6) are not.',
    meaning: 'Onigmo\'s hand-written table. In Unicode, SOFT HYPHEN is Cf, and § and ¶ are Po.',
    source: 'enc/iso_8859_1.c: EncISO_8859_1_CtypeTable.',
    props: ->(_cs, members, _by_const) { members['XPOSIXPUNCT'] = (members['XPOSIXPUNCT'] | [0xAD]) - [0xA7, 0xB6] }
  )

  quirk(
    id: 'iso-8859-1-nel-not-space',
    charsets: %w[iso_8859_1],
    rule: 'NEXT LINE (0x85) is not `[[:space:]]`.',
    meaning: 'Onigmo\'s hand-written table. In Unicode, U+0085 is White_Space.',
    source: 'enc/iso_8859_1.c: EncISO_8859_1_CtypeTable.',
    props: ->(_cs, members, _by_const) { members['SPACE'] -= [0x85] }
  )
end
