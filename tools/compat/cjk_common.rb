# frozen_string_literal: true

# The quirks shared by the Chinese and Korean encodings (Onigmo's euc_kr.c,
# cp949.c, gbk.c, gb18030.c, big5.c and euc_tw.c). The families define the
# charsets of these names in their own files.
module CompatRules
  # The charsets of the Chinese and Korean encodings (the compat charsets).
  CJK_CHARSETS = %w[euc_kr cp949 gb2312 gb12345 gbk gb18030 big5 big5_hkscs big5_uao euc_tw].freeze

  quirk(
    id: 'cjk-multibyte-word-graph-print-only',
    charsets: CJK_CHARSETS.dup,
    rule: 'Every multibyte character (mapped or not) is `[[:word:]]`, `[[:graph:]]` and `[[:print:]]`, and has no ' \
          'other property; a non-ASCII single byte (0x80 of GBK and CP949) has no property. The case folding of ' \
          'regular expressions and the case mapping of strings are only among ASCII.',
    meaning: 'Onigmo does not know the characters of these encodings: it decides the POSIX classes of non-ASCII by ' \
             'the byte length only, and has only the ASCII case folding and case mapping.',
    source: 'enc/euc_kr.c, cp949.c, gbk.c, gb18030.c, big5.c, euc_tw.c: is_code_ctype is onigenc_mb2_is_code_ctype ' \
            '(or onigenc_mb4_is_code_ctype: word, graph and print when code_to_mbclen(code) > 1); mbc_case_fold is ' \
            'onigenc_mbn_mbc_case_fold (ASCII only); case_map is onigenc_ascii_only_case_map. Checked on Ruby 4.0.10 ' \
            'for EUC-KR, GB2312, GB12345, CP949, GBK, Big5, Big5-HKSCS, Big5-UAO and GB18030 (the extracted data ' \
            'in the workspace), and for EUC-TW over all its 150,340 codes.',
    props: lambda { |cs, members, _by_const|
      non_ascii = cs.codes.select { it >= 0x80 }
      multibyte = non_ascii.select { it > 0xFF }
      members.each_key { members[it] -= non_ascii }
      %w[WORD GRAPH PRINT].each { members[it] |= multibyte }
    },
    folds: ->(_cs, folds) { folds.select { |fold| fold.code < 0x80 && fold.to.all? { it < 0x80 } } },
    ascii_only_case_map: true
  )

  quirk_charsets('punct-property-is-posix-punct', CJK_CHARSETS)
end
