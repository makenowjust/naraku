# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/kikyo/ir'

class IRTest < Minitest::Test
  def test_nested_operands_preserve_order_and_multiple_uses
    ir = Kikyo::IR
    first = ir::BoolLit.new(true, nil)
    second = ir::BoolLit.new(false, nil)
    condition = ir::Not.new(first, nil)
    choice = ir::CaseValue.new(condition, [[:one, first], [:two, second]], nil, Kikyo::Types::BOOL, nil)

    children = []
    ir.each_child(choice) { children << it }
    assert_equal [condition, first, second], children

    visited = []
    ir.walk([choice]) { visited << it }
    assert_equal [choice, condition, first, first, second], visited
  end
end
