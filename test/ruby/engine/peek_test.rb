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
