# frozen_string_literal: true

require_relative '../test_helper'

class EngineInsnsTest < Minitest::Test
  def test_instruction_codes
    Naraku::Internal.insn_count.times do |code|
      assert_equal code, Naraku::Internal.insn_code(Naraku::CompilerInternal.insn_name(code).to_sym)
    end
    assert_raises(ArgumentError) { Naraku::Internal.insn_code(:unknown_opcode) }
  end

  def test_units_of_the_lowering
    Naraku::Program::INSNS.each do |name, _, units|
      assert_equal units, Naraku::Compiler::Lowering.units(name.to_sym), name
    end
  end

  def test_memo_operands_of_the_lowering
    lowering = Naraku::Compiler::Lowering.allocate
    Naraku::Program::INSNS.each do |name, kinds|
      memo = kinds.index(:memo)
      assert_equal memo, lowering.send(:memo_operand, Naraku::Internal.insn_code(name.to_sym)), name if memo
    end
  end
end
