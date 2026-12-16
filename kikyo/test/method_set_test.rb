# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/kikyo'

class MethodSetTest < Minitest::Test
  class Counter
    def read(x) = @value + x
    def offset(x) = @value - x
    def self.zero(_x) = 0
  end

  def compile(result: 'u32', readers: [], invocation: 'f[x] + f.call(x)')
    project = Kikyo::Project.new(prefix: 't', root: 'MethodSetTest', signatures: ['input.rbs'])
    project.bind_methods('MethodSetTest::Counter::handler', [*readers, Counter.new.method(:read), Counter.new.method(:read),
                                                             Counter.new.method(:offset), Counter.method(:zero)])
    source = <<~RUBY
      module MethodSetTest
        class Counter
          def read(x) = @value + x
          def offset(x) = @value - x
          def self.zero(_x) = 0
          def reader = method(:read)
          def offsetter(other) = other.method(:offset)
          def invoke(f, x) = #{invocation}
        end
      end
    RUBY
    sig = <<~RBS
      module MethodSetTest
        class Counter
          @value: u32
          def read: (u32) -> u32
          def offset: (u32) -> u32
          def self.zero: (u32) -> #{result}
          def reader: () -> handler
          def offsetter: (Counter) -> handler
          def invoke: (handler, u32) -> u32
        end
      end
    RBS
    project.compile(['input.rb'], sources: { 'input.rb' => source, 'input.rbs' => sig })
  end

  def test_bound_receiver_dispatch
    translation = compile.verify!
    type = translation.program.namespaces.fetch('MethodSetTest::Counter').aliases.fetch(:handler)
    assert_equal 3, type.variants.size
    c = translation.source('input.rb', header: 'test.h')
    assert_equal 1, c.scan('uint32_t t_counter_handler_dispatch_call(').size
    assert_includes c, 't_counter_read(receiver.as.'
    assert_includes c, 't_counter_offset(receiver.as.'
    assert_includes c, 't_counter_zero('
    assert_includes c, '.as.method_set_test_counter_read = self'
    assert_includes c, '.as.method_set_test_counter_offset = other'
  end

  def test_array_and_method_dispatch
    reader = Kikyo::Project::ArrayReader.new([nil, 42], element: :u8, offset: 1)
    translation = compile(readers: [reader], invocation: 'f[x]').verify!
    c = translation.source('input.rb', header: 'test.h')
    assert_includes c, 'receiver.as.array_u8_at_1->items'
    assert_includes c, 't_counter_read(receiver.as.'
    type = translation.program.namespaces.fetch('MethodSetTest::Counter').aliases.fetch(:handler)
    graph = Kikyo::CCode::ObjectGraph.new(translation.program)
    assert_raises(ArgumentError) { graph.store(reader, type) }
    graph.bind(reader.receiver, reader.target.array, '&window')
    assert_includes graph.store(reader, type), '.array_u8_at_1 = &window'
    error = assert_raises(Kikyo::Error) { compile(readers: [reader]) }
    assert_includes error.message, 'only supports []'
  end

  def test_array_writer
    writer = Kikyo::Project::ArrayWriter.new([0].method(:[]=), element: :u32)
    assert_raises(ArgumentError) { Kikyo::Project::ArrayWriter.new([].method(:[]), element: :u32) }
    assert_raises(ArgumentError) { Kikyo::Project::ArrayWriter.new([].freeze.method(:[]=), element: :u32) }
    error = assert_raises(Kikyo::Error) { compile(readers: [writer]) }
    assert_includes error.message, 'array writer requires'
  end

  def test_incompatible_methods
    error = assert_raises(Kikyo::Error) { compile(result: 'u64') }
    assert_includes error.message, 'incompatible signatures'
  end
end
