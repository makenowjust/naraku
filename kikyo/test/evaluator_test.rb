# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/kikyo'

class EvaluatorTest < Minitest::Test
  def compile(body, declarations)
    project = Kikyo::Project.new(prefix: 't', signatures: ['input.rbs'], only_signatures: true)
    sources = { 'input.rb' => "class X\n#{body}\nend", 'input.rbs' => "class X\n#{declarations}\nend" }
    project.compile(['input.rb'], sources:)
  end

  def test_multiple_constants
    translation = compile(<<~RUBY, "CLK: u32\nA: u32\nC: u32\nFORM: Array[u8]")
      CLK = 12
      A, B, C = (1..3).map { |i| CLK * i }
      FORM = (0...3).to_a + (0...3).to_a.reverse
    RUBY
    constants = translation.verify!.program.namespaces.fetch('X').constants
    assert_equal 12, constants.fetch('A').value
    refute constants.key?('B')
    assert_equal 36, constants.fetch('C').value
    assert_equal [0, 1, 2, 2, 1, 0], constants.fetch('FORM').value
  end

  def test_nested_blocks
    translation = compile(<<~RUBY, 'ROW: Array[u8]')
      ROW = [0, 1].map do |shift|
        (0..3).map do |n|
          bit = n[shift]
          bit == 0 ? 0 : bit | 2
        end
      end.transpose[1]
    RUBY
    assert_equal [3, 0], translation.program.namespaces.fetch('X').constants.fetch('ROW').value
  end

  def test_rejects_unsupported_operations
    assert_raises(Kikyo::Error) { compile('A, B = [1]', 'A: u32') }
    assert_raises(Kikyo::Error) { compile('A = [256].map { |x| x }', 'A: Array[u8]') }
    assert_raises(Kikyo::Error) { compile('A = 1.send(:exit)', 'A: u32') }
    assert_raises(Kikyo::Error) { compile('A = (1..999999999).to_a', 'A: Array[u32]') }
    assert_raises(Kikyo::Error) { compile('A = eval("123")', 'A: u32') }
  end
end
