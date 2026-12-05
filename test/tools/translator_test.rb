# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../../tools/lib/translator/ruby_checks'

# The translator of the compiler from Ruby to C (tools/lib/translator.rb): the C of
# each construction of the subset, the errors at the lines of the Ruby out of
# it, and the checks in Ruby of what the C takes for granted.
class TranslatorTest < Minitest::Test
  PATH = 'lib/naraku/compiler/sample.rb'

  # The methods are on the lines from this one of the source of `module_source`.
  FIRST_LINE = 9

  def test_arithmetic_of_32_bits_in_64_bits
    _, c = translate(<<~RUBY)
      #: (u32 x) -> i64
      def next_code(x) = x + 1
    RUBY
    assert_includes c, "int64_t ink_sample_next_code(uint32_t x) {\n  return (int64_t)x + 1;\n}"
  end

  def test_narrowing_with_a_cast
    _, c = translate(<<~RUBY)
      #: (u32 x) -> u32
      def previous(x) = x - 1
    RUBY
    assert_includes c, 'return (uint32_t)((int64_t)x - 1);'
  end

  def test_loops
    _, c = translate(<<~RUBY)
      #: (Array[code_range] ranges) -> u32
      def count(ranges)
        total = 0 #: u32
        ranges.each do |first, last|
          next if first > last
          break if total > 100

          total += 1
        end
        3.times { |i| total += 1 if i.even? }
        total
      end
    RUBY
    assert_includes c, <<~C
      for (size_t j = 0; j < ranges->len; j++) {
          uint32_t first = ranges->items[j].first;
          uint32_t last = ranges->items[j].last;
          if (first > last) {
            continue;
          }
          if (total > 100) {
            break;
          }
          total += 1;
        }
    C
    assert_includes c, "for (size_t i = 0; i < 3; i++) {\n    if (i % 2 == 0) {"
  end

  def test_allocations_return_their_errors
    header, c = translate(<<~RUBY)
      #: (u32 code) -> Array[u32]
      def single(code)
        result = [] #: Array[u32]
        result << code
        result
      end

      #: (u32 code) -> usize
      def size_of_single(code) = single(code).size
    RUBY
    assert_includes header, 'nk_error_t ink_sample_single(ink_compiler_t* compiler, uint32_t code, ink_u32_array_t** out_result);'
    assert_includes c, <<~C
      ink_u32_array_t* result;
        err = ink_u32_array_new(compiler, &result);
        if (err != NK_SUCCESS) {
          return err;
        }
        err = ink_u32_array_push(compiler, result, code);
        if (err != NK_SUCCESS) {
          return err;
        }
        *out_result = result;
        return NK_SUCCESS;
    C
    assert_includes c, <<~C
      ink_u32_array_t* single;
        err = ink_sample_single(compiler, code, &single);
        if (err != NK_SUCCESS) {
          return err;
        }
        *out_result = single->len;
    C
  end

  def test_raise_of_a_pattern_error
    _, c = translate(<<~RUBY)
      #: (usize offset) -> void
      def fail_at(offset)
        raise PatternError.new(ErrorCode::COMPLEMENT_OF_STRINGS, offset, 1)
      end
    RUBY
    assert_includes c, 'return ink_compiler_error(compiler, NK_ERR_COMPLEMENT_OF_STRINGS, offset, 1);'
  end

  def test_enums_and_structs
    header, c = translate(<<~RUBY, prelude: <<~TYPES)
      Item = Struct.new(
        :kind, #: kind
        :size #: usize
      )

      #: (Item item) -> usize
      def weight(item)
        case item.kind
        when :small then 1
        when :large then item.size
        end
      end
    RUBY
      # @rbs!
      #   type kind = :small | :large
    TYPES
    assert_includes header, "typedef enum {\n  INK_SAMPLE_KIND_SMALL,\n  INK_SAMPLE_KIND_LARGE,\n} ink_sample_kind_t;"
    assert_includes header, "typedef struct {\n  ink_sample_kind_t kind;\n  size_t size;\n} ink_sample_item_t;"
    assert_includes c, <<~C
      switch (item.kind) {
          case INK_SAMPLE_KIND_SMALL:
            return 1;
          case INK_SAMPLE_KIND_LARGE:
          default:
            return item.size;
        }
    C
  end

  def test_a_break_of_a_loop_in_a_case_is_an_if_chain
    _, c = translate(<<~RUBY, prelude: "# @rbs!\n#   type kind = :small | :large\n")
      #: (Array[kind] kinds) -> usize
      def small_ones(kinds)
        count = 0 #: usize
        kinds.each do |kind|
          case kind
          when :small then count += 1
          when :large then break
          end
        end
        count
      end
    RUBY
    assert_includes c, "if (kind == INK_SAMPLE_KIND_SMALL) {\n      count += 1;\n    } else if (kind == INK_SAMPLE_KIND_LARGE) {"
  end

  def test_errors_at_the_lines_of_the_ruby
    {
      "#: (Array[u32] a) -> void\ndef f(a)\n  a.map { it + 1 }\nend\n" => [3, 'a call with a block out of the subset: map'],
      "def f(a) = a\n" => [1, 'the method f needs its type'],
      "#: (Array[u32] a) -> void\ndef f(a)\n  x = 0\nend\n" => [3, 'the type of x is not known'],
      "#: (string s) -> void\ndef f(s) = nil\n" => [2, 'unknown type: string'],
      "#: () -> Array[u32]\ndef f = [1, 2]\n" => [2, 'an array literal of the subset is empty'],
      "#: () -> u32\ndef f = nil\n" => [2, 'an expression out of the subset: nil_node'],
      "#: (i64 x, usize y) -> bool\ndef f(x, y) = x < y\n" => [2, 'i64 that may be negative is compared with usize'],
      "#: (i64 x) -> i64\ndef f(x) = x / 2\n" => [2, '/ of the subset is of a value that is not negative'],
      "#: (u32 x) -> u8\ndef f(x) = 300\n" => [2, '300 is out of u8'],
      "#: (Array[u32] a) -> void\ndef f(a)\n  a.sort!\nend\n" => [3, 'a method of an array out of the subset: sort!'],
      "#: () -> void\ndef f\n  x = {} #: u32\nend\n" => [3, 'an expression out of the subset: hash_node'],
      "#: (u32 x) -> u32\ndef f(x) = x.zero? ? 0 : g(x - 1)\n#: (u32 x) -> u32\ndef g(x) = f(x)\n" =>
        [4, 'a recursion: Naraku::Compiler::Sample.g calls Naraku::Compiler::Sample.f'],
    }.each do |body, (line, message)|
      error = assert_raises(Translator::Error, body) { translate(body) }
      assert error.message.start_with?("#{PATH}:#{FIRST_LINE + line - 1}: "), "#{body}: #{error.message}"
      assert_includes error.message, message, body
    end
  end

  def test_ruby_checks
    source = module_source(<<~RUBY)
      #: (Array[u32] a, usize i) -> u32
      def pick(a, i) = a[i] - 1
    RUBY
    _, functions = Translator.translate([PATH], sources: { PATH => source })
    rewriter = Translator::RubyChecks::Rewriter.new(source)
    rewriter.add(functions[0])
    sample = Object.new
    sample.singleton_class.class_eval(rewriter.rewrite(functions[0].decl.node))
    assert_equal 4, sample.pick([5], 0)
    error = assert_raises(Translator::RubyChecks::CheckError) { sample.pick([5], 1) }
    assert_equal "#{PATH}:#{FIRST_LINE + 1}: the index 1 is out of the array of 1", error.message
    error = assert_raises(Translator::RubyChecks::CheckError) { sample.pick([0], 0) }
    assert_equal "#{PATH}:#{FIRST_LINE + 1}: -1 is out of 0..4294967295", error.message
  end

  private

  # The source of the methods `body` in a module of the compiler, after the
  # declarations `prelude` and the type of the code ranges.
  def module_source(body, prelude: '')
    indent = ->(text) { text.gsub(/^(?=.)/, '      ') }
    # The type of the code ranges and the opening of the module take the
    # lines before `FIRST_LINE` (with `prelude` on the line of the module).
    <<~RUBY
      module Naraku
        class Compiler
          # @rbs!
          #   %a{fields: first last}
          #   type code_range = [u32, u32]

          module Sample #{"\n#{indent.call(prelude)}" unless prelude.empty?}
            module_function
      #{indent.call(body)}
          end
        end
      end
    RUBY
  end

  def translate(body, prelude: '')
    source = module_source(body, prelude:)
    program, functions = Translator.translate([PATH], sources: { PATH => source })
    header = Translator::CHeader.new(program, functions, generator: 'test').to_s
    [header, Translator::CEmitter.new(program, functions, generator: 'test', header: 'naraku/internal/compiler.h').source(PATH)]
  end
end
