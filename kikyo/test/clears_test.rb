# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/kikyo'
require_relative 'c_modules'

class ClearsTest < Minitest::Test
  PATH = 'lib/naraku/compiler/sample.rb'

  def test_a_local_array
    c = emit(<<~RUBY)
      #: (Array[u32] a) -> usize
      def f(a)
        t = [] #: Array[u32]
        a.each { t << it if it.odd? }
        n = t.size
        t.clear
        n
      end
    RUBY
    assert_includes c, "  size_t n = t->len;\n  ink_u32_array_clear(compiler, t);\n"
  end

  def test_a_local_array_of_arrays_with_its_arrays
    c = emit(<<~RUBY)
      #: (Array[u32] a) -> usize
      def f(a)
        t = [] #: Array[Array[u32]]
        a.each { t << [it] }
        n = t.size
        t.clear
        n
      end
    RUBY
    assert_includes c, <<~C.gsub(/^/, '  ')
      for (size_t i = 0; i < t->len; i++) {
        ink_u32_array_clear(compiler, t->items[i]);
      }
      ink_u32_array_array_clear(compiler, t);
    C
  end

  def test_the_arrays_of_tuples
    c = emit(<<~RUBY)
      # @rbs!
      #   # @kikyo fields: code fresh kept
      #   type entry = [u32, Array[u32], Array[u32]]

      #: (Array[u32] a) -> usize
      def f(a)
        t = [] #: Array[entry]
        kept = [] #: Array[u32]
        a.each { t << [it, [it], kept] }
        n = t.size
        t.clear
        n + kept.size
      end
    RUBY
    assert_includes c, <<~C.gsub(/^/, '  ')
      for (size_t i = 0; i < t->len; i++) {
        ink_u32_array_clear(compiler, t->items[i].fresh);
      }
      ink_sample_entry_array_clear(compiler, t);
    C
  end

  def test_a_hash_and_a_set
    c = emit(<<~RUBY)
      #: (Array[u32] a) -> usize
      def f(a)
        h = {} #: Hash[u32, Array[u32]]
        s = Set.new #: Set[u32]
        a.each do |x|
          h[x] = [x]
          s << x
        end
        n = h.size + s.size
        h.clear
        s.clear
        n
      end
    RUBY
    assert_includes c, <<~C.gsub(/^/, '  ')
      for (size_t i = 0; i < h->len; i++) {
        ink_u32_array_clear(compiler, h->entries[i].value);
      }
      ink_u32_to_u32_array_map_clear(compiler, h);
      ink_u32_set_clear(compiler, s);
    C
  end

  def test_an_array_returned_is_an_error
    error = assert_raises(Kikyo::Error) { emit(<<~RUBY) }
      #: (Array[u32] a) -> Array[u32]
      def f(a)
        t = a.dup
        return t if t.empty?

        t.clear
        t
      end
    RUBY
    assert_includes error.message, 'the object of t is cleared, but it may be reachable after Naraku::Compiler::Sample.f returns'
  end

  def test_an_array_in_another_is_an_error
    error = assert_raises(Kikyo::Error) { emit(<<~RUBY) }
      #: (Array[u32] a) -> usize
      def f(a)
        t = [1] #: Array[u32]
        u = [t] #: Array[Array[u32]]
        t.clear
        u.size
      end
    RUBY
    assert_includes error.message, 'the object of t is cleared, but another object may have it'
  end

  def test_an_array_of_another_local_is_an_error
    error = assert_raises(Kikyo::Error) { emit(<<~RUBY) }
      #: (Array[u32] a) -> usize
      def f(a)
        t = [1] #: Array[u32]
        u = t
        t.clear
        u.size
      end
    RUBY
    assert_includes error.message, 'the object of t is cleared, but the local u may have it too'
  end

  def test_a_constant_in_an_array
    c = emit(<<~RUBY)
      #: (u32 n) -> usize
      def f(n)
        t = [] #: Array[String]
        t << NAME if n.odd?
        bytes = [1] #: Array[u8]
        t << bytes.pack('C*') if n.even?
        m = t.size
        t.clear
        m
      end
    RUBY
    assert_includes c, "  size_t m = t->len;\n  ink_u8_array_array_clear(compiler, t);\n"
  end

  def test_a_frozen_array_in_an_array
    c = emit(<<~RUBY)
      #: (Array[u32] a) -> usize
      def f(a)
        t = [] #: Array[Array[u32]]
        t << a.dup.freeze
        t << g(a)
        n = t.size
        t.clear
        n
      end

      #: (Array[u32] a) -> Array[u32]
      def g(a) = a.dup.freeze
    RUBY
    assert_includes c, "  size_t n = t->len;\n  ink_u32_array_array_clear(compiler, t);\n"
  end

  def test_a_frozen_array_is_an_error
    error = assert_raises(Kikyo::Error) { emit(<<~RUBY) }
      #: (Array[u32] a) -> usize
      def f(a)
        t = a.dup.freeze #: Array[u32]
        n = t.size
        t.clear
        n
      end
    RUBY
    assert_includes error.message, 'the object of t is cleared, but it may be frozen'
  end

  def test_an_instance_variable
    c = emit(<<~RUBY, declarations: counter('#: () -> usize', 'def size = @items.size'))
      #: (u32 n) -> usize
      def f(n)
        counter = Counter.new
        counter.add(n)
        counter.drain
      end
    RUBY
    assert_includes c, "  size_t n = self->items.len;\n  ink_u32_array_array_clear(compiler, &self->items);\n"
  end

  def test_an_instance_variable_given_out_is_an_error
    error = assert_raises(Kikyo::Error) do
      emit(<<~RUBY, declarations: counter('#: () -> Array[Array[u32]]', 'def items = @items'))
        #: (u32 n) -> usize
        def f(n)
          counter = Counter.new
          counter.add(n)
          counter.drain
        end
      RUBY
    end
    assert_includes error.message, '@items is cleared, but Naraku::Compiler::Counter#items may give it out'
  end

  def test_an_instance_variable_read_of_an_instance_is_an_error
    error = assert_raises(Kikyo::Error) do
      emit(<<~RUBY, declarations: counter('#: () -> usize', 'def size = @items.size', reader: true))
        #: (u32 n) -> usize
        def f(n)
          counter = Counter.new
          counter.add(n)
          counter.items.size + counter.drain
        end
      RUBY
    end
    assert_includes error.message, '@items is cleared, but Naraku::Compiler::Sample.f reads it of an instance'
  end

  def test_an_instance_variable_written_of_an_instance_is_an_error
    error = assert_raises(Kikyo::Error) do
      emit(<<~RUBY, declarations: counter('#: () -> usize', 'def size = @items.size', writer: true))
        #: (u32 n) -> usize
        def f(n)
          counter = Counter.new
          counter.items = [[n]]
          counter.drain
        end
      RUBY
    end
    assert_includes error.message, '@items is cleared, but Naraku::Compiler::Sample.f writes it of an instance'
  end

  def test_an_instance_variable_of_a_parameter_is_an_error
    error = assert_raises(Kikyo::Error) { emit(<<~RUBY, declarations: <<~CLASS) }
      #: (u32 n) -> usize
      def f(n) = Bag.new.replace([n])
    RUBY
      class Bag
        # @rbs @items: Array[u32]

        #: () -> void
        def initialize
          @items = []
        end

        #: (Array[u32] items) -> usize
        def replace(items)
          @items = items
          n = @items.size
          @items.clear
          n
        end
      end
    CLASS
    assert_includes error.message, '@items is cleared, but it may be a parameter or the result of Naraku::Compiler::Bag#replace'
  end

  private

  def counter(type, other, reader: false, writer: false)
    items =
      if writer then "# The items.\nattr_accessor :items #: Array[Array[u32]]"
      elsif reader then "# The items.\nattr_reader :items #: Array[Array[u32]]"
      else '# @rbs @items: Array[Array[u32]]'
      end
    <<~RUBY
      class Counter
        #{items}

        #: () -> void
        def initialize
          @items = []
        end

        #: (u32 n) -> void
        def add(n)
          @items << [n]
        end

        #: () -> usize
        def drain
          n = @items.size
          @items.clear
          n
        end

        #{type}
        #{other}
      end
    RUBY
  end

  def emit(body, declarations: '')
    program, functions = CompilerTranslation::PROJECT.translate([PATH], sources: { PATH => source(body, declarations) })
    Kikyo::CEmitter.new(program, functions, header: 'naraku/internal/compiler/generated.h').source(PATH)
  end

  def source(body, declarations)
    indent = ->(text, depth) { text.gsub(/^(?=.)/, ' ' * depth) }
    <<~RUBY
      module Naraku
        class Compiler
      #{indent.call(declarations, 4)}
          module Sample
            module_function

            NAME = 'abc' #: String

      #{indent.call(body, 4)}
          end
        end
      #{TestSources::C_MODULES.gsub(/^(?=.)/, '  ')}
      end
    RUBY
  end
end
