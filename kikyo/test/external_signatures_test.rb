# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require_relative '../lib/kikyo'

class ExternalSignaturesTest < Minitest::Test
  def compile(rb, sig, replacement: nil, skip_undeclared: false)
    sources = { 'input.rb' => rb, 'input.rbs' => sig, 'overlay.rb' => replacement }
    project = Kikyo::Project.new(prefix: 't', signatures: ['input.rbs'], skip_undeclared:,
                                 overlays: replacement ? ['overlay.rb'] : [])
    project.compile(['input.rb'], sources:)
  end

  def test_extern_rejects_modules
    sig = <<~RBS
      %a{kikyo:extern}
      %a{kikyo:c_header display.h}
      %a{kikyo:c_prefix display}
      module Display
      end
    RBS
    error = assert_raises(Kikyo::Error) { compile('', sig) }
    assert_includes error.message, 'invalid @kikyo directive: extern'
  end

  def test_recursion_requires_project_opt_in
    sources = {
      'input.rb' => "class Counter\n def count(n) = n == 0 ? 0 : count(n - 1)\nend",
      'input.rbs' => "class Counter\n def count: (u32 n) -> u32\nend",
    }
    options = { prefix: 't', signatures: ['input.rbs'] }
    error = assert_raises(Kikyo::Error) { Kikyo::Project.new(**options).compile(['input.rb'], sources:) }
    assert_includes error.message, 'a recursion'
    project = Kikyo::Project.new(**options, allow_recursion: true)
    c = project.compile(['input.rb'], sources:).verify!.source('input.rb', header: 't.h')
    assert_equal 2, c.scan('t_counter_count(').size

    sources['input.rb'] = sources['input.rb'].sub('class Counter', "class Counter\n def items = [1]")
    sources['input.rbs'] = sources['input.rbs'].sub('class Counter', "class Counter\n def items: () -> Array[u32]")
    project.compile(['input.rb'], sources:).verify!
    sources['input.rb'] = sources['input.rb'].sub('items = [1]', 'items = [count(1)]')
    error = assert_raises(Kikyo::Error) { project.compile(['input.rb'], sources:) }
    assert_includes error.message, 'recursive programs cannot use arenas'

    sources['input.rb'] = sources['input.rb'].sub('items = [count(1)]', "items = [leaf]\n def leaf = 1").sub('? 0 :', '? leaf :')
    sources['input.rbs'] = sources['input.rbs'].sub('class Counter', "class Counter\n def leaf: () -> u32")
    project.compile(['input.rb'], sources:).verify!
  end

  def test_void_entry_point_can_allocate_after_recursing_on_self
    project = Kikyo::Project.new(prefix: 't', allow_recursion: true)
    rb = <<~RUBY
      class Counter
        # @rbs @values: Array[u32]

        #: (u32 n) -> void
        def count(n)
          count(n - 1) if n > 0
        end

        #: () -> void
        def start
          count(2)
          @values = [1]
        end
      end
    RUBY
    project.compile(['input.rb'], sources: { 'input.rb' => rb }).verify!
  end

  def test_recursive_array_growth_uses_the_callers_arena
    project = Kikyo::Project.new(prefix: 't', allow_recursion: true)
    rb = <<~RUBY
      class Counter
        # @rbs @values: Array[u32]

        #: (u32 n) -> void
        def count(n)
          @values << n
          count(n - 1) if n > 0
        end
      end
    RUBY
    build = project.compile(['input.rb'], sources: { 'input.rb' => rb }).verify!
    c = build.source('input.rb', header: 't.h')
    assert_includes c, 't_u32_array_push(ctx, arena,'
    assert_includes c, 't_counter_count(ctx, arena, self,'
    refute_includes c, 'scratch'
  end

  def test_initialize_and_init_can_coexist
    rb = <<~RUBY
      class Example
        def initialize
          init
        end

        def init
        end

        def pair(a, b)
          return b, a
        end
      end
    RUBY
    sig = <<~RBS
      class Example
        %a{kikyo:fields first second}
        type pair = [u32, u32]
        def initialize: () -> void
        def init: () -> void
        def pair: (u32 a, u32 b) -> pair
      end
    RBS
    c = compile(rb, sig).verify!.source('input.rb', header: 't.h')
    assert_includes c, 'void t_example_initialize('
    assert_includes c, 'void t_example_init('
    assert_includes c, '.first = b, .second = a'
  end

  def test_super_initializes_fields_before_the_first_read
    rb = <<~RUBY
      class Parent
        def initialize
          @next = @count = nil
        end
      end
      class Child < Parent
        def initialize
          super
          @count = 3
        end
      end
    RUBY
    sig = <<~RBS
      class Parent
        @next: nil
        @count: nil
        def initialize: () -> void
      end
      class Child < Parent
        @count: u32
        def initialize: () -> void
      end
    RBS
    assert_includes compile(rb, sig).verify!.source('input.rb', header: 't.h'), 'self->count = 3;'
    assert_raises(Kikyo::Error) { compile(rb.sub('@count = 3', '@count = @count + 1'), sig) }
  end

  def test_defaults_with_explicit_arguments
    rb = <<~RUBY
      class Counter
        def add(n = dynamic_default) = n + 1
        def next_value = add(2)
      end
    RUBY
    sig = <<~RBS
      class Counter
        def add: (u32 n) -> u32
        def next_value: () -> u32
      end
    RBS
    c = compile(rb, sig).verify!.source('input.rb', header: 't.h')
    refute_includes c, 'dynamic_default'
    error = assert_raises(Kikyo::Error) { compile(rb.sub('add(2)', 'add'), sig) }
    assert_includes error.message, 'unknown method dynamic_default'
  end

  def test_external
    rb = <<~RUBY
      class X
        N = 1
        def sum(n)
          x = 0
          x = n
          @total + x + N
        end
        def dynamic(*args) = send(*args)
      end
    RUBY
    sig = <<~RBS
      class X
        type word = u32
        @total: word
        N: word
        %a{kikyo:cext}
        %a{kikyo:local x word}
        def sum: (word n) -> word
        %a{kikyo:skip}
        def dynamic: (*untyped) -> untyped
      end
    RBS
    translation = compile(rb, sig)
    assert_equal [:sum], translation.cext_exports.map(&:name)
    assert_includes translation.source('input.rb', header: 't.h'), 'uint32_t x = 0;'
  end

  def test_skip_undeclared_for_selected_paths
    project = Kikyo::Project.new(prefix: 't', signatures: ['input.rbs'], skip_undeclared: ['upstream.rb'])
    sources = {
      'input.rbs' => "class X\ndef read: () -> u32\nend",
      'upstream.rb' => 'class X; def read = helper; def ignored = send(:dynamic); end',
      'support.rb' => <<~RUBY,
        class X
          # @rbs @value: u32

          #: () -> u32
          def helper
            n = 1 #: u32
            @value + n
          end
        end
      RUBY
    }
    paths = %w[upstream.rb support.rb]
    translation = project.compile(paths, sources:)
    translation.verify!
    assert_includes translation.source('upstream.rb', header: 't.h'), 't_x_helper(self)'
    assert_includes translation.source('support.rb', header: 't.h'), 'uint32_t n = 1;'

    sources['support.rb'] = 'class X; def helper = 1; end'
    error = assert_raises(Kikyo::Error) { project.compile(paths, sources:) }
    assert_match(/support.rb:1: the method helper needs its type/, error.message)
  end

  def test_replace
    rb = 'module M; class X; def self.read(*args) = send(*args); def other; end; end; end'
    sig = "class M::X\n%a{kikyo:replace}\ndef self.read: () -> u8\nend"
    replacement = 'class M::X; def self.read = 7; end'
    translation = compile(rb, sig, replacement:, skip_undeclared: true)
    source = translation.source('input.rb', header: 't.h', line_directives: true)
    assert_includes source, 'return 7;'
    assert_includes source, 'overlay.rb'
    assert_match(/missing replacement/, assert_raises(Kikyo::Error) { compile(rb, sig, skip_undeclared: true) }.message)
    assert_match(/unused replacement/, assert_raises(Kikyo::Error) { compile(rb, '', replacement:, skip_undeclared: true) }.message)
  end

  def test_invalid_local
    rb = 'class X; def f; x = 1; x; end; end'
    { 'y u32' => /unknown local/, 'x u32}%a{kikyo:local x u8' => /duplicate local/,
      'x u32 junk' => /input.rbs/ }.each do |local, message|
      sig = "class X\n%a{kikyo:local #{local}}\ndef f: () -> u32\nend"
      assert_match message, assert_raises(Kikyo::Error) { compile(rb, sig) }.message
    end
    sig = "class X\n%a{kikyo:local x u32}\ndef f: () -> u32\nend"
    assert_match(/duplicate type/, assert_raises(Kikyo::Error) { compile(rb.sub('1;', "1 #: u32\n"), sig) }.message)
    assert_match(/ambiguous/, assert_raises(Kikyo::Error) { compile(rb.sub('1;', '1; a.each { |x| x };'), sig) }.message)
  end

  def test_nested_constant_expressions
    rb = 'class X; N = 7; class Y; HALF = N / 2; end; end'
    sig = "class X\nN: u32\nclass Y\nHALF: u32\nend\nend"
    assert_equal 3, compile(rb, sig).program.namespaces.fetch('X::Y').constants.fetch('HALF').value
    error = assert_raises(Kikyo::Error) { compile(rb.sub('/ 2', '/ 0'), sig) }
    assert_match(/division by zero/, error.message)
  end

  def test_external_table_constants
    rb = <<~RUBY
      class Table
        ROWS = dynamic_rows
        LEFT, RIGHT = dynamic_pair
        def pick(i) = i == 0 ? LEFT : ROWS[i]
        def rows = ROWS
      end
    RUBY
    sig = <<~RBS
      class Table
        @value: u32
        %a{kikyo:extern}
        ROWS: Array[Table]
        %a{kikyo:extern}
        LEFT: Table
        def pick: (u32) -> Table
        def rows: () -> Array[Table]
      end
    RBS
    translation = compile(rb, sig, skip_undeclared: true).verify!
    header = translation.header('t.h')
    assert_includes header, 'extern t_table_array_t* const T_TABLE_ROWS;'
    assert_includes translation.source('input.rb', header: 't.h'), 'return T_TABLE_ROWS;'
    assert_includes header, 'extern t_table_t* const T_TABLE_LEFT;'
    assert_includes translation.source('input.rb', header: 't.h'), 'T_TABLE_ROWS->items'
    error = assert_raises(Kikyo::Error) { compile(rb, sig.sub('LEFT: Table', 'LEFT: u32'), skip_undeclared: true) }
    assert_includes error.message, 'an external constant needs an instance or array type'
    assert_raises(Kikyo::Error) { compile(rb.sub('ROWS[i]', 'ROWS.clear'), sig, skip_undeclared: true) }
  end

  def test_subclass_skip_undeclared
    rb = <<~RUBY
      class Base
        N = 1
        def read
          x = @value
          x + N
        end
      end
      class Small < Base
        N = 2
      end
      class Large < Base
      end
      class Other < Base
      end
    RUBY
    sig = <<~RBS
      class Base
        N: u32
      end
      class Small < Base
        N: u32
        @value: u32
        %a{kikyo:local x u32}
        def read: () -> u32
      end
      class Large < Base
        @value: u64
        %a{kikyo:local x u64}
        def read: () -> u64
      end
      class Other < Base
      end
    RBS
    c = compile(rb, sig, skip_undeclared: true).verify!.source('input.rb', header: 't.h')
    assert_includes c, 't_small_read'
    assert_includes c, 't_large_read'
    assert_includes c, 'T_BASE_N'
    refute_includes c, 'T_SMALL_N'
    refute_includes c, 't_base_read'
    refute_includes c, 't_other_read'
  end

  def test_inherited_method_and_nested_super
    rb = <<~RUBY
      class Root
        N = 7
        def first = @value + N
      end
      class Middle < Root
        N = 12
        def first = super + 1
      end
      class Leaf < Middle
        def first = super + 2
      end
    RUBY
    sig = <<~RBS
      class Root
        N: u32
        @value: u32
        def first: () -> u32
      end
      class Middle < Root
        N: u32
        def first: () -> u32
      end
      class Leaf < Middle
        def first: () -> u32
      end
    RBS
    c = compile(rb, sig).verify!.source('input.rb', header: 't.h')
    assert_includes c, 't_leaf_super_t_middle_first(self)'
    assert_includes c, 't_leaf_super_t_root_first(self)'
    refute_includes c, 'T_MIDDLE_N'
    refute_includes c, 'switch ('
  end

  def test_optional_receiver_after_pure_local_writes
    rb = <<~RUBY
      class Monitor
        def notify
          @count += 1
        end
      end
      class State
        def reset
          @monitor = nil
        end
        def tick(n)
          if @monitor
            odd = n[0] == 1
            @monitor.notify if odd
          end
        end
      end
    RUBY
    sig = <<~RBS
      class Monitor
        @count: u32
        def notify: () -> void
      end
      class State
        @monitor: Monitor?
        def reset: () -> void
        def tick: (u32) -> void
      end
    RBS
    assert_includes compile(rb, sig).verify!.source('input.rb', header: 't.h'), 't_monitor_notify(self->monitor)'
    ['reset', '@monitor = nil'].each do |change|
      assert_raises(Kikyo::Error) { compile(rb.sub('odd =', "#{change}\n      odd ="), sig) }
    end
  end

  def test_guarded_integer_tests_end_at_a_call
    rb = <<~RUBY
      class State
        def reset
          @phase = nil
        end

        def tick
          if @phase
            if @phase == 9
              reset
            else
              case @phase
              when 2 then reset
              end
            end
          end
        end
      end
    RUBY
    sig = <<~RBS
      class State
        @phase: u32?
        def reset: () -> void
        def tick: () -> void
      end
    RBS
    assert_includes compile(rb, sig).verify!.source('input.rb', header: 't.h'), 'case 2:'
    # A switch on a widened optional can keep the nil sentinel intact.
    after_reset = rb.sub('case @phase', "reset\n          case @phase")
    assert_includes compile(after_reset, sig).verify!.source('input.rb', header: 't.h'), 'switch (self->phase)'
    error = assert_raises(Kikyo::Error) { compile(rb.sub('if @phase == 9', "reset\n        if @phase < 9"), sig) }
    assert_includes error.message, 'u32?'
  end

  def test_guard_on_a_field_present_only_in_a_subclass
    rb = <<~RUBY
      class Voice
        def tick
          if @period
            @period += 1
            refresh
          end
        end
      end
      class Noise < Voice
      end
      class Pulse < Voice
        def refresh
          @result = @period
        end
      end
    RUBY
    sig = <<~RBS
      class Voice
        @period: nil
        def tick: () -> void
      end
      class Noise < Voice
      end
      class Pulse < Voice
        @period: u16
        @result: u16
        def refresh: () -> void
      end
    RBS
    c = compile(rb, sig).verify!.source('input.rb', header: 't.h')
    assert_includes c, 't_pulse_refresh(self)'
    refute_includes c, 't_noise_refresh'
    error = assert_raises(Kikyo::Error) { compile(rb.sub('if @period', 'if @missing'), sig) }
    assert_includes error.message, '@missing is not declared'
  end

  def test_explicit_channel_union_and_optional_reader
    rb = <<~RUBY
      class Counter
        attr_reader :count
      end
      class Voice
        def active?
          return false if @counter && @counter.count == 0
          true
        end
      end
      class A < Voice
        def active? = super && @on
      end
      class B < Voice
      end
      class Rack
        def active?(i) = @voices[i].active?
      end
    RUBY
    sig = <<~RBS
      class Counter
        attr_reader count: u32
      end
      class Voice
        @counter: Counter?
        def active?: () -> bool
      end
      class A < Voice
        @counter: Counter
        @on: bool
        def active?: () -> bool
      end
      class B < Voice
      end
      class Rack
        type voice = A | B
        @voices: Array[voice]
        def active?: (usize i) -> bool
      end
    RBS
    c = compile(rb, sig, skip_undeclared: true).verify!.source('input.rb', header: 't.h')
    assert_includes c, 'case T_RACK_VOICE_A:'
    assert_includes c, 'case T_RACK_VOICE_B:'
    refute_includes c, 'case T_RACK_VOICE_VOICE:'
    assert_includes c, 'self->counter != NULL && self->counter->count == 0'
    assert_includes c, 'true && self->counter->count == 0'
    error = assert_raises(Kikyo::Error) { compile(rb, sig.sub("@counter: Counter\n", "@counter: u32\n"), skip_undeclared: true).verify! }
    assert_includes error.message, 'incompatible inherited field'
  end

  def test_incompatible_dispatch_targets
    rb = <<~RUBY
      class Base
        def get = 1
      end
      class Child < Base
        def get = true
      end
      module Use
        def self.read(x) = x.get
      end
    RUBY
    sig = <<~RBS
      class Base
        def get: () -> u32
      end
      class Child < Base
        def get: () -> bool
      end
      module Use
        def self.read: (Base) -> u32
      end
    RBS
    error = assert_raises(Kikyo::Error) { compile(rb, sig) }
    assert_includes error.message, 'incompatible signatures for Base#get'
  end

  def test_flatten_subclass
    rb = 'class Child < Parent; def read = @value; end'
    sig = "%a{kikyo:flatten}\nclass Child\n@value: u32\ndef read: () -> u32\nend"
    translation = compile(rb, sig)
    assert_includes translation.source('input.rb', header: 't.h'), 'return self->value;'
    assert_raises(Kikyo::Error) { compile(rb.sub('@value', 'super'), sig) }
    assert_raises(Kikyo::Error) { compile(rb, sig.lines.drop(1).join) }
  end

  def test_attribute_operator_assignment_reads_the_receiver_once
    rb = <<~RUBY
      class Item
        def merge
          target.flags |= mask
        end
        def target = @other
        def mask = 2
      end
    RUBY
    sig = <<~RBS
      class Item
        attr_accessor flags: u32
        @other: Item
        def target: () -> Item
        def mask: () -> u32
        def merge: () -> void
      end
    RBS
    source = compile(rb, sig).verify!.source('input.rb', header: 't.h')
    assert_equal 1, source.scan('t_item_target(self)').size
    assert_operator source.index('previous = receiver->flags;'), :<, source.index('t_item_mask(')
    assert_includes source, 'receiver->flags = previous |'
    assert_raises(Kikyo::Error) { compile(rb, sig.sub('attr_accessor', 'attr_reader')) }
    assert_raises(Kikyo::Error) { compile(rb.sub('target.flags', 'target&.flags'), sig) }
  end

  def test_chained_local_and_instance_writes
    rb = 'class A; def f; @x = y = @z += 1; @x + y; end; end'
    sig = "class A\n@x: u32\n@z: u32\ndef f: () -> u32\nend"
    source = compile(rb, sig).source('input.rb', header: 't.h')
    assert_equal 1, source.scan('self->z += 1;').size
    assert_includes source, 'uint32_t y = self->z;'
    assert_includes source, 'self->x = y;'
  end

  def test_assignment_at_the_end_of_a_branch_returns_the_stored_value
    rb = 'class A; def f(flag); if flag; @x = 3; else; y = @x; end; end; end'
    sig = "class A\n@x: u32\ndef f: (bool flag) -> u32\nend"
    translation = compile(rb, sig)
    translation.verify!
    source = translation.source('input.rb', header: 't.h')
    assert_includes source, 'return self->x;'
    assert_includes source, 'return y;'
  end

  def test_short_circuit_assignment_to_boolean_fields
    rb = 'class A; def f; @a ||= @b; @b &&= @a; end; end'
    sig = "class A\n@a: bool\n@b: bool\ndef f: () -> void\nend"
    source = compile(rb, sig).source('input.rb', header: 't.h')
    assert_includes source, 'if (!self->a)'
    assert_includes source, 'if (self->b)'
    assert_raises(Kikyo::Error) { compile(rb, sig.gsub('bool', 'u32')) }
  end

  def test_forward_and_cyclic_class_references
    rb = 'class A; end; class B; end'
    sig = "class A\n@b: B\nend\nclass B\n@a: A\nend"
    translation = compile(rb, sig)
    assert_includes translation.header('t.h'), 'typedef struct t_b_t t_b_t;'
    translation.verify!
  end

  def test_constructor_tuple_splat_and_chained_writer
    rb = <<~RUBY
      class Options
      end
      class Device
        def initialize(options, x, y)
          @x = x
          @y = y
        end
      end
      class Machine
        def self.load(options) = dynamic_load(options)
        def initialize(options)
          @device = options.device = Device.new(options, *options.spec)
        end
      end
    RUBY
    sig = <<~RBS
      class Options
        %a{kikyo:fields x y}
        type spec = [u32, bool]
        %a{kikyo:extern}
        def spec: () -> spec
        attr_accessor device: Device
      end
      class Device
        @x: u32
        @y: bool
        def initialize: (Options options, u32 x, bool y) -> void
      end
      class Machine
        @device: Device
        %a{kikyo:extern}
        def self.load: (Options options) -> Device
        def initialize: (Options options) -> void
      end
    RBS
    build = compile(rb, sig).verify!
    c = build.source('input.rb', header: 't.h')
    assert_includes build.header('t.h'), 't_device_t* t_machine_load(t_options_t* arg0);'
    refute_includes c, 't_machine_load('
    assert_equal 1, c.scan('t_options_spec(options)').size
    assert_operator c.index('arg = options;'), :<, c.index('t_options_spec(options)')
    assert_includes c, 'arg, tuple.x, tuple.y'
    assert_equal 1, c.scan('sizeof(t_device_t)').size
    assert_includes c, 'receiver->device = assigned;'
    assert_includes c, 'self->device = assigned;'
    assert_raises(Kikyo::Error) { compile(rb.sub('*options.spec', '*options.device'), sig) }
  end

  def test_external_bindings
    rb = <<~RUBY
      class Machine
        def run(output)
          output.tick(output.enabled, output.level)
          output.tick(output.test(output.read), output.read)
        end
      end
    RUBY
    sig = <<~RBS
      %a{kikyo:extern}
      class Output
        def tick: (bool, u32) -> void
        %a{pure}
        def level: () -> 0
        %a{pure}
        def enabled: () -> false
        def read: () -> 0
        %a{pure}
        def test: (u32) -> true
      end
      class Machine
        def run: (Output) -> void
      end
    RBS
    build = compile(rb, sig).verify!
    header = build.header('t.h')
    assert_includes header, 'typedef struct t_output_t t_output_t;'
    refute_includes header, 'struct t_output_t {'
    assert_includes header, 'void t_output_tick(t_output_t* self, bool arg0, uint32_t arg1);'
    c = build.source('input.rb', header: 't.h')
    assert_includes c, 't_output_tick(output, false, 0);'
    assert_equal 2, c.scan('t_output_read(output)').size
    assert_includes c, 't_output_test(output, t_output_read(output))'
    ['%a{kikyo:fixed 0}', '%a{kikyo:forward output}', '@field: u32'].each do |bad|
      assert_raises(Kikyo::Error) { compile(rb, sig.sub('%a{pure}', bad)) }
    end
    assert_raises(Kikyo::Error) { compile(rb, sig.sub('(bool, u32)', '(bool, ?u32)')) }
    assert_raises(Kikyo::Error) { compile(rb.sub('output.level', 'Output.new.level'), sig) }
  end

  def test_external_literal_preserves_effects_in_guards
    rb = <<~RUBY
      class Machine
        def run(output)
          unsupported if output.disabled
          unsupported if output.next.disabled_pure
          unsupported if output.disabled_pure
        end
      end
    RUBY
    sig = <<~RBS
      %a{kikyo:extern}
      class Output
        def disabled: () -> false
        %a{pure}
        def disabled_pure: () -> false
        def next: () -> Output
      end
      class Machine
        def run: (Output) -> void
      end
    RBS
    c = compile(rb, sig).verify!.source('input.rb', header: 't.h')
    assert_includes c, 't_output_disabled(output)'
    assert_includes c, 't_output_disabled_pure(t_output_next(output))'
    refute_includes c, 't_output_disabled_pure(output)'
    refute_includes c, 'unsupported'
  end

  def test_collection_layouts_preserve_ruby_types
    rb = <<~RUBY
      class Stream
        def append(buffer)
          @samples.concat(buffer)
        end

        def lookup(key) = @index[key]
      end
    RUBY
    sig = <<~RBS
      class Stream
        type samples = Array[u32]
        %a{kikyo:compare_by_identity}
        type index = Hash[Stream, samples]
        @samples: samples
        @index: index
        def append: (samples buffer) -> samples
        def lookup: (Stream key) -> samples
      end
    RBS
    fields = compile(rb, sig).verify!.program.namespaces.fetch('Stream').fields
    samples = fields.fetch(:samples).type
    index = fields.fetch(:index).type
    assert_equal :Array, Kikyo::Builtins.owner(samples)
    assert_equal :Hash, Kikyo::Builtins.owner(index)
    assert_equal samples, Kikyo::Types.ruby_type(index).value
    assert_equal Kikyo::Types::Array.new(Kikyo::Types::INTS.fetch(:u32)), Kikyo::Types.ruby_type(samples)
    assert_same Kikyo::Builtins.lookup(Kikyo::Types.ruby_type(samples), :push), Kikyo::Builtins.lookup(samples, :push)
    compile(rb, sig.sub('samples buffer', 'Array[u32] buffer')).verify!
  end

  def test_incompatible_collection_layouts
    sig = <<~RBS
      class X
        %a{kikyo:indexed u8}
        type rows = Array[u32]
        %a{kikyo:indexed u16}
        type other = Array[u32]
        def convert: (rows a) -> other
      end
    RBS
    rb = 'class X; def convert(a) = a; end'
    error = assert_raises(Kikyo::Error) { compile(rb, sig) }
    assert_includes error.message, 'Array[u32] (indexed u8) for Array[u32] (indexed u16)'
    compile(rb, sig.sub('u16', 'u8')).verify!
    assert_raises(Kikyo::Error) { compile(rb.sub('= a', '= a.push(1)'), sig.sub('u16', 'u8')) }
    assert_raises(Kikyo::Error) { compile(rb.sub('= a', '= a.clear'), sig.sub('u16', 'u8')) }
  end

  def test_invalid_collection_layouts
    [
      ['bounded', 'Hash[u32, u32]'],
      ['indexed u32', 'Array[u32]'],
      ['indexed u8', 'String'],
      ['bounded', 'Array[u32]'],
      ['compare_by_identity', 'Hash[u32, String]'],
      ['compare_by_identity', 'Array[u32]'],
    ].each do |directive, type|
      annotations = Array(directive).map { "%a{kikyo:#{it}}" }.join("\n")
      sig = "class X\n#{annotations}\ntype rows = #{type}\n@rows: rows\nend"
      error = assert_raises(Kikyo::Error) { compile('class X; end', sig) }
      assert_equal 'input.rbs', error.path
    end
  end

  def test_reference_tuple
    rb = <<~RUBY
      module M
        def self.update(rows)
          row = rows[0]
          row[1] = 42
          first, last = rows[0]
          first + last
        end
      end
    RUBY
    sig = <<~RBS
      module M
        %a{kikyo:reference}
        %a{kikyo:fields first last}
        type pair = [u32, u32]
        def self.update: (Array[pair] rows) -> u32
      end
    RBS
    translation = compile(rb, sig, skip_undeclared: true).verify!
    c = translation.source('input.rb', header: 't.h')
    assert_includes c, 'row->last = 42'
    assert_includes c, '->first'
    assert_includes c, '->last'
    assert_raises(Kikyo::Error) { compile(rb, sig.sub('%a{kikyo:reference}', '')) }
    assert_raises(Kikyo::Error) { compile(rb.sub('row[1]', 'row[2]'), sig) }
  end

  def test_reference_tuple_fields
    sig = <<~RBS
      module M
        %a{kikyo:reference}
        %a{kikyo:fields value link}
        type cell = [u32, cell?]
      end
    RBS
    rb = 'module M; end'
    compile(rb, sig).verify!
    assert_raises(Kikyo::Error) { compile(rb, sig.sub('value link', 'value a-b')) }
    assert_raises(Kikyo::Error) { compile(rb, sig.sub('cell?', 'nil')) }
    ['value value', 'value', 'value link extra'].each do |fields|
      error = assert_raises(Kikyo::Error) { compile(rb, sig.sub('value link', fields)) }
      assert_includes error.message, 'distinct field name'
    end
  end

  def test_record_fields
    rb = 'module M; Pair = Data.define(:first, :last); end'
    sig = "module M\nclass Pair\nattr_reader last: u32\nattr_reader first: u8\nend\nend"
    pair = compile(rb, sig, skip_undeclared: true).program.namespaces.fetch('M').records.fetch('Pair')
    assert_equal %i[first last], pair.fields
    assert_equal %w[u8 u32], pair.types.map(&:to_s)
  end

  def test_local_diagnostic
    sig = "class X\n%a{kikyo:local i Missing}\ndef f: () -> u32\nend"
    error = assert_raises(Kikyo::Error) { compile('class X; def f; i = 1; i; end; end', sig) }
    assert_equal ['input.rbs', 2], [error.path, error.line]
  end

  def test_missing_definition
    error = assert_raises(Kikyo::Error) { compile('class X; end', "class X\ndef f: () -> u8\nend") }
    assert_match(/input.rbs:2: no Ruby definition/, error.message)
  end
end
