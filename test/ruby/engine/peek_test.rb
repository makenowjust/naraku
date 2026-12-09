# frozen_string_literal: true

require_relative '../test_helper'

module EnginePeekTest
  include NarakuImplementations

  UTF_8 = Naraku::Encoding::UTF_8
  SHIFT_JIS = Naraku::Encoding::SHIFT_JIS
  EUC_JP = Naraku::Encoding::EUC_JP
  WINDOWS_1252 = Naraku::Encoding::WINDOWS_1252

  CASES = [
    [UTF_8, 'x(?=a)', "xa\xFF", [[0, 1]]],
    [UTF_8, 'x(?=a)', "x\xFFa", nil],
    [UTF_8, 'x(?!a)', "x\xFFa", [[0, 1]]],
    [UTF_8, 'x(?=[a-z])', "x\xE3\x81", nil],
    [UTF_8, 'x(?![a-z])', "x\xE3\x81", [[0, 1]]],
    [UTF_8, 'x(?!\n)', "x\x80\n", [[0, 1]]],
    [UTF_8, 'x(?=\w)', 'xé', nil],
    [UTF_8, 'x(?!a)', 'x', [[0, 1]]],
    [SHIFT_JIS, 'x(?=\\\\)', 'xソ'.encode('Shift_JIS'), nil],
    [SHIFT_JIS, 'x(?!\\\\)', 'xソ'.encode('Shift_JIS'), [[0, 1]]],
    [SHIFT_JIS, 'x(?=[@-~])', "x\x81", nil],
    [SHIFT_JIS, 'x(?![@-~])', "x\x81@", [[0, 1]]],
    [EUC_JP, 'x(?=[!-~])', 'x■'.encode('EUC-JP'), nil],
    [EUC_JP, 'x(?![!-~])', 'x■'.encode('EUC-JP'), [[0, 1]]],
    [WINDOWS_1252, 'x(?=[a-z])', "x\xE9", nil],
    [WINDOWS_1252, 'x(?![a-z])', "x\xE9", [[0, 1]]],
  ].freeze

  # The first bytes of a set in UTF-8: the lead bytes of its codes, and the
  # bytes out of ASCII if it has the code 0, as which an invalid byte is read.
  FIRST_BYTES = {
    '[A-Za-z\x{E9}\x{3042}\x{30A2}\x{1F600}]' => [0x41..0x5A, 0x61..0x7A, 0xC3, 0xE3, 0xF0],
    '[\x{7F}-\x{80}]' => [0x7F, 0xC2],
    '[\x{7FF}-\x{800}\x{FFFF}-\x{10000}]' => [0xDF, 0xE0, 0xEF, 0xF0],
    '[\x{3000}-\x{3FFF}\x{4000}-\x{4FFF}]' => [0xE3, 0xE4],
    '[\x{80}-\x{10FFFF}]' => [0xC2..0xF4],
    '[^\x{0}-\x{7F}]' => [0xC2..0xF4],
    '[\x{0}a]' => [0x00, 0x61, 0x80..0xFF],
  }.freeze

  def test_first_bytes_of_sets
    FIRST_BYTES.each do |set, expected|
      source = "#{set}z|!z"
      args = lower_tree(source.b, Naraku.parse(source.b, UTF_8), UTF_8, optimize: true)
      insn = args[0].each_slice(4).find { Naraku::Program::INSNS[it[0]][0] == :split_peek }
      table = args[1][insn[1]]
      assert_equal expected.flat_map { Array(it) }, (0..256).select { table.getbyte(it).odd? }, "the first bytes of #{set}"
    end
  end

  def test_lookaheads_at_bytes_out_of_ascii
    CASES.each do |enc, pattern, string, expected|
      where = "/#{pattern}/ =~ #{string.b.inspect} (#{enc.name})"
      assert_includes insn_names(pattern, enc), :peek, where
      regexp = new_regexp(pattern.b, enc)
      regexp.engine = :backtrack
      assert_equal [expected], [regexp.search(string.b, enc, 0)&.to_a], where
    end
  end

  private

  def insn_names(source, enc)
    insns = lower_tree(source.b, Naraku.parse(source.b, enc), enc, optimize: true)[0].each_slice(4)
    insns.map { Naraku::Program::INSNS[it[0]][0].to_sym }.uniq
  end
end

NarakuImplementations.test_classes(EnginePeekTest)
