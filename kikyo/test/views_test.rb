# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/kikyo'

# The tests of the Arrays that a function of the C API gives read in place
# (`nk_encoding_fold_classes_cached`; kikyo/lib/kikyo/views.rb): they are
# read, and a write of one is an error.
class ViewsTest < Minitest::Test
  PATH = 'lib/naraku/compiler/sample.rb'
  MESSAGE = 'an Array that nk_encoding_fold_classes_cached gives read in place (its items are those of C)'

  def test_a_view_read
    c = emit(<<~RUBY)
      #: (C::Encoding enc, C::EncodingCache cache, C::case_fold_t cf) -> usize
      def f(enc, cache, cf)
        classes = cached(enc, cache, cf)
        total = classes.size #: usize
        classes.each { total += it }
        total + count(classes) + classes[0]
      end

      #: (Array[u32] a) -> usize
      def count(a) = a.size

      #: (C::Encoding enc, C::EncodingCache cache, C::case_fold_t cf) -> Array[u32]
      def cached(enc, cache, cf) = C.encoding_fold_classes_cached(enc, C::CHARSET_COMPAT, cf, cache)
    RUBY
    assert_includes c, 'ink_u32_array_view(compiler, arena, classes, classes_len, out_result)'
  end

  # A copy of a view is an Array of its own.
  def test_a_copy_of_a_view_written
    c = emit(<<~RUBY)
      #: (C::Encoding enc, C::EncodingCache cache, C::case_fold_t cf) -> Array[u32]
      def f(enc, cache, cf)
        classes = C.encoding_fold_classes_cached(enc, C::CHARSET_COMPAT, cf, cache).dup
        classes << 0
        classes[0] = 1
        classes
      end
    RUBY
    assert_includes c, 'ink_u32_array_push(compiler, arena, classes, 0)'
  end

  def test_writes_of_a_view_are_errors
    ['classes << 0', 'classes.push(0)', 'classes.pop', 'classes[0] = 1', 'classes.clear',
     'classes.sort_by! { it }', 'n = classes.pop'].each do |write|
      error = assert_raises(Kikyo::Error, write) { emit(<<~RUBY) }
        #: (C::Encoding enc, C::EncodingCache cache, C::case_fold_t cf) -> void
        def f(enc, cache, cf)
          classes = C.encoding_fold_classes_cached(enc, C::CHARSET_COMPAT, cf, cache)
          #{write}
        end
      RUBY
      line = @source.lines.index { it.include?(write) } + 1
      assert_includes error.message, "sample.rb:#{line}: this may write #{MESSAGE}", write
    end
  end

  def test_a_view_of_another_local_written_is_an_error
    error = assert_raises(Kikyo::Error) { emit(<<~RUBY) }
      #: (C::Encoding enc, C::EncodingCache cache, C::case_fold_t cf, bool fresh) -> void
      def f(enc, cache, cf, fresh)
        a = [] #: Array[u32]
        a = C.encoding_fold_classes_cached(enc, C::CHARSET_COMPAT, cf, cache) unless fresh
        a << 0
      end
    RUBY
    assert_includes error.message, "this may write #{MESSAGE}"
  end

  def test_a_view_given_to_a_method_that_writes_it_is_an_error
    error = assert_raises(Kikyo::Error) { emit(<<~RUBY) }
      #: (C::Encoding enc, C::EncodingCache cache, C::case_fold_t cf) -> void
      def f(enc, cache, cf)
        add(C.encoding_fold_classes_cached(enc, C::CHARSET_COMPAT, cf, cache))
      end

      #: (Array[u32] a) -> void
      def add(a)
        a << 0
      end
    RUBY
    assert_includes error.message, "Naraku::Compiler::Sample.add may write #{MESSAGE}"
  end

  def test_a_view_given_to_a_stage_that_writes_it_is_an_error
    error = assert_raises(Kikyo::Error) { emit(<<~RUBY) }
      #: (C::Encoding enc, C::EncodingCache cache, C::case_fold_t cf) -> usize
      def f(enc, cache, cf)
        n = add(C.encoding_fold_classes_cached(enc, C::CHARSET_COMPAT, cf, cache))
        n
      end

      #: %a{stage} (Array[u32] a) -> usize
      def add(a)
        a << 0
        a.size
      end
    RUBY
    assert_includes error.message, "Naraku::Compiler::Sample.add may write #{MESSAGE}"
  end

  # The view of the result of a method, written by its caller.
  def test_a_view_returned_and_written_is_an_error
    error = assert_raises(Kikyo::Error) { emit(<<~RUBY) }
      #: (C::Encoding enc, C::EncodingCache cache, C::case_fold_t cf) -> void
      def f(enc, cache, cf)
        classes = cached(enc, cache, cf)
        classes[0] = 1
      end

      #: (C::Encoding enc, C::EncodingCache cache, C::case_fold_t cf) -> Array[u32]
      def cached(enc, cache, cf) = C.encoding_fold_classes_cached(enc, C::CHARSET_COMPAT, cf, cache)
    RUBY
    assert_includes error.message, "this may write #{MESSAGE}"
  end

  def test_a_view_in_an_array_written_is_an_error
    error = assert_raises(Kikyo::Error) { emit(<<~RUBY) }
      #: (C::Encoding enc, C::EncodingCache cache, C::case_fold_t cf) -> void
      def f(enc, cache, cf)
        all = [C.encoding_fold_classes_cached(enc, C::CHARSET_COMPAT, cf, cache)] #: Array[Array[u32]]
        all.each { it.sort_by! { |x| x } }
      end
    RUBY
    assert_includes error.message, "this may write #{MESSAGE}"
  end

  # The view in an instance variable, written by another method of the
  # instance.
  def test_a_view_of_an_instance_variable_written_is_an_error
    error = assert_raises(Kikyo::Error) { emit(<<~RUBY, declarations: <<~DECL) }
      #: (C::Encoding enc, C::EncodingCache cache, C::case_fold_t cf) -> void
      def f(enc, cache, cf)
        holder = Holder.new(enc, cache, cf)
        holder.add
      end
    RUBY
      class Holder
        # @rbs @classes: Array[u32]

        #: (C::Encoding enc, C::EncodingCache cache, C::case_fold_t cf) -> void
        def initialize(enc, cache, cf)
          @classes = C.encoding_fold_classes_cached(enc, C::CHARSET_COMPAT, cf, cache)
        end

        #: () -> void
        def add
          @classes << 0
        end
      end
    DECL
    assert_includes error.message, "Naraku::Compiler::Holder#add may write #{MESSAGE}"
  end

  # The ranges of `nk_ranges_t` are read in place as well.
  def test_ranges_read_in_place_and_written
    c = emit(<<~RUBY)
      #: (C::Encoding enc, C::EncodingCache cache, C::char_prop_t prop) -> u32
      def f(enc, cache, prop) = C.encoding_prop_ranges_cached(enc, C::CHARSET_COMPAT, prop, cache)[0].last
    RUBY
    assert_includes c, 'err = ink_range_array_view(compiler, scratch, ranges.ranges, ranges.len, &encoding_prop_ranges_cached);'
    error = assert_raises(Kikyo::Error) { emit(<<~RUBY) }
      #: (C::Encoding enc, C::EncodingCache cache, C::char_prop_t prop) -> void
      def f(enc, cache, prop)
        ranges = C.encoding_prop_ranges_cached(enc, C::CHARSET_COMPAT, prop, cache)
        ranges << (0..0)
      end
    RUBY
    assert_includes error.message,
                    'this may write an Array that nk_encoding_prop_ranges_cached gives read in place (its items are those of C)'
  end

  # A method writes the Arrays that it makes before its caller has them, so
  # one of them and a view may be one class of the caller.
  def test_an_array_made_and_written_by_a_callee_with_a_view
    c = emit(<<~RUBY)
      #: (C::Encoding enc, C::EncodingCache cache, C::case_fold_t cf, bool fresh) -> usize
      def f(enc, cache, cf, fresh)
        classes = fresh ? made : C.encoding_fold_classes_cached(enc, C::CHARSET_COMPAT, cf, cache)
        classes.size
      end

      #: () -> Array[u32]
      def made
        a = [] #: Array[u32]
        a << 0
        a
      end
    RUBY
    assert_includes c, 'ink_u32_array_view('
    # But not where the callee writes one that it is given.
    error = assert_raises(Kikyo::Error) { emit(<<~RUBY) }
      #: (C::Encoding enc, C::EncodingCache cache, C::case_fold_t cf, bool fresh) -> usize
      def f(enc, cache, cf, fresh)
        classes = fresh ? [] : C.encoding_fold_classes_cached(enc, C::CHARSET_COMPAT, cf, cache) #: Array[u32]
        added(classes).size
      end

      #: (Array[u32] a) -> Array[u32]
      def added(a)
        a << 0
        a
      end
    RUBY
    assert_includes error.message, "Naraku::Compiler::Sample.added may write #{MESSAGE}"
  end

  private

  def emit(body, declarations: '')
    @source = source(body, declarations)
    program, functions = Kikyo.translate([PATH], sources: { PATH => @source })
    Kikyo::CEmitter.new(program, functions, header: 'naraku/internal/compiler.h').source(PATH)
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
      end
    RUBY
  end
end
