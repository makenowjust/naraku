# frozen_string_literal: true

require 'minitest/autorun'
require 'stringio'
require_relative '../lib/kikyo'
require_relative '../lib/kikyo/c_ext'

class KikyoProjectTest < Minitest::Test
  CLANG = ENV.fetch('CLANG', 'clang')
  SOURCE = <<~RUBY
    module Demo
      module Calc
        #: (u32 ctx) -> Array[u32]
        def self.pair(ctx) = [ctx, 1]

        #: (u32 x) -> u32
        def self.first(x) = pair(x)[0]

        #: (u32 x) -> Array[u32]
        def self.sorted(x) = pair(x).sort_by { it }

        #: (u32 x) -> u32
        def self.cached(x)
          table = {} #: Hash[u32, u32]
          table[x] ||= x
        end

        # @kikyo arena_boundary
        #: (u32 x) -> Array[Array[u32]]
        def self.duplicate(x)
          a = [x] #: Array[u32]
          [a, a]
        end

        #: (u32 x) -> Array[Array[u32]]
        def self.run_arena_boundary(x)
          result = duplicate(x)
          result
        end

        class Missing < StandardError
        end

        #: (u32 x) -> u32
        def self.check(x)
          raise Missing if x == 0
          x
        end

        #: (u32 x) -> u32
        def self.checked(x)
          check(x)
        rescue Missing
          42
        end
      end
    end
  RUBY

  def compile(project, source = SOURCE)
    project.translate(['demo.rb'], sources: { 'demo.rb' => source })
  end

  def test_check_and_translate
    sources = { 'input.rb' => "module Demo\n  #: () -> u32\n  def self.answer = 42\nend" }
    program, functions = Kikyo.check(sources.keys, sources:)
    assert_instance_of Kikyo::Program, program
    assert_equal([:answer], functions.map { it.decl.name })

    translation = Kikyo.translate(sources.keys, sources:)
    assert_instance_of Kikyo::Translation, translation
    assert_equal([:answer], translation.functions.map { it.decl.name })
  end

  def test_c_ext_constructor_keeps_its_arena_across_calls
    project = Kikyo::Project.new(root: 'Demo', prefix: 'demo')
    translation = compile(project, <<~RUBY)
      module Demo
        class Counter
          # @rbs @values: Array[u32]

          # @kikyo c_ext
          #: (u32 value) -> void
          def initialize(value)
            @values = [value]
          end

          # @kikyo c_ext
          #: (u32 n) -> void
          def append(n)
            @values << n
          end

          # @kikyo c_ext
          #: (u32 i) -> u32
          def read(i) = @values[i]
        end
      end
    RUBY
    out = StringIO.new
    exports = translation.c_ext_bindings(out, register: 'register_demo')
    assert_equal({ 'counter_new' => 1, 'counter_append' => 2, 'counter_read' => 2 }, exports)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'demo.h'), translation.header('demo.h'))
      File.write(File.join(dir, 'demo.c'), translation.source('demo.rb', header: 'demo.h'))
      File.write(File.join(dir, 'ext.c'), <<~C)
        #include <ruby.h>
        #include "demo.h"
        #{out.string}
        void Init_native_demo(void) { register_demo(rb_define_module("NativeDemo")); }
      C
      File.write(File.join(dir, 'check.rb'), <<~RUBY)
        require_relative 'native_demo'
        a = NativeDemo.counter_new(41)
        b = NativeDemo.counter_new(20)
        100.times { |n| NativeDemo.counter_append(a, n) }
        GC.start
        GC.compact if GC.respond_to?(:compact)
        raise unless NativeDemo.counter_read(a, 0) == 41
        raise unless NativeDemo.counter_read(a, 100) == 99
        raise unless NativeDemo.counter_read(b, 0) == 20
      RUBY
      [[RbConfig.ruby, '-rmkmf', '-e', "create_makefile('native_demo')"], ['make'], [RbConfig.ruby, 'check.rb']].each do |args|
        log, status = Open3.capture2e(*args, chdir: dir)
        assert status.success?, log
      end
    end
  end

  def test_c_ext_exports
    project = Kikyo::Project.new(root: 'Demo', prefix: 'demo')
    translation = compile(project, <<~RUBY)
      module Demo
        # @kikyo c_ext
        #: (u32 x) -> u32
        def self.identity(x) = x

        #: () -> u32
        def self.hidden = 42
      end
    RUBY
    out = StringIO.new
    methods = translation.c_ext_bindings(out, prefix: 'native', register: 'register_demo')
    assert_equal({ 'identity' => 1 }, methods)
    assert_includes out.string, 'rb_define_module_function(mod, "identity", native_identity, 1)'
    refute_includes out.string, 'hidden'
    refute_includes translation.source('demo.rb', header: 'demo.h'), 'VALUE'
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'demo.h'), translation.header('demo.h'))
      File.write(File.join(dir, 'ext.c'), "#include <ruby.h>\n#include \"demo.h\"\n#{out.string}")
      includes = RbConfig::CONFIG.values_at('rubyhdrdir', 'rubyarchhdrdir').map { "-I#{it}" }
      _, err, status = Open3.capture3(CLANG, '-std=c99', '-fsyntax-only', *includes, 'ext.c', chdir: dir)
      assert status.success?, err
    end
  end

  def test_c_ext_grouped_arguments
    project = Kikyo::Project.new(root: 'Demo', prefix: 'demo')
    translation = compile(project, <<~RUBY)
      module Demo
        # @kikyo c_ext
        #: (u32 x, u32 y, u32 z) -> Array[u32]
        def self.triple(x, y, z) = [x, y, z]
      end
    RUBY
    out = StringIO.new
    arguments = { 'demo_triple' => [:y, { reader: 'read_pair', into: %i[z x] }] }
    results = { 'demo_u32_array_t*' => 'write_array' }
    methods = translation.c_ext_bindings(out, arguments:, runner: 'run', arena_results: results)
    assert_equal({ 'triple' => 2 }, methods)
    assert_includes out.string, 'NUM2UINT(args[0])'
    assert_includes out.string, 'args[1], &input2, &input0'
    assert_includes out.string, 'arena, input0, input1, input2)'
    assert_includes out.string, 'arena, output)'
    [%i[x y], %i[x x z], %i[x y unknown]].each do |invalid|
      error = assert_raises(Kikyo::Error) { translation.c_ext_bindings(out, arguments: { 'demo_triple' => invalid }) }
      assert_includes error.message, 'arguments must cover each parameter once'
    end
  end

  def test_c_ext_instance_method
    project = Kikyo::Project.new(root: 'Demo', prefix: 'demo')
    translation = compile(project, <<~RUBY)
      module Demo
        class Counter
          # @rbs @value: u32

          #: (u32 value) -> void
          def initialize(value)
            @value = value
          end

          # @kikyo c_ext
          #: (u32 n) -> bool
          def matches?(n) = @value == n
        end
      end
    RUBY
    out = StringIO.new
    error = assert_raises(Kikyo::Error) { translation.c_ext_bindings(out, runner: 'run') }
    assert_includes error.message, 'no receiver conversion for demo_counter_t'
    receivers = { 'demo_counter_t' => { reader: 'counter_get', arity: 1 } }
    assert_equal({ 'counter_matches' => 2 }, translation.c_ext_bindings(out, receivers:, runner: 'run'))
    assert_includes out.string, 'demo_counter_matches(instance, input0)'
    stack = StringIO.new
    translation.c_ext_bindings(stack, receivers: { 'demo_counter_t' => { reader: 'load_counter', writer: 'save_counter', arity: 1, by_value: true } })
    assert_includes stack.string, 'demo_counter_t instance = load_counter(value0);'
    assert_operator stack.string.index('demo_counter_matches(&instance, input0)'), :<, stack.string.index('save_counter(&instance);')
    assert_operator stack.string.index('save_counter(&instance);'), :<, stack.string.index('return output')
    receivers['demo_counter_t'][:writer] = 'save_counter'
    error = assert_raises(Kikyo::Error) { translation.c_ext_bindings(out, receivers:, runner: 'run') }
    assert_includes error.message, 'receiver writer requires by_value'
    assert_operator out.string.index('NUM2UINT(args[1])'), :<, out.string.index('counter_get(')
  end

  def test_c_ext_exports_require_runtime_and_conversion
    project = Kikyo::Project.new(root: 'Demo', prefix: 'demo')
    translation = compile(project, SOURCE.sub('#: (u32 ctx)', "# @kikyo c_ext\n    #: (u32 ctx)"))
    error = assert_raises(Kikyo::Error) { translation.c_ext_bindings(StringIO.new) }
    assert_includes error.message, 'requires a runtime runner'
    error = assert_raises(Kikyo::Error) { translation.c_ext_bindings(StringIO.new, runner: 'run') }
    assert_includes error.message, 'no result conversion'
  end

  def execute(dir, translation, body)
    File.write(File.join(dir, 'demo.h'), translation.header('demo.h'))
    File.write(File.join(dir, 'demo.c'), translation.source('demo.rb', header: 'demo.h'))
    File.write(File.join(dir, 'main.c'), "#include <demo.h>\nint main(void) {\n#{body}\n}\n")
    args = [CLANG, '-std=c99', '-Wall', '-Werror', '-I.', 'demo.c', 'main.c', '-o', 'demo']
    _, err, status = Open3.capture3(*args, chdir: dir)
    assert status.success?, err
    _, err, status = Open3.capture3('./demo', chdir: dir)
    assert status.success?, err
  end

  def test_integer_tuple_constant_and_setter_target
    source = <<~RUBY
      class Sink
        # @rbs @value: u32

        #: (u32 n) -> void
        def value=(n)
          @value = n + 1
        end
      end
      class Frame
        # @rbs!
        #   # @kikyo fields: first second
        #   type pair = [u8, u32]

        FIRST = 3 #: u8
        TIMING = [FIRST, FIRST * 100] #: pair
        # @rbs @sink: Sink
        # @rbs @first: u8

        #: () -> void
        def setup
          @first, @sink.value = TIMING
        end
      end
    RUBY
    project = Kikyo::Project.new(prefix: 'demo')
    translation = compile(project, source)
    Dir.mktmpdir do |dir|
      execute(dir, translation, <<~C)
        demo_sink_t sink = {0};
        demo_frame_t frame = {.sink = &sink};
        demo_frame_setup(&frame);
        assert(frame.first == 3 && sink.value == 301);
        return 0;
      C
    end
    assert_raises(Kikyo::Error) { compile(project, source.sub('[FIRST,', '[256,')) }
    assert_raises(Kikyo::Error) { compile(project, source.sub('[FIRST, FIRST * 100]', '[1]')) }
    assert_raises(Kikyo::Error) { compile(project, source.sub('@sink.value', '@sink.unknown')) }
  end

  def test_fixed_length_slice_from_tuple
    source = <<~RUBY
      module Rows
        # @rbs!
        #   # @kikyo fields: first second
        #   type pair = [u8, u8]

        #: (Array[u8] xs, usize offset, pair row) -> void
        def self.write(xs, offset, row)
          xs[offset, 2] = row
        end
      end
    RUBY
    project = Kikyo::Project.new(prefix: 'demo')
    translation = compile(project, source)
    Dir.mktmpdir do |dir|
      execute(dir, translation, <<~C)
        uint8_t data[] = {1, 2, 3, 4};
        demo_u8_array_t xs = {data, 4, 4};
        demo_rows_write(&xs, 1, (demo_rows_pair_t){7, 8});
        assert(xs.len == 4 && data[0] == 1 && data[1] == 7 && data[2] == 8 && data[3] == 4);
        return 0;
      C
    end
    error = assert_raises(Kikyo::Error) { compile(project, source.sub('offset, 2', 'offset, 3')) }
    assert_includes error.message, 'matching tuple'
  end

  def test_rotate_in_place
    translation = compile(Kikyo::Project.new(prefix: 'demo'), <<~RUBY)
      module Window
        #: (Array[u32] xs, i64 count) -> Array[u32]
        def self.shift(xs, count) = xs.rotate!(count)

        #: (Array[u32] xs) -> void
        def self.reverse_step(xs)
          xs.rotate!(-1)
        end
      end
    RUBY
    Dir.mktmpdir do |dir|
      execute(dir, translation, <<~C)
        uint32_t items[] = {0, 1, 2, 3, 4};
        demo_u32_array_t xs = {items, 5, 5};
        assert(demo_window_shift(&xs, 7) == &xs);
        assert(items[0] == 2 && items[4] == 1);
        demo_window_reverse_step(&xs);
        assert(items[0] == 1 && items[4] == 0);
        demo_window_shift(&xs, INT64_MIN);
        assert(items[0] == 3 && items[4] == 2);
        demo_window_shift(&xs, -10);
        assert(items[0] == 3 && items[4] == 2);
        xs.len = 4;
        demo_window_shift(&xs, 2);
        assert(items[0] == 0 && items[1] == 1 && items[2] == 3 && items[3] == 4);
        demo_u32_array_t empty = {0};
        assert(demo_window_shift(&empty, -1) == &empty);
        return 0;
      C
    end
  end

  def test_signed_division_rounds_down
    translation = compile(Kikyo::Project.new(prefix: 'demo'), <<~RUBY)
      module MathOps
        #: (i64 a, u32 b) -> i64
        def self.divide(a, b) = a / b
      end
    RUBY
    Dir.mktmpdir do |dir|
      execute(dir, translation, <<~C)
        assert(demo_math_ops_divide(-7, 3) == -3);
        assert(demo_math_ops_divide(-6, 3) == -2);
        assert(demo_math_ops_divide(7, 3) == 2);
        assert(demo_math_ops_divide(INT64_MIN, 1) == INT64_MIN);
        assert(demo_math_ops_divide(-1, UINT32_MAX) == -1);
        return 0;
      C
    end
  end

  def test_indexed_instance_preserves_aliases
    source = <<~RUBY
      # @kikyo fields: flag value
      class Cell
        # @rbs @value: u8
        # @rbs @flag: bool
      end

      class Grid
        # @rbs @items: Array[Cell?]

        #: (u32 i, Cell cell) -> void
        def []=(i, cell)
          @items[i] = cell
        end
      end

      module Client
        #: (Grid grid, Array[Cell] pool) -> u8
        def self.fill(grid, pool)
          grid[0] = cell = pool[0]
          cell[0] = true
          cell[1] = 42
          pool[0][1]
        end
      end
    RUBY
    project = Kikyo::Project.new(prefix: 'demo')
    translation = compile(project, source)
    Dir.mktmpdir do |dir|
      execute(dir, translation, <<~C)
        demo_cell_t cell = {0}, *slot = NULL, *ptr = &cell;
        demo_cell_array_t pool = {&ptr, 1, 1};
        demo_cell_optional_array_t slots = {&slot, 1, 1};
        demo_grid_t grid = {.items = &slots};
        demo_context_t ctx = {0};
        assert(demo_client_fill(&ctx, &ctx.arenas[0], &grid, &pool) == 42);
        demo_context_free(&ctx);
        assert(slot == &cell && slot->flag && slot->value == 42);
        return 0;
      C
    end
    assert_raises(Kikyo::Error) { compile(project, source.sub('flag value', 'value value')) }
    assert_raises(Kikyo::Error) { compile(project, source.sub('flag value', 'missing value')) }
    assert_raises(Kikyo::Error) { compile(project, source.sub('cell[1]', 'cell[2]')) }
    assert_raises(Kikyo::Error) { compile(project, source.sub('pool[0][1]', 'pool[0][2]')) }
  end

  def test_short_circuit_optional_assignment
    translation = compile(Kikyo::Project.new(prefix: 'demo'), <<~RUBY)
      class Reader
        # @rbs @calls: u32
        # @rbs @result: u32

        #: (u32? item) -> u32?
        def read(item)
          @calls += 1
          item
        end

        #: (bool ready, u32? item) -> void
        def tick(ready, item)
          if ready && (x = read(item))
            @result = x
          end
        end
      end
    RUBY
    Dir.mktmpdir do |dir|
      execute(dir, translation, <<~C)
        demo_reader_t reader = {.result = 7};
        demo_reader_tick(&reader, false, 42);
        assert(reader.calls == 0 && reader.result == 7);
        demo_reader_tick(&reader, true, UINT64_MAX);
        assert(reader.calls == 1 && reader.result == 7);
        demo_reader_tick(&reader, true, 0);
        assert(reader.calls == 2 && reader.result == 0);
        return 0;
      C
    end
  end

  def test_instance_buffer_methods
    translation = compile(Kikyo::Project.new(prefix: 'demo'), <<~RUBY)
      class Buffer
        # @rbs @sum: u32

        #: () -> void
        def clear
          @sum = 0
        end

        #: (u32 item) -> void
        def <<(item)
          @sum += item
        end

        #: (u32 index, u32 item) -> void
        def []=(index, item)
          @sum += index * item
        end
      end

      module Client
        #: (Buffer buffer) -> void
        def self.fill(buffer)
          buffer.clear
          buffer << 7
          buffer << 8
          buffer[2] = 4
        end
      end
    RUBY
    Dir.mktmpdir do |dir|
      execute(dir, translation, <<~C)
        demo_buffer_t buffer = {.sum = 42};
        demo_client_fill(&buffer);
        assert(buffer.sum == 23);
        return 0;
      C
    end
  end

  def test_constant_table_index_assigns_once_and_preserves_order
    translation = compile(Kikyo::Project.new(prefix: 'demo'), <<~RUBY)
      class Wave
        # @rbs @step: u32
        # @rbs @values: Array[u32]
        VALUES = [2, 4, 8, 16] #: Array[u32]

        #: (u32 a, u32 b) -> u32
        def pair(a, b) = a * 10 + b

        #: () -> u32
        def sample
          n = @step + VALUES[@step = (@step + 1) & 3] #: u32
          n + pair(@step, @values[@step = (@step + 1) & 3])
        end
      end
    RUBY
    Dir.mktmpdir do |dir|
      execute(dir, translation, <<~C)
        demo_u32_array_t values = {(uint32_t[]){2, 4, 8, 16}, 4, 4};
        demo_wave_t wave = {.values = &values};
        assert(demo_wave_sample(&wave) == 22 && wave.step == 2);
        assert(demo_wave_sample(&wave) == 50 && wave.step == 0);
        return 0;
      C
    end
  end

  def test_default_arguments_run_on_concrete_receiver
    translation = compile(Kikyo::Project.new(prefix: 'demo'), <<~RUBY)
      class Counter
        # @rbs @n: u32

        #: () -> u32
        def advance
          @n += 1
          @n
        end

        #: (u32 a, u32 b) -> u32
        def sum(a = advance, b = a + advance) = a + b
      end

      class Child < Counter
        #: (u32 a, u32 b) -> u32
        def sum(a = 2, b = 3) = super + 10
      end

      module Client
        #: (Counter x) -> u32
        def self.all(x) = x.sum

        #: (Counter x) -> u32
        def self.one(x) = x.sum(4)

        #: (Counter x) -> u32
        def self.none(x) = x.sum(5, 6)
      end
    RUBY
    Dir.mktmpdir do |dir|
      execute(dir, translation, <<~C)
        demo_counter_t counter = {0};
        demo_child_t child = {0};
        demo_counter_ref_t a = {.tag = DEMO_COUNTER_REF_COUNTER, .as.counter = &counter};
        demo_counter_ref_t b = {.tag = DEMO_COUNTER_REF_CHILD, .as.child = &child};
        assert(demo_client_all(a) == 4 && counter.n == 2);
        assert(demo_client_one(a) == 11 && counter.n == 3);
        assert(demo_client_none(a) == 11 && counter.n == 3);
        assert(demo_client_all(b) == 15 && child.n == 0);
        assert(demo_client_one(b) == 17 && child.n == 0);
        return 0;
      C
    end
  end

  def test_inheritance_and_closed_dispatch
    translation = compile(Kikyo::Project.new(prefix: 'demo'), <<~RUBY)
      class Base
        # @rbs @value: u32

        #: (u32 value) -> void
        def initialize(value)
          @value = value
        end

        #: (u32 n) -> u32
        def add(n) = n + offset

        #: (u32 n) -> u32
        def [](n) = add(n)

        #: () -> u32
        def offset = @value

        #: (u32 n) -> void
        def put(n)
          @value = n
        end
      end

      class Child < Base
        #: (u32 n) -> u32
        def add(n) = super + 2

        #: () -> u32
        def offset = super() + 1

        #: (u32 n) -> void
        def put(n)
          super(n + 3)
        end
      end

      module Client
        #: (Child x) -> u32
        def self.direct(x) = x.add(4)

        #: (Base x) -> u32
        def self.dynamic(x) = x.add(4)

        #: (Base x) -> u32
        def self.index(x) = x[4]

        #: (Base x) -> u32
        def self.twice(x) = x.add(1) + x.add(2)

        #: (Base x) -> void
        def self.write(x)
          x.put(8)
        end

        #: (Child x) -> u32
        def self.pass(x) = dynamic(x)

        #: (Base x) -> u32
        def self.narrow(x)
          return x.add(2) if x.is_a?(Child)
          0
        end
      end
    RUBY
    c = translation.source('demo.rb', header: 'demo.h')
    assert_includes c, 'return demo_child_add(x, 4);'
    assert_includes c, 'return demo_base_ref_dispatch_add(x, 4);'
    assert_includes c, 'demo_child_add(x.as.child, 2)'
    assert_equal 1, c.scan('uint32_t demo_base_ref_dispatch_add(').size
    assert_includes c, 'demo_base_ref_dispatch_at(x, 4)'
    assert_equal 3, c.scan('switch (receiver.tag)').size
    Dir.mktmpdir do |dir|
      execute(dir, translation, <<~C)
        demo_base_t base;
        demo_child_t child;
        demo_base_init(&base, 10);
        demo_child_init(&child, 10);
        demo_base_ref_t a = {.tag = DEMO_BASE_REF_BASE, .as.base = &base};
        demo_base_ref_t b = {.tag = DEMO_BASE_REF_CHILD, .as.child = &child};
        assert(demo_client_direct(&child) == 17);
        assert(demo_client_dynamic(a) == 14);
        assert(demo_client_dynamic(b) == 17);
        assert(demo_client_index(a) == 14 && demo_client_index(b) == 17);
        assert(demo_client_pass(&child) == 17);
        assert(demo_client_narrow(a) == 0);
        assert(demo_client_narrow(b) == 15);
        demo_client_write(a);
        demo_client_write(b);
        assert(base.value == 8 && child.value == 11);
        assert(demo_client_twice(b) == 31);
        return 0;
      C
    end
  end

  def test_standard_runtime
    translation = compile(Kikyo::Project.new(prefix: 'demo', root: 'Demo'))
    Dir.mktmpdir do |dir|
      execute(dir, translation, <<~C)
        demo_context_t ctx = {0};
        demo_arena_t* arena = &ctx.arenas[0];
        assert(demo_calc_first(&ctx, arena, 9) == 9);
        assert(ctx.arenas[1].head == NULL);
        demo_u32_array_t* a = demo_calc_sorted(&ctx, arena, 9);
        assert(a->len == 2 && a->items[0] == 1 && a->items[1] == 9);
        assert(demo_calc_cached(&ctx, arena, 10) == 10);
        assert(demo_calc_checked(&ctx, arena, 0) == 42);
        assert(demo_calc_checked(&ctx, arena, 7) == 7);
        demo_u32_array_array_t* result = demo_calc_run_arena_boundary(&ctx, arena, 21);
        assert(result->len == 2 && result->items[0] == result->items[1]);
        assert(result->items[0]->items[0] == 21);
        demo_context_free(&ctx);
      C
    end
  end

  def test_standard_runtime_copies_nil_across_arena_boundary
    translation = compile(Kikyo::Project.new(prefix: 'demo', root: 'Demo'), <<~RUBY)
      module Demo
        class Node
          attr_reader :values #: Array[u32]?

          #: () -> void
          def initialize
            @values = nil
          end
        end

        # @kikyo arena_boundary
        #: () -> Array[Node?]
        def self.nodes
          node = Node.new
          [nil, node, node]
        end

        #: () -> Array[Node?]
        def self.run
          result = nodes
          result
        end
      end
    RUBY
    Dir.mktmpdir do |dir|
      execute(dir, translation, <<~C)
        demo_context_t ctx = {0};
        bool fresh = true;
        assert(demo_context_copy(&ctx, &ctx.arenas[0], NULL, sizeof(demo_node_t), &fresh) == NULL);
        assert(!fresh && ctx.copies == NULL);
        demo_node_optional_array_t* result = demo_run(&ctx, &ctx.arenas[0]);
        assert(result->len == 3 && result->items[0] == NULL);
        assert(result->items[1] != NULL && result->items[1]->values == NULL);
        assert(result->items[1] == result->items[2]);
        demo_context_free(&ctx);
      C
    end
  end

  def test_project_isolation
    a = compile(Kikyo::Project.new(prefix: 'one', root: 'Demo'))
    b = compile(Kikyo::Project.new(prefix: 'two', root: 'Demo::Calc'))
    assert_includes a.header('one.h'), 'one_u32_array_t* one_calc_pair(one_context_t* ctx, one_arena_t* arena, uint32_t ctx_)'
    assert_includes b.header('two.h'), 'two_u32_array_t* two_pair(two_context_t* ctx, two_arena_t* arena, uint32_t ctx_)'
    refute_match(/naraku|ink_|two_/, a.source('demo.rb', header: 'one.h') + a.header('one.h'))
    assert_raises(ArgumentError) { Kikyo::Project.new(prefix: 'bad-name') }
  end

  def test_scalar_translation_without_headers_or_runtime
    project = Kikyo::Project.new(prefix: 'foo', root: 'Demo', clang: 'no-header-reader')
    translation = compile(project, <<~RUBY)
      module Demo
        #: (u32 x) -> u32
        def self.identity(x) = x
      end
    RUBY
    refute_includes translation.header('demo.h'), 'foo_context'
    Dir.mktmpdir { |dir| execute(dir, translation, 'return foo_identity(5) == 5 ? 0 : 1;') }
  end

  def test_clear_uses_the_same_code_for_both_runtimes
    source = <<~RUBY
      module Demo
        #: () -> usize
        def self.reset
          values = [1] #: Array[u32]
          values.clear
          values.size
        end
      end
    RUBY
    embedded = Kikyo::Runtime.standard(prefix: 'demo')
    external = Kikyo::Runtime.external(prefix: 'demo', header: 'host.h')
    builds = [embedded, external].map do |runtime|
      compile(Kikyo::Project.new(prefix: 'demo', root: 'Demo', runtime:), source)
    end
    assert_equal(*builds.map { it.source('demo.rb', header: 'demo.h') })
    Dir.mktmpdir do |dir|
      execute(dir, builds.first, <<~C)
        demo_context_t ctx = {0};
        demo_u32_array_t values = {0};
        demo_u32_array_push(&ctx, &ctx.arenas[0], &values, 42);
        uint32_t *items = values.items;
        demo_u32_array_clear(&ctx, &values);
        if (values.len || !values.cap || items != values.items) return 1;
        demo_context_free(&ctx);
        return 0;
      C
    end
  end

  def test_custom_allocator_with_embedded_context
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'allocator.h.erb')
      File.write(path, <<~C)
        typedef size_t <%= arena %>_mark_t;
        typedef struct { size_t used; <%= arena %>_alignment_t slots[4]; } <%= arena %>_t;
        static inline size_t <%= arena %>_mark(<%= arena %>_t *a) { return a->used; }
        static inline void <%= arena %>_release(<%= arena %>_t *a, size_t mark) { a->used = mark; }
        static inline void *<%= arena %>_alloc(<%= arena %>_t *a, size_t n) {
          return n <= sizeof(a->slots[0]) && a->used < 4 ? &a->slots[a->used++] : NULL;
        }
        static inline void *<%= arena %>_grow(<%= arena %>_t *a, void *items, size_t old, size_t n) {
          void *p = <%= arena %>_alloc(a, n);
          if (p && old) memcpy(p, items, old);
          return p;
        }
      C
      runtime = Kikyo::Runtime.standard(prefix: 'pool', allocator: path)
      project = Kikyo::Project.new(prefix: 'demo', root: 'Demo', runtime:)
      build = compile(project, <<~RUBY)
        module Demo
          #: (Array[u32] values) -> void
          def self.add(values)
            values << 7
          end
        end
      RUBY
      execute(dir, build, <<~C)
        pool_context_t ctx = {0};
        pool_arena_t *a = &ctx.arenas[0];
        demo_u32_array_t values = {0};
        demo_add(&ctx, a, &values);
        if (a->used != 1 || values.items[0] != 7) return 1;
        pool_context_frame_t frame;
        pool_context_enter(&ctx, &frame, a);
        pool_context_alloc(&ctx, a, 1);
        pool_context_leave(&ctx, &frame);
        if (a->used != 1) return 2;
        pool_context_free(&ctx);
        return a->used != 0;
      C
    end
  end

  def test_external_runtime
    Dir.mktmpdir do |dir|
      rt = Kikyo::Runtime.external(prefix: 'lib', context: 'pool', header: 'runtime.h')
      project = Kikyo::Project.new(prefix: 'foo', root: 'Demo', include_dirs: [dir], runtime: rt)
      translation = compile(project, <<~RUBY)
        module Demo
          #: () -> Array[u32]
          def self.empty = []
        end
      RUBY
      path = File.join(dir, 'runtime.h')
      File.write(path, <<~C)
        #include <stddef.h>
        typedef struct { int unused; } lib_pool_t;
        typedef struct { int unused; } lib_arena_t;
        void lib_pool_grow(lib_pool_t*, lib_arena_t*, void**, size_t*, size_t, size_t);
      C
      assert_includes assert_raises(Kikyo::Error) { translation.verify! }.message, 'lib_pool_alloc'
      File.open(path, 'a') { it.puts 'void* lib_pool_alloc(lib_pool_t*, lib_arena_t*, size_t);' }
      assert_same translation, translation.verify!
    end
  end

  def test_caller_allocated_state
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'demo.h')
      header = <<~C
        /**
         * @kikyo init: !zero
         * @kikyo destroy: demo_destroy
         */
        typedef struct { int field; } demo_state_t;
        void demo_destroy(demo_state_t* state);
      C
      read = lambda do |source|
        File.write(path, source)
        project = Kikyo::Project.new(prefix: 'demo', include_dirs: [dir])
        project.api(header: 'demo.h', prefix: 'demo', namespace: 'Demo')
      end
      api = read.call(header)
      assert api.headers.opaque?('demo_state_t')
      emitter = Kikyo::CExt.new(api, owners: { 'demo_state_t' => 'wrapper_state' })
      out = StringIO.new
      state = emitter.objects.fetch(0)
      state.definition(out, 'wrapper_state')
      state.register(out, 'wrapper_state', 'mDemo', allocatable: false)
      emitter.function(out, 'demo_destroy', wrapper: 'c_destroy')
      assert_includes out.string, 'demo_state_t state;'
      assert_includes out.string, 'destroy(&data->state);'
      assert_includes out.string, 'rb_define_alloc_func'
      assert_includes out.string, 'wrapper_state_destroy(wrapper_state_data(state), demo_destroy);'
      named = "#include <stddef.h>\n#{header.sub('!zero', 'demo_init')}void demo_init(demo_state_t* state, size_t count);"
      emitter = Kikyo::CExt.new(read.call(named), owners: { 'demo_state_t' => 'wrapper_state' })
      out = StringIO.new
      state = emitter.objects.fetch(0)
      state.definition(out, 'wrapper_state')
      state.register(out, 'wrapper_state', 'mDemo', allocatable: true)
      assert_equal 1, emitter.function(out, 'demo_init', wrapper: 'c_init')
      assert_includes out.string, 'rb_undef_alloc_func'
      assert_includes out.string, 'demo_init(&state_data->state, arg0);'
      assert_includes out.string, 'data->destroyed = false;'
      assert_raises(Kikyo::CApi::Headers::Error) { read.call(named.sub('void demo_init', 'int demo_init')) }
      assert_raises(Kikyo::CApi::Headers::Error) { read.call(named.sub('demo_init(demo_', 'demo_init(const demo_')) }
      plain = read.call(header.sub('@kikyo destroy: demo_destroy', ''))
      out = StringIO.new
      Kikyo::CExt.new(plain).objects.fetch(0).definition(out, 'wrapper_state')
      assert_includes out.string, 'RUBY_DEFAULT_FREE'
      refute_includes out.string, 'destroyed'
      assert_raises(Kikyo::CApi::Headers::Error) { read.call(header.sub('!zero', 'zero')) }
      assert_raises(Kikyo::CApi::Headers::Error) { read.call(header.sub('@kikyo init: !zero', '')) }
      assert_raises(Kikyo::CApi::Headers::Error) { read.call(header.sub('struct { int field; }', 'struct demo_state')) }
      assert_raises(Kikyo::CApi::Headers::Error) { read.call(header.sub('demo_state_t*', 'const demo_state_t*')) }
      assert_raises(Kikyo::CApi::Headers::Error) { read.call(header.sub('destroy: demo_destroy', 'free: demo_destroy')) }
    end
  end

  def test_retained_initializer_arguments
    Dir.mktmpdir do |dir|
      header = <<~C
        typedef struct demo_source demo_source_t;
        typedef struct { int flag; } demo_options_t;
        /** @kikyo init: demo_init */
        typedef struct { int field; } demo_state_t;
        /** @kikyo retain: source, options */
        void demo_init(demo_state_t* state, const demo_source_t* source, const demo_options_t* options);
      C
      project = Kikyo::Project.new(prefix: 'demo', include_dirs: [dir])
      read = lambda do |source|
        File.write(File.join(dir, 'demo.h'), source)
        project.api(header: 'demo.h', prefix: 'demo', namespace: 'Demo')
      end
      %w[state missing source].each do |name|
        assert_raises(Kikyo::CApi::Headers::Error) { read.call(header.sub('retain: source, options', "retain: source, #{name}")) }
      end
      assert_raises(Kikyo::CApi::Headers::Error) { read.call(header.sub('const demo_options_t*', 'int')) }
      assert_raises(Kikyo::CApi::Headers::Error) { read.call(header.sub('demo_init */', '!zero */')) }
      emitter = Kikyo::CExt.new(read.call(header), owners: { 'demo_source_t' => 'source_owner', 'demo_state_t' => 'state_owner' })
      out = StringIO.new
      assert_raises(Kikyo::CApi::Unsupported) { emitter.function(out, 'demo_init', wrapper: 'c_init') }
      emitter.retained_input('demo_options_t', storage: 'options_data_t', convert: 'bind_options', mark: 'mark_options')
      emitter.objects.fetch(0).definition(out, 'state_owner')
      assert_equal 2, emitter.function(out, 'demo_init', wrapper: 'c_init')
      assert_includes out.string, 'rb_gc_mark(data->retained_source);'
      assert_includes out.string, 'mark_options(&data->retained_options);'
      assert_includes out.string, 'bind_options(options, &state_data->retained_options)'
      assert_operator out.string.index('bind_options('), :<, out.string.index('source_owner_get(source)')
      assert_includes out.string, 'demo_init(&state_data->state, arg0, arg1);'
    end
  end

  def test_retained_strings_and_nullable_owners
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'demo.h'), <<~C)
        #include <stddef.h>
        #include <stdint.h>
        typedef struct demo_source demo_source_t;
        /** @kikyo init: demo_init */
        typedef struct { int field; } demo_state_t;
        /**
         * @kikyo retain: source, bytes
         * @kikyo nullable: source
         */
        void demo_init(demo_state_t* state, demo_source_t* source, const uint8_t* bytes, size_t len, size_t count);
      C
      api = Kikyo::Project.new(prefix: 'demo', include_dirs: [dir]).api(header: 'demo.h', prefix: 'demo', namespace: 'Demo')
      emitter = Kikyo::CExt.new(api, owners: { 'demo_source_t' => 'source_owner', 'demo_state_t' => 'state_owner' })
      out = StringIO.new
      emitter.objects.fetch(0).definition(out, 'state_owner')
      assert_equal 3, emitter.function(out, 'demo_init', wrapper: 'c_init')
      assert_includes out.string, 'rb_gc_mark(data->retained_bytes);'
      assert_includes out.string, 'state_data->retained_bytes = rb_str_new_frozen(bytes);'
      assert_includes out.string, 'const uint8_t* arg1 = (const uint8_t*)RSTRING_PTR(state_data->retained_bytes);'
      assert_includes out.string, 'demo_source_t* arg0 = NIL_P(source) ? NULL : source_owner_get(source);'
      assert_includes out.string, 'demo_init(&state_data->state, arg0, arg1, arg1_len, arg2);'
    end
  end

  def test_c_ext_nested_sequences
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'demo.h'), <<~C)
        #include <stddef.h>
        #include <stdint.h>
        typedef struct { uint32_t code; } demo_item_t;
        typedef struct {
          const uint8_t* name;
          size_t name_len;
          const demo_item_t* items;
          size_t items_len;
          demo_item_t fallback;
          size_t offset;
        } demo_entry_t;
        const demo_entry_t* demo_entries(size_t* out_len);
        void demo_select(const uint32_t* keys, size_t keys_len, const demo_item_t** out_items, size_t* out_len);
        typedef struct { const uint32_t* raw; size_t unrelated; } demo_unknown_t;
        demo_unknown_t demo_unknown(void);
        typedef struct { size_t written; } demo_result_t;
        demo_result_t demo_write(uint8_t* out_bytes, size_t cap);
      C
      project = Kikyo::Project.new(prefix: 'demo', include_dirs: [dir])
      api = project.api(header: 'demo.h', prefix: 'demo', namespace: 'Demo')
      emitter = Kikyo::CExt.new(api)
      out = StringIO.new
      assert_raises(Kikyo::CApi::Unsupported) { emitter.function(out, 'demo_select', wrapper: 'c_select') }
      arrays = Kikyo::CExt.new(api)
      arrays.array_input('uint32_t')
      assert_equal 1, arrays.function(out, 'demo_select', wrapper: 'c_select')
      assert_includes out.string, 'demo_select(arg0, arg0_len, &output0, &output0_len)'
      assert_includes out.string, 'ALLOCV_END(arg0_store)'
      assert_includes out.string, 'rb_obj_freeze(output0_array)'
      assert_equal 0, emitter.function(out, 'demo_entries', wrapper: 'c_entries')
      assert_equal 1, emitter.function(out, 'demo_write', wrapper: 'c_write')
      assert_includes out.string, 'rb_str_new('
      assert_includes out.string, 'rb_intern("items")'
      assert_includes out.string, 'rb_intern("fallback")'
      assert_includes out.string, 'rb_intern("offset")'
      refute_includes out.string, 'rb_intern("name_len")'
      refute_includes out.string, 'rb_intern("items_len")'
      assert_includes out.string, 'rb_str_set_len'
      assert_raises(Kikyo::CApi::Unsupported) { emitter.function(out, 'demo_unknown', wrapper: 'c_unknown') }
      File.write(File.join(dir, 'demo.c'), "#include <ruby.h>\n#include \"demo.h\"\n#{out.string}")
      includes = RbConfig::CONFIG.values_at('rubyhdrdir', 'rubyarchhdrdir').map { "-I#{it}" }
      _, err, status = Open3.capture3(CLANG, '-std=c99', '-fsyntax-only', *includes, 'demo.c', chdir: dir)
      assert status.success?, err
    end
  end

  def test_invalid_ownership_annotations
    Dir.mktmpdir do |dir|
      header = <<~C
        /** @kikyo free: demo_free */
        typedef struct demo_handle demo_handle_t;
        void demo_free(demo_handle_t* handle);
        /**
         * @kikyo owned: out_child
         * @kikyo keep: out_child, parent
         */
        void demo_make(demo_handle_t* parent, demo_handle_t** out_child);
      C
      read = lambda do |source|
        File.write(File.join(dir, 'demo.h'), source)
        project = Kikyo::Project.new(prefix: 'demo', include_dirs: [dir])
        project.api(header: 'demo.h', prefix: 'demo', namespace: 'Demo')
      end
      emitter = Kikyo::CExt.new(read.call(header), owners: { 'demo_handle_t' => 'demo_handle' })
      out = StringIO.new
      assert_equal 1, emitter.function(out, 'demo_make', wrapper: 'c_make')
      assert_includes out.string, 'demo_handle_new_owner()'
      assert_includes out.string, 'rb_ivar_set'
      assert_raises(Kikyo::CApi::Headers::Error) { read.call(header.sub('** out_child', '* out_child')) }
      assert_raises(Kikyo::CApi::Headers::Error) { read.call(header.sub('out_child, parent', 'out_child, unknown')) }
      assert_raises(Kikyo::CApi::Headers::Error) { read.call(header.sub('owned: out_child', 'owned: out_unknown')) }
    end
  end

  def test_header_directives
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'demo.h')
      File.write(path, <<~C)
        #include <stddef.h>
        #include <stdint.h>
        #define DEMO_SIZE 4
        /** @kikyo opaque */
        typedef struct { uint32_t private_data; } demo_state_t;
        typedef struct { uint32_t x; } demo_point_t;
        /** @kikyo fixed: out_values, DEMO_SIZE */
        size_t demo_read(uint32_t* out_values);
        /** @kikyo buffer: a, b, DEMO_SIZE */
        void demo_pair(const uint32_t* a, size_t a_len, const uint32_t* b, size_t b_len);
        /** @kikyo discard: out_item, out_count */
        void demo_refresh(uint32_t id, const demo_point_t** out_item, size_t* out_count);
        /** @kikyo skip: C only */
        void demo_reset(demo_state_t* state);
      C
      read = lambda do
        project = Kikyo::Project.new(prefix: 'demo', include_dirs: [dir])
        project.api(header: 'demo.h', prefix: 'demo', namespace: 'Demo')
      end
      api = read.call
      assert api.headers.opaque?('demo_state_t')
      assert_empty Kikyo::CExt.new(api).objects
      refute api.headers.opaque?('demo_point_t')
      emitter = Kikyo::CExt.new(api)
      lines = Kikyo::CCode::Lines.new
      emitter.object_input(lines, 'demo_point_t', variable: 'pt', source: 'obj', field: 'get', members: ['x'])
      assert_includes lines.to_s, '.x = NUM2UINT(get(obj, "x")),'
      assert_raises(KeyError) do
        emitter.object_input(lines, 'demo_point_t', variable: 'pt', source: 'obj', field: 'get', members: ['z'])
      end
      assert_equal 'DEMO_SIZE', api.function('demo_read').outputs.first.fixed
      assert_equal ['C only'], api.headers.annotations('demo_reset')['skip']
      assert_raises(Kikyo::CApi::Unsupported) { Kikyo::CExt.new(api).function(StringIO.new, 'demo_reset', wrapper: 'reset') }
      out = StringIO.new
      assert_equal 1, Kikyo::CExt.new(api).function(out, 'demo_refresh', wrapper: 'refresh')
      assert_includes out.string, 'demo_refresh(arg0, &ignored0, &ignored1)'
      header = File.read(path)
      ['demo_point_t** out_item', 'const demo_point_t* out_item'].each do |invalid|
        File.write(path, header.sub('const demo_point_t** out_item', invalid))
        assert_raises(Kikyo::CApi::Headers::Error) { read.call }
      end
      File.write(path, header.sub('discard: out_item, out_count', 'discard: out_item'))
      assert_raises(Kikyo::CApi::Headers::Error) { read.call }
      ['a, a', 'a, missing', 'a, b_len'].each do |params|
        File.write(path, header.sub('buffer: a, b', "buffer: #{params}"))
        assert_raises(Kikyo::CApi::Headers::Error) { read.call }
      end
      File.write(path, header.sub('fixed: out_values', 'fixed: out_missing'))
      error = assert_raises(Kikyo::CApi::Headers::Error) { read.call }
      assert_includes error.message, 'demo_read'
    end
  end

  def test_imported_function_and_binding
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'math_api.h'), <<~C)
        #include <stdint.h>
        static inline uint32_t math_twice(uint32_t x) { return 2 * x; }
      C
      project = Kikyo::Project.new(prefix: 'demo', root: 'Demo', include_dirs: [dir])
      translation = compile(project, <<~RUBY)
        module Demo
          # @kikyo c_header: math_api.h, c_prefix: math
          module Math
          end
          #: (u32 x) -> u32
          def self.double(x) = Math.twice(x)
        end
      RUBY
      execute(dir, translation, 'return demo_double(5) == 10 ? 0 : 1;')
      report = StringIO.new
      translation.report(report)
      assert_includes report.string, 'Demo::Math.twice(x)'
      assert_includes report.string, 'uint32_t demo_double(uint32_t x)'
      api = project.api(header: 'math_api.h', prefix: 'math', namespace: 'Demo::Math')
      out = StringIO.new
      assert_equal 1, Kikyo::CExt.new(api).function(out, 'math_twice', wrapper: 'c_twice')
      assert_includes out.string, 'UINT2NUM(math_twice(arg0))'
    end
  end
end
