# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/kikyo'
require_relative 'c_modules'

class AnnotationsTest < Minitest::Test
  PATH = 'lib/naraku/compiler/sample.rb'

  RUNTIME = <<~RUBY
    module Runtime
      # @kikyo c: ink_{T}_array_new_capacity
      #: [T] (usize capacity) -> Array[T]
      def self.array_with_capacity(capacity) = []

      # @kikyo c: ink_{T}_array_new_filled
      #: [T] (usize capacity) -> Array[T]
      def self.filled(capacity) = []

      # @kikyo c: ink_tree_of
      #: (Naraku::Node root) -> [Tree, Hash[Naraku::Node, Integer]]
      def self.tree_of(root) = nil

      # @kikyo c: ink_nothing
      #: (u32 code) -> u32
      def self.nothing(code) = code

      # @kikyo skip
      #: (Integer code) -> String
      def self.dump(code) = code.to_s

      # @kikyo skip
      MAX = 1 #: Integer
    end

    # @kikyo skip
    class Dumper
    end

    class Holder
      # @rbs @code: u32

      #: (u32 code) -> void
      def initialize(code)
        @code = code
      end

      # @kikyo skip
      #: () -> String
      def dump = @code.to_s
    end
  RUBY

  def test_a_function_of_the_headers_named_by_the_annotation
    _, c = translate(<<~RUBY)
      # @kikyo c: nk_encoding_fold
      #: (C::Encoding enc, C::charset_mode_t mode, C::case_fold_t case_fold, u32 code) -> Array[u32]
      def fold_of(enc, mode, case_fold, code) = [code]

      #: (C::Encoding enc, C::case_fold_t case_fold, u32 code) -> Array[u32]
      def fold(enc, case_fold, code) = fold_of(enc, C::CHARSET_COMPAT, case_fold, code)
    RUBY
    assert_includes c, "  size_t count = nk_encoding_fold(enc, NK_CHARSET_COMPAT, *case_fold, code, codes);\n"
    refute_includes c, 'fold_of'
  end

  def test_a_module_of_c_named_by_its_annotation
    _, c = translate(<<~RUBY)
      # @kikyo c_header: naraku/internal/charset.h, c_prefix: ink
      module Charsets
      end

      #: (u32 code) -> u8
      def classes(code) = Charsets.charset_unicode_case_context_classes(code)
    RUBY
    assert_includes c, "  return ink_charset_unicode_case_context_classes(code);\n"
  end

  def test_explicit_and_inferred_calls_in_a_header_module
    _, c = translate(<<~RUBY)
      # @kikyo c_header: naraku/internal/compiler/runtime.h, c_prefix: ink
      module Helpers
        # @kikyo c: ink_{T}_array_new_capacity
        #: [T] (usize capacity) -> Array[T]
        def self.reserve(capacity) = []
      end

      #: () -> Array[u32]
      def codes = Helpers.reserve(Helpers.insn_count)
    RUBY
    assert_includes c, 'ink_u32_array_new_capacity('
    assert_includes c, 'ink_insn_count()'
  end

  def test_type_variables_replaced_in_the_names_of_the_functions_that_kikyo_writes
    header, c = translate(<<~RUBY)
      #: (usize n) -> Array[u32]
      def codes(n) = Runtime.array_with_capacity(n)

      #: (usize n) -> Array[Array[u32]]
      def lists(n) = Runtime.array_with_capacity(n)

      #: (usize n) -> Array[code_range]
      def ranges(n) = Runtime.array_with_capacity(n)
    RUBY
    assert_includes c, "  return ink_u32_array_new_capacity(compiler, arena, n);\n"
    assert_includes c, "  return ink_u32_array_array_new_capacity(compiler, arena, n);\n"
    assert_includes c, "  return ink_code_range_array_new_capacity(compiler, arena, n);\n"
    assert_includes header, 'ink_code_range_array_new_capacity(ink_compiler_t* compiler, ink_arena_t* arena, size_t cap) {'
  end

  def test_skip_accepts_ruby_types_outside_the_subset
    header, c = translate(<<~RUBY)
      # @kikyo skip
      RANGES = [0..1] #: Array[Range[Integer]]

      # @kikyo skip
      #: () -> Array[Range[Integer]]
      def ranges = RANGES

      # @kikyo skip
      class Printer
        # @rbs @io: IO

        # @rbs!
        #   type pairs = Hash[String, Integer]
      end
    RUBY
    refute_match(/RANGES|sample_ranges|printer|@kikyo/, header + c)
  end

  def test_rbs_skip_does_not_skip_translation
    _, c = translate(<<~RUBY)
      # @rbs skip
      #: () -> u32
      def answer = 42
    RUBY
    assert_includes c, 'ink_sample_answer('
  end

  def test_errors_of_the_annotations_and_of_calls
    {
      "#: (u32 n) -> String\ndef f(n) = Runtime.dump(n)\n" => [2, 'Naraku::Compiler::Runtime.dump is Ruby only (@kikyo skip)'],
      "#: () -> u32\ndef f = Runtime::MAX\n" => [2, 'Runtime::MAX is Ruby only (@kikyo skip)'],
      "#: () -> void\ndef f\n  Dumper.new\nend\n" => [3, 'Naraku::Compiler::Dumper is Ruby only (@kikyo skip)'],
      "#: (Dumper d) -> void\ndef f(d) = nil\n" => [2, 'Dumper is Ruby only (@kikyo skip)'],
      "#: (u32 n) -> String\ndef f(n) = Holder.new(n).dump\n" => [2, 'Naraku::Compiler::Holder#dump is Ruby only (@kikyo skip)'],
      "# @kikyo cext\n# @kikyo c: ink_x\n#: () -> u32\ndef self.g = 0\n" => [4, '@kikyo cext requires'],
      "# @kikyo skip\n# @kikyo noarena\ndef g = 0\n" => [2, '@kikyo skip must appear alone'],
      "# @kikyo\ndef g = 0\n" => [1, 'missing @kikyo directive'],
      "# @kikyo stage\nVALUE = 1 #: u32\n" => [1, 'invalid @kikyo directive: stage'],
      "# @kikyo skip\ndef g = 0\n\n#: () -> u32\ndef f = g\n" => [5, 'g is Ruby only (@kikyo skip)'],
      "#: () -> void\ndef f\n  Runtime.tree_of(nil)\nend\n" =>
        [3, 'Naraku::Compiler::Runtime.tree_of is ink_tree_of in C, which the translated methods do not call: its type is out of the ' \
            'subset (unknown type: Naraku::Node)'],
      "#: (usize n) -> usize\ndef f(n) = Runtime.array_with_capacity(n).size\n" =>
        [2, 'Naraku::Compiler::Runtime.array_with_capacity needs its T from where it goes (Array[T])'],
      "#: (usize n) -> Array[u32]\ndef f(n) = Runtime.filled(n)\n" =>
        [2, 'ink_u32_array_new_filled, the C of Naraku::Compiler::Runtime.filled, is not a function that Kikyo writes for usize -> Array[u32]'],
      "#: (u32 n) -> u32\ndef f(n) = Runtime.nothing(n)\n" =>
        [2, 'ink_nothing, the C of Naraku::Compiler::Runtime.nothing, is not a function of the headers'],
      "# @kikyo c: nk_encoding_fold\n#: (C::Encoding enc, u32 code) -> Array[u32]\ndef g(enc, code) = []\n\n" \
      "#: (C::Encoding enc) -> Array[u32]\ndef f(enc) = g(enc, 0)\n" =>
        [6, 'the type of Naraku::Compiler::Sample.g is not that of nk_encoding_fold, (Naraku::C::Encoding, Naraku::C::charset_mode_t, ' \
            'Naraku::C::case_fold_t, u32) -> Array[u32]'],
      "# @kikyo c: ink_{U}_array_new_capacity\n#: [T] (usize capacity) -> Array[T]\ndef g(capacity) = []\n" =>
        [3, '{U} of @kikyo c: ink_{U}_array_new_capacity is not a type variable of g'],
      "# @kikyo c: ink_x\n# @kikyo c: ink_y\n#: () -> u32\ndef g = 0\n" => [2, 'duplicate @kikyo c'],
      "#: [T] (Array[T] a) -> usize\ndef g(a) = a.size\n" => [2, 'g has type variables, which only a method of @kikyo c: NAME has'],
      "#: %a(inline) () -> u32\ndef g = 0\n" => [2, 'an annotation out of the subset of a method: %a{inline}'],
      "#: %a{stage} () -> u32\ndef g = 0\n" => [2, 'an annotation out of the subset of a method: %a{stage}'],
      "# @rbs!\n#   %a{bits: 3}\n#   type small = Integer\n" => [3, 'an annotation out of the subset of a type: %a{bits: 3}'],
      "# @rbs!\n#   %a{fields: low high}\n#   type span = [u32, u32]\n" =>
        [3, 'an annotation out of the subset of a type: %a{fields: low high}'],
      "# @kikyo c_prefix: ink\nmodule Api\nend\n" =>
        [2, 'the module Naraku::Compiler::Sample::Api of C needs its header: @kikyo c_header: PATH, c_prefix: PREFIX'],
      "# @kikyo c_header: naraku.h\nmodule Api\nend\n" =>
        [2, 'the module Naraku::Compiler::Sample::Api of C needs the prefix of its names: @kikyo c_header: PATH, c_prefix: PREFIX'],
      "# @kikyo c_header: naraku.h, c_prefix: nk, c_suffix: t\nmodule Api\nend\n" =>
        [1, 'invalid @kikyo directive: c_suffix: t'],
      "# @rbs %a{c_header: naraku.h, c_prefix: nk}\nmodule Api\nend\n" =>
        [1, 'a syntax error of the annotation'],
      "# @kikyo c_header: naraku.h, c_prefix: nk, c_prefix: ink\nmodule Api\nend\n" =>
        [1, 'duplicate @kikyo c_prefix'],
      "# @kikyo c_header: naraku.h, c_prefix: nk\nmodule Api\n  X = 1 #: u32\nend\n" =>
        [3, 'the module Naraku::Compiler::Sample::Api of C accepts only @kikyo c methods'],
      "# @kikyo c_header: naraku.h, c_prefix: nk\nmodule Api\nend\n\nmodule Api\nend\n" =>
        [5, 'Naraku::Compiler::Sample::Api is a module of C'],
    }.each do |body, (line, message)|
      error = assert_raises(Kikyo::Error, body) { translate(body) }
      assert error.message.start_with?("#{PATH}:#{first_line + line - 1}: "), "#{body}: #{error.message}"
      assert_includes error.message, message, body
    end
  end

  private

  def first_line = source("#\n").lines.index("      #\n") + 1

  def translate(body)
    program, functions = CompilerTranslation::PROJECT.translate([PATH], sources: { PATH => source(body) })
    header = Kikyo::CHeader.new(program, functions, path: 'include/naraku/internal/compiler/generated.h').to_s
    [header, Kikyo::CEmitter.new(program, functions, header: 'naraku/internal/compiler/generated.h').source(PATH)]
  end

  def source(body)
    indent = ->(text, depth) { text.gsub(/^(?=.)/, ' ' * depth) }
    <<~RUBY
      module Naraku
        class Compiler
          # @rbs!
          #   # @kikyo fields: first last
          #   type code_range = [u32, u32]

      #{indent.call(RUNTIME, 4)}
          module Sample
            module_function

      #{indent.call(body, 6)}
          end
        end
      #{TestSources::C_MODULES.gsub(/^(?=.)/, '  ')}
      end
    RUBY
  end
end
