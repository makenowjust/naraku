# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/kikyo'

class EvaluatorTest < Minitest::Test
  def compile(body, declarations)
    project = Kikyo::Project.new(prefix: 't', signatures: ['input.rbs'], skip_undeclared: true)
    sources = { 'input.rb' => "class X\n#{body}\nend", 'input.rbs' => "class X\n#{declarations}\nend" }
    project.compile(['input.rb'], sources:)
  end

  class Parent
    def initialize(n)
      @data = [0] * n
    end
  end

  class Child < Parent
    def self.new(*) = raise('must not construct a real object')

    def initialize(n)
      super
      @same = @data
      @data.fill(7)
      @reader = method(:read)
      register(@reader)
    end

    def read(i) = @data[i]
    def register(_reader) = raise('must not run application code')
    def invalid = ROWS.clear
    ROWS = [1].freeze
  end

  def test_symbolic_construction
    evaluator = Kikyo::Evaluator::Initialization.new([__FILE__])
    registrations = []
    evaluator.on(Child.instance_method(:register)) { |_, reader| registrations << reader }
    first = evaluator.construct(Child, 2)
    second = evaluator.construct(Child, 2)
    assert_same first.fields[:same], first.fields[:data]
    refute_same first.fields[:data], second.fields[:data]
    assert_equal 7, evaluator.invoke(first, :read, 1)
    assert_equal [first, second], registrations.map(&:receiver)
    assert_equal [Child.name, :read, false], Kikyo::Types::MethodTarget.key(registrations.first)
    assert_raises(Kikyo::Error) { evaluator.invoke(first, :invalid) }
    assert_equal [1], Child::ROWS
    assert_raises(ArgumentError) { Kikyo::Evaluator::Initialization.new([]).construct(Child, 2) }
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

  def test_static_tables
    sig = <<~RBS
      %a{kikyo:static}
      ROWS: Array[Array[u8]]
      def row: (u32) -> Array[u8]
    RBS
    body = 'ROWS = {1 => [3, 4], 0 => [1, 2]}; def row(i) = ROWS[i]'
    t = compile(body, sig).verify!
    assert_includes t.header('test.h'), 'extern t_u8_array_array_t* const T_X_ROWS;'
    assert_equal [[1, 2], [3, 4]], t.program.tables.first.value
    assert_includes t.source('input.rb', header: 'test.h'), 't_u8_array_array_t* const T_X_ROWS ='
    assert_raises(Kikyo::Error) { compile(body.sub('1 =>', '2 =>'), sig) }
    assert_raises(Kikyo::Error) { compile(body.sub('3, 4', '3, 256'), sig) }
    assert_raises(Kikyo::Error) { compile(body.sub('= ROWS[i]', '; ROWS[i][0] = 0; ROWS[i]; end'), sig) }
  end

  def test_static_hash_uses_enum_order
    sig = <<~RBS
      type side = :left | :right
      %a{kikyo:static}
      ROWS: Hash[side, Array[u8]]
      def row: (side) -> Array[u8]
    RBS
    body = 'ROWS = {right: [2], left: [1]}; def row(i) = ROWS[i]'
    assert_equal [[1], [2]], compile(body, sig).verify!.program.tables.first.value
    assert_raises(Kikyo::Error) { compile(body.sub('left:', 'other:'), sig) }
    assert_raises(Kikyo::Error) { compile(body.sub('ROWS[i]', 'ROWS[0]'), sig) }
    assert_raises(Kikyo::Error) { compile(body.sub('ROWS[i]', 'ROWS'), sig) }
  end

  def test_static_table_of_tuples_without_methods
    t = compile('POINTS = [[1, 2], [3, 4]]', <<~RBS).verify!
      %a{kikyo:fields x y}
      type point = [u32, u32]
      %a{kikyo:static}
      POINTS: Array[point]
    RBS
    assert_includes t.source('input.rb', header: 'test.h'), '{1,2},{3,4}'
  end

  def test_rejects_unsupported_operations
    assert_raises(Kikyo::Error) { compile('A, B = [1]', 'A: u32') }
    assert_raises(Kikyo::Error) { compile('A = [256].map { |x| x }', 'A: Array[u8]') }
    assert_raises(Kikyo::Error) { compile('A = 1.send(:exit)', 'A: u32') }
    assert_raises(Kikyo::Error) { compile('A = (1..999999999).to_a', 'A: Array[u32]') }
    assert_raises(Kikyo::Error) { compile('A = eval("123")', 'A: u32') }
  end
end
