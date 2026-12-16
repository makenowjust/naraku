# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/kikyo'
require_relative 'c_modules'

class EscapesTest < Minitest::Test
  PATH = 'lib/naraku/compiler/sample.rb'
  IR = Kikyo::IR

  def test_a_local_array_is_in_scratch
    escapes = analyze(<<~RUBY)[:f]
      #: (Array[u32] a) -> usize
      def f(a)
        t = [] #: Array[u32]
        a.each { t << it if it.odd? }
        t.size
      end
    RUBY
    refute escapes.escapes?(local(escapes, :t))
    assert_equal %w[scratch scratch], arenas(escapes, IR::NewArray, IR::Push)
    assert escapes.scratch?
  end

  def test_a_returned_array_is_in_arena
    escapes = analyze(<<~RUBY)[:f]
      #: (Array[u32] a) -> Array[u32]
      def f(a)
        t = [] #: Array[u32]
        a.each { t << it }
        t
      end
    RUBY
    assert escapes.escapes?(local(escapes, :t))
    assert_equal %w[arena arena], arenas(escapes, IR::NewArray, IR::Push)
    refute escapes.scratch?
  end

  def test_an_array_put_in_a_parameter_is_in_arena
    escapes = analyze(<<~RUBY)[:f]
      #: (Array[Array[u32]] a) -> usize
      def f(a)
        t = [1] #: Array[u32]
        u = [2] #: Array[u32]
        a << t
        u.size
      end
    RUBY
    assert escapes.escapes?(local(escapes, :t))
    refute escapes.escapes?(local(escapes, :u))
    assert_equal %w[arena scratch arena], arenas(escapes, IR::ArrayLiteral, IR::Push)
  end

  def test_an_array_that_a_callee_puts_in_a_parameter_is_in_arena
    analyses = analyze(<<~RUBY)
      #: (Array[Array[u32]] a, Array[u32] x) -> void
      def put(a, x)
        a << x
      end

      #: (Array[Array[u32]] a) -> void
      def f(a)
        t = [1] #: Array[u32]
        put(a, t)
      end
    RUBY
    escapes = analyses[:f]
    assert escapes.escapes?(local(escapes, :t))
    assert_equal %w[arena arena], arenas(escapes, IR::ArrayLiteral, IR::Call)
  end

  def test_a_multiple_assignment_puts_the_value_in_the_original_array
    escapes = analyze(<<~RUBY)[:f]
      #: (Array[Array[u32]] a) -> void
      def f(a)
        other = [] #: Array[Array[u32]]
        item = [1] #: Array[u32]
        a, a[0] = other, item
      end
    RUBY
    assert escapes.escapes?(local(escapes, :item))
    refute escapes.escapes?(local(escapes, :other))
  end

  def test_a_new_result_that_the_caller_only_reads_is_in_scratch
    analyses = analyze(<<~RUBY)
      #: (u32 n) -> Array[u32]
      def make(n) = [n, n]

      #: (u32 n) -> usize
      def f(n) = make(n).size
    RUBY
    assert_equal %w[arena], arenas(analyses[:make], IR::ArrayLiteral)
    assert_equal %w[scratch], arenas(analyses[:f], IR::Call)
  end

  def test_a_result_of_a_parameter_or_a_new_array
    analyses = analyze(<<~RUBY)
      #: (Array[u32] a, bool c) -> Array[u32]
      def pick(a, c) = c ? a : [0]

      #: (Array[u32] a) -> usize
      def f(a) = pick(a, true).size

      #: (Array[u32] a) -> Array[u32]
      def g(a) = pick(a, true)
    RUBY
    assert_equal %w[scratch], arenas(analyses[:f], IR::Call)
    assert_equal %w[arena], arenas(analyses[:g], IR::Call)
  end

  def test_a_local_assigned_again
    escapes = analyze(<<~RUBY)[:f]
      #: (Array[Array[u32]] a, Array[u32] b) -> usize
      def f(a, b)
        x = [1] #: Array[u32]
        n = x.size
        x = b
        a << x
        n
      end
    RUBY
    assert_equal %w[scratch], arenas(escapes, IR::ArrayLiteral)
  end

  def test_a_local_carried_around_a_loop
    escapes = analyze(<<~RUBY)[:f]
      #: (usize n) -> Array[Array[u32]]
      def f(n)
        out = [] #: Array[Array[u32]]
        last = [] #: Array[u32]
        n.times do |i|
          out << last
          last = [i]
        end
        out
      end
    RUBY
    assert_equal %w[arena arena], arenas(escapes, IR::NewArray)
    assert_equal %w[arena], arenas(escapes, IR::ArrayLiteral)
  end

  def test_an_instance_variable_escapes
    analyses = analyze(<<~RUBY, declarations: <<~DECL)
      #: (u32 n) -> usize
      def f(n)
        counter = Counter.new
        counter.add(n)
        counter.size
      end
    RUBY
      class Counter
        # @rbs @items: Array[Array[u32]]

        #: () -> void
        def initialize
          @items = []
        end

        #: (u32 n) -> void
        def add(n)
          @items << [n]
        end

        #: () -> usize
        def size = @items.size
      end
    DECL
    assert_equal %w[arena arena], arenas(analyses[:add], IR::ArrayLiteral, IR::Push)
    assert_equal %w[scratch scratch arena], arenas(analyses[:f], IR::NewInstance, IR::Call)
  end

  def test_the_arrays_in_a_result_of_the_c_api
    analyses = analyze(<<~RUBY)
      #: (C::Encoding enc, C::EncodingCache cache, C::string_prop_t prop) -> Array[Array[u32]]
      def strings(enc, cache, prop) = C.encoding_string_prop_strings(enc, C::CHARSET_COMPAT, prop, cache)

      #: (Array[Array[u32]] out, C::Encoding enc, C::EncodingCache cache, C::string_prop_t prop) -> void
      def keep_first(out, enc, cache, prop)
        out << strings(enc, cache, prop)[0]
      end

      #: (C::Encoding enc, C::EncodingCache cache, C::string_prop_t prop) -> usize
      def count(enc, cache, prop) = strings(enc, cache, prop)[0].size
    RUBY
    assert_equal %w[arena arena], arenas(analyses[:keep_first], IR::Call, IR::Push)
    assert_equal %w[scratch], arenas(analyses[:count], IR::Call)
  end

  def test_the_c_of_the_scratch
    c = emit(<<~RUBY)
      #: (Array[u32] a) -> Array[u32]
      def odd(a)
        t = [] #: Array[u32]
        out = [] #: Array[u32]
        a.each { t << it if it.odd? }
        t.each { out << it }
        out
      end

      #: (Array[u32] a) -> Array[u32]
      def copy(a) = a.dup
    RUBY
    assert_includes c, <<~C
      ink_u32_array_t* ink_sample_odd(ink_compiler_t* compiler, ink_arena_t* arena, ink_u32_array_t* a) {
        ink_arena_t* scratch = ink_compiler_scratch(compiler, arena);
        ink_arena_mark_t scratch_mark = ink_arena_mark(scratch);
        ink_u32_array_t* returned = NULL;
        ink_u32_array_t* t = ink_u32_array_new(compiler, scratch);
        ink_u32_array_t* out = ink_u32_array_new(compiler, arena);
    C
    assert_includes c, 'ink_u32_array_push(compiler, scratch, t, item);'
    assert_includes c, 'ink_u32_array_push(compiler, arena, out, item);'
    assert_includes c, "  returned = out;\n  ink_arena_release(scratch, scratch_mark);\n  return returned;\n}"
    assert_includes c, <<~C
      ink_u32_array_t* ink_sample_copy(ink_compiler_t* compiler, ink_arena_t* arena, ink_u32_array_t* a) {
        return ink_u32_array_dup(compiler, arena, a);
      }
    C
  end

  private

  def emit(body)
    program, functions = CompilerTranslation::PROJECT.translate([PATH], sources: { PATH => source(body, '') })
    Kikyo::CEmitter.new(program, functions, header: 'naraku/internal/compiler/generated.h').source(PATH)
  end

  def analyze(body, declarations: '')
    program, functions = CompilerTranslation::PROJECT.translate([PATH], sources: { PATH => source(body, declarations) })
    analyses = Kikyo::Escapes.of(functions)
    @functions = functions.to_h { [analyses[it.decl], it] }.compare_by_identity
    _ = program
    functions.to_h { [it.decl.name, analyses[it.decl]] }
  end

  def local(escapes, name) = @functions[escapes].locals.find { it.name == name }

  def arenas(escapes, *classes)
    places = []
    IR.walk(@functions[escapes].body) { |ir| places << ir if classes.any? { ir.is_a?(it) } }
    places.map { escapes.arena_of(it) }
  end

  def source(body, declarations)
    indent = ->(text, depth) { text.gsub(/^(?=.)/, ' ' * depth) }
    <<~RUBY
      module Naraku
        class Compiler
      #{indent.call(declarations, 4)}
          module Sample
            module_function

      #{indent.call(body, 4)}
          end
        end
      #{TestSources::C_MODULES.gsub(/^(?=.)/, '  ')}
      end
    RUBY
  end
end
