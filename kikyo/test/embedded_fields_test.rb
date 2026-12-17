# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/kikyo'
require_relative 'c_modules'

class EmbeddedFieldsTest < Minitest::Test
  PATH = 'lib/naraku/compiler/sample.rb'

  INTRINSICS = <<~RUBY
    module Intrinsics
      # @kikyo c: ink_{T}_array_new_capacity
      #: [T] (usize capacity) -> Array[T]
      def self.array_with_capacity(capacity) = []
    end
  RUBY

  def test_new_containers_of_initialize_in_the_struct
    header, c = translate(holder(<<~RUBY))
      #: (u32 n) -> void
      def initialize(n)
        @items = []
        @index = {}
        @counts = Array.new(n, 0)
        @pair = [n, n]
      end
    RUBY
    assert_includes header, <<~C
      typedef struct {
        ink_u32_array_t items;
        ink_u32_to_usize_map_t index;
        ink_usize_array_t counts;
        ink_u32_array_t pair;
      } ink_holder_t;
    C
    assert_includes header, '*array = (ink_u32_array_t){NULL, 0, 0};'
    assert_includes header, '*result = (ink_usize_array_t){NULL, 0, 0};'
    assert_includes c, <<~C
      void ink_holder_init(ink_compiler_t* compiler, ink_arena_t* arena, ink_holder_t* self, uint32_t n) {
        self->items = (ink_u32_array_t){NULL, 0, 0};
        self->index = (ink_u32_to_usize_map_t){NULL, 0, 0, {NULL, 0}};
        ink_usize_array_fill(compiler, arena, &self->counts, n, 0);
        self->pair = (ink_u32_array_t){NULL, 0, 0};
        ink_u32_array_reserve(compiler, arena, &self->pair, 2);
        ink_u32_array_push(compiler, arena, &self->pair, n);
        ink_u32_array_push(compiler, arena, &self->pair, n);
      }
    C
    assert_includes c, "  ink_u32_array_push(compiler, arena, &self->items, n);\n"
    assert_includes c, "  return self->items.len + self->index.len + self->counts.len + self->pair.len;\n"
  end

  def test_a_new_container_of_a_method_copied_into_the_struct
    header, c = translate(holder(<<~RUBY))
      #: (u32 n) -> void
      def initialize(n)
        @items = made(n)
      end

      #: (u32 n) -> Array[u32]
      def made(n) = [n]
    RUBY
    assert_includes header, "  ink_u32_array_t items;\n"
    assert_includes c, "  ink_u32_array_t* made = ink_holder_made(compiler, arena, n);\n  self->items = *made;\n"
  end

  def test_containers_behind_pointers
    {
      'set by another method' => ["@items = []\n", "#: () -> void\ndef reset\n  @items = []\nend\n"],
      'of another instance variable' => ["@other = []\n@items = @other\n", ''],
      'set in a loop' => ["n.times { @items = [] }\n", ''],
      'in another object' => ["@items = []\n@lists = [@items]\n", ''],
    }.each do |what, (body, other)|
      header, = translate(holder(<<~RUBY, fields: "# @rbs @lists: Array[Array[u32]]\n# @rbs @other: Array[u32]\n"))
        #: (u32 n) -> void
        def initialize(n)
        #{body.gsub(/^/, '  ')}end

        #{other}
      RUBY
      assert_includes header, "  ink_u32_array_t* items;\n", what
    end
  end

  def test_an_instance_whose_container_is_given_out_in_the_arena
    _, c = translate(<<~RUBY, declarations: holder(<<~DECL))
      #: (u32 n) -> Array[u32]
      def f(n) = Holder.new(n).items
    RUBY
      #: (u32 n) -> void
      def initialize(n)
        @items = [n]
        @index = {}
        @counts = []
        @pair = []
      end
    DECL
    assert_includes c, "(ink_holder_t*)ink_compiler_alloc(compiler, arena, sizeof(ink_holder_t));\n"
    assert_includes c, "  return &holder->items;\n"
  end

  def test_an_array_literal_at_once
    _, c = translate(<<~RUBY)
      #: (u32 n) -> Array[u32]
      def f(n) = [n, n, n]
    RUBY
    assert_includes c, "  ink_u32_array_reserve(compiler, arena, array, 3);\n"
  end

  def test_items_of_a_block_into_the_struct_and_a_frozen_array_behind_a_pointer
    header, c = translate(holder(<<~RUBY, fields: "# @rbs @frozen: Array[u32]\n"))
      #: (u32 n) -> void
      def initialize(n)
        @items = Array.new(n) { it }
        @frozen = Array.new(n) { it }.freeze
      end
    RUBY
    assert_includes header, "  ink_u32_array_t items;\n"
    assert_includes header, "  ink_u32_array_t* frozen;\n"
    assert_includes c, <<~C.gsub(/^/, '  ')
      ink_u32_array_init_sized(compiler, arena, &self->items, n);
      for (size_t item = 0; item < self->items.len; item++) {
        INK_ASSERT(item <= UINT32_MAX);
        self->items.items[item] = (uint32_t)item;
      }
    C
    assert_includes c, "  ink_u32_array_t* array = ink_u32_array_new_frozen(compiler, arena, n);\n"
  end

  def test_arrays_with_capacity_in_the_struct_and_behind_a_pointer
    header, c = translate(<<~RUBY, declarations: INTRINSICS + holder(<<~DECL))
      #: (u32 n) -> Array[u32]
      def f(n) = Intrinsics.array_with_capacity(n)
    RUBY
      #: (u32 n) -> void
      def initialize(n)
        @items = Intrinsics.array_with_capacity(n)
        @index = {}
        @counts = []
        @pair = []
      end
    DECL
    assert_includes header, "  ink_u32_array_t items;\n"
    assert_includes header, <<~C
      ink_u32_array_init_capacity(ink_compiler_t* compiler, ink_arena_t* arena, ink_u32_array_t* result, size_t cap) {
        *result = (ink_u32_array_t){NULL, 0, 0};
        if (cap > 0) {
          result->items = (uint32_t*)ink_compiler_alloc_items(compiler, arena, &result->cap, cap, sizeof(uint32_t));
        }
      }
    C
    assert_includes c, "  ink_u32_array_init_capacity(compiler, arena, &self->items, n);\n"
    assert_includes c, "  return ink_u32_array_new_capacity(compiler, arena, n);\n"
  end

  private

  def holder(init, fields: '')
    <<~RUBY
      class Holder
        attr_reader :items #: Array[u32]

        # @rbs @index: Hash[u32, usize]
        # @rbs @counts: Array[usize]
        # @rbs @pair: Array[u32]
      #{fields.gsub(/^(?=.)/, '  ')}
      #{init.gsub(/^(?=.)/, '  ')}
        #: (u32 n) -> usize
        def add(n)
          @items << n
          @items.size + @index.size + @counts.size + @pair.size
        end
      end
    RUBY
  end

  def translate(body, declarations: nil)
    if declarations.nil? && body.start_with?('class')
      declarations = body
      body = "#: () -> u32\ndef g = 0\n"
    end
    program, functions = CompilerTranslation::PROJECT.check([PATH], sources: { PATH => source(body, declarations || '') })
    header = Kikyo::CHeader.new(program, functions, path: 'include/naraku/internal/compiler/generated.h').to_s
    [header, Kikyo::CEmitter.new(program, functions, header: 'naraku/internal/compiler/generated.h').source(PATH)]
  end

  def source(body, declarations)
    indent = ->(text, depth) { text.gsub(/^(?=.)/, ' ' * depth) }
    <<~RUBY
      module Naraku
        class Compiler
      #{indent.call(declarations, 4)}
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
