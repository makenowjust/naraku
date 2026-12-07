# frozen_string_literal: true

require_relative '../test_helper'

# The lowering lays out the instructions in the units of 8 bytes of the
# engine (`Naraku::Program::INSNS`): the number of the units of each
# instruction, and the operand of its memo location, are those of the engine.
class EngineInsnsTest < Minitest::Test
  def test_units_of_the_lowering
    lowering = Naraku::Compiler::Lowering.allocate
    Naraku::Program::INSNS.each do |name, _, units|
      assert_equal units, lowering.send(:units, name.to_sym), name
    end
  end

  def test_memo_operands_of_the_lowering
    lowering = Naraku::Compiler::Lowering.allocate
    Naraku::Program::INSNS.each do |name, kinds|
      memo = kinds.index(:memo)
      assert_equal memo + 1, lowering.send(:memo_operand, name.to_sym), name if memo
    end
  end
end
