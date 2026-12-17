# frozen_string_literal: true

require 'minitest/autorun'
require 'stringio'
require 'open3'
require 'tmpdir'
require_relative '../lib/kikyo'

class BuiltinsTest < Minitest::Test
  RECEIVERS = { Array: 'Array[u32]', Hash: 'Hash[u32, String]', Set: 'Set[u32]', String: 'String', Integer: 'i64',
                indexed: 'rows', compare_by_identity: 'table', bits: 'flags' }.freeze

  def test_method_ensure
    translation = compile(<<~RUBY)
      class Failed < StandardError
      end

      #: (u64 frame, u32? target) -> bool
      def self.finished(frame, target) = frame == target

      #: (Array[u32] log, bool fail) -> u32
      def self.work(log, fail)
        raise Failed if fail
        7
      ensure
        log << 1
      end

      #: (Array[u32] log, bool fail) -> u32
      def self.check(log, fail)
        work(log, fail)
      rescue Failed
        0
      end
    RUBY
    run_c translation, <<~C
      demo_context_t ctx = {0};
      assert(demo_finished(4, 4));
      assert(!demo_finished(UINT64_MAX, UINT64_MAX));
      demo_u32_array_t log = {0};
      assert(demo_check(&ctx, &ctx.arenas[0], &log, false) == 7);
      assert(log.len == 1 && log.items[0] == 1);
      assert(demo_check(&ctx, &ctx.arenas[0], &log, true) == 0);
      assert(log.len == 2 && log.items[1] == 1);
      demo_context_free(&ctx);
    C
  end

  def test_assignments_in_conditions_and_chained_pushes
    translation = compile(<<~RUBY)
      #: (Array[u32?] src, Array[u32] dst) -> void
      def self.collect(src, dst)
        if item = src[0]
          dst << item
        end
        last = (item = src[1]) ? item : 42
        dst << last << dst[0] << dst[1]
      end
    RUBY
    assert_includes translation.source('demo.rb', header: 'demo.h'), 'demo_u32_array_room_for('
    run_c translation, <<~C
      demo_context_t ctx = {0};
      uint64_t items[] = {7, UINT64_MAX};
      demo_u32_optional_array_t src = {items, 2, 2};
      demo_u32_array_t dst = {0};
      demo_collect(&ctx, &ctx.arenas[0], &src, &dst);
      assert(dst.len == 4 && dst.items[0] == 7 && dst.items[1] == 42);
      assert(dst.items[2] == 7 && dst.items[3] == 42);
      items[0] = UINT64_MAX;
      items[1] = 3;
      demo_collect(&ctx, &ctx.arenas[0], &src, &dst);
      assert(dst.len == 7 && dst.items[4] == 3);
      demo_context_free(&ctx);
    C
  end

  def test_optional_boolean
    translation = compile(<<~RUBY)
      #: () -> bool?
      def self.absent = nil

      #: (bool? x) -> i64
      def self.classify(x)
        return 2 if x.nil?
        x ? 1 : 0
      end
    RUBY
    run_c translation, <<~C
      assert(demo_classify(demo_absent()) == 2);
      assert(demo_classify(false) == 0);
      assert(demo_classify(true) == 1);
    C
  end

  def test_regrouping_preserves_call_restrictions
    ['rows&.flatten.each_slice(3).to_a', 'rows.flatten&.each_slice(3).to_a'].each do |call|
      error = assert_raises(Kikyo::Error) do
        compile("#: (Array[Array[u8]] rows) -> Array[Array[u8]]\ndef self.regroup(rows) = #{call}")
      end
      assert_includes error.message, '&. is out of the subset'
    end
  end

  def test_signed_modulo_and_regrouping
    translation = compile(<<~RUBY)
      #: (i64 x, u32 n) -> i64
      def self.modulo(x, n) = x % n

      #: (Array[Array[u8]] rows) -> Array[Array[u8]]
      def self.regroup(rows) = rows.flatten.each_slice(3).to_a
    RUBY
    run_c translation, <<~C
      assert(demo_modulo(INT64_MIN, 3) == 1);
      assert(demo_modulo(-6, 3) == 0);
      demo_context_t ctx = {0};
      uint8_t bytes[] = {1, 2, 3, 4};
      demo_u8_array_t a = {bytes, 2, 2}, b = {bytes + 2, 2, 2};
      demo_u8_array_t *items[] = {&a, &b};
      demo_u8_array_array_t rows = {items, 2, 2};
      demo_u8_array_array_t *result = demo_regroup(&ctx, &ctx.arenas[0], &rows);
      assert(result->len == 2);
      assert(result->items[0]->len == 3 && result->items[0]->items[2] == 3);
      assert(result->items[1]->len == 1 && result->items[1]->items[0] == 4);
      demo_context_free(&ctx);
    C
  end

  def test_every_signature_lowers_to_valid_c
    source = +<<~RUBY
      # @rbs!
      #   # @kikyo bits: 130
      #   type flags = Integer
      #   # @kikyo indexed: u16
      #   type rows = Array[u32]
      #   # @kikyo compare_by_identity
      #   type table = Hash[Array[u32], String]

    RUBY
    count = 0
    Kikyo::Builtins.each do |owner, name, layout, sig|
      fn = sig.method_type.type
      params = ["#{RECEIVERS.fetch(layout == :default ? owner : layout)} receiver"]
      args = fn.required_positionals.each_with_index.map do |param, i|
        params << "#{param.type} arg#{i}"
        "arg#{i}"
      end
      signature = "(#{params.join(', ')}) -> #{fn.return_type}"
      signature.gsub!(/\bKey\b/, layout == :compare_by_identity ? 'Array[u32]' : 'u32')
      signature.gsub!(/\bValue\b/, 'String')
      signature.gsub!(/\bElem\b/, 'u32')
      source << <<~RUBY
        #: #{signature}
        def self.#{owner.downcase}_#{count}(receiver#{args.map { ", #{it}" }.join}) = receiver.#{name}(#{args.join(', ')})
      RUBY
      count += 1
    end
    translation = compile(source)
    assert_equal count, translation.functions.size
    translation.verify!
  end

  def test_duplicate_lowering_with_different_argument_types
    source = <<~RBS
      class Array[Elem]
        def []: %a{lower element} (usize) -> Elem
              | %a{lower element} (u32) -> Elem
      end
    RBS
    member = RBS::Parser.parse_signature(source).last.first.members.first
    error = assert_raises(RuntimeError) { Kikyo::Builtins.register({}, :Array, member, [:Elem]) }
    assert_includes error.message, 'duplicate lowering for Array#[]'
  end

  def test_array_overloads_by_layout_and_arity
    array = Kikyo::Types::Array.new(Kikyo::Types::I64)
    indexed = Kikyo::Types::Lookup::Indexed.new(array, Kikyo::Types::INTS.fetch(:u8))
    assert_equal :element, Kikyo::Builtins.lookup(array, :[], 1).operation
    assert_equal :slice, Kikyo::Builtins.lookup(array, :[], 2).operation
    assert_equal :lookup, Kikyo::Builtins.lookup(indexed, :[], 1).operation
    assert_nil Kikyo::Builtins.lookup(indexed, :[], 2)
    error = assert_raises(Kikyo::Error) { compile("#: (Array[u8] a) -> u8\ndef self.read(a) = a[]") }
    assert_includes error.message, '[] takes 1 or 2 arguments'
    error = assert_raises(Kikyo::Error) { compile("#: (Array[u8] a) -> Array[u8]\ndef self.read(a) = a.slice!(0)") }
    assert_includes error.message, 'slice! takes 2 arguments'
  end

  def test_consuming_and_replacing_slices
    translation = compile(<<~RUBY)
      #: (Array[u8] buf, u32 count) -> Array[Array[u8]]
      def self.read(buf, count)
        (0...count).map { buf.slice!(1, 2) }
      end

      #: (Array[u8] dest, Array[u8] src) -> void
      def self.replace(dest, src)
        dest[1, 2] = src
      end

      #: (String s) -> Array[u8]
      def self.copy(s) = s.bytes
    RUBY
    run_c translation, <<~C
      demo_context_t ctx = {0};
      demo_arena_t *arena = &ctx.arenas[0];
      uint8_t bytes[] = {10, 20, 30, 40};
      demo_u8_array_t data = {bytes, 4, 4};
      demo_u8_array_t *copy = demo_copy(&ctx, arena, &data);
      assert(demo_read(&ctx, arena, copy, 0)->len == 0);
      demo_u8_array_array_t *parts = demo_read(&ctx, arena, copy, 3);
      assert(parts->len == 3 && copy->len == 1 && copy->items[0] == 10);
      assert(parts->items[0]->len == 2 && parts->items[0]->items[1] == 30);
      assert(parts->items[1]->len == 1 && parts->items[1]->items[0] == 40);
      assert(parts->items[2]->len == 0);
      assert(bytes[1] == 20 && bytes[2] == 30);
      parts->items[0]->items[0] = 77;
      demo_replace(&data, parts->items[0]);
      assert(bytes[1] == 77 && bytes[2] == 30 && bytes[3] == 40);
      demo_context_free(&ctx);
    C
  end

  def test_range_quantifiers_and_array_identity
    translation = compile(<<~RUBY)
      #: (Array[u32] a, Array[u32] b) -> bool
      def self.same(a, b) = (0..3).all? { |i| a.equal?(b) && a[i] == i }

      #: () -> bool
      def self.empty = (3...3).none? { |i| i == 3 }
    RUBY
    run_c translation, <<~C
      uint32_t values[] = {0, 1, 2, 3};
      demo_u32_array_t a = {values, 4, 4}, b = a;
      assert(demo_same(&a, &a));
      assert(!demo_same(&a, &b));
      assert(demo_empty());
    C
  end

  def test_indexing_integers_and_multiword_sets
    translation = compile(<<~RUBY)
      # @rbs!
      #   # @kikyo bits: 130
      #   type flags = Integer

      #: (flags x, i64 i) -> u32
      def self.member(x, i) = x[i]

      #: (i64 x, i64 i) -> u32
      def self.bit(x, i) = x[i]

      #: (u64 x, i64 i) -> u32
      def self.unsigned(x, i) = x[i]

      #: (u32 x) -> u32
      def self.mask(x) = (~x & 0xff) | (x[2] == 1 ? 512 : 0)

      #: (u32 x) -> u32
      def self.previous(x) = (x - 1) & 0xff
    RUBY
    flags = (1 << 129) | (1 << 64) | 1
    checks = [-1, 0, 1, 63, 64, 65, 129, 130].map do |index|
      <<~C
        assert(demo_member(flags, #{index}) == #{flags[index]});
        assert(demo_bit(-2, #{index}) == #{-2[index]});
        assert(demo_unsigned(UINT64_MAX, #{index}) == #{((1 << 64) - 1)[index]});
      C
    end
    run_c(translation, <<~C)
      demo_flags_t flags = {{1, 1, 2}};
      #{checks.join}
      assert(demo_mask(4) == 763);
      assert(demo_previous(0) == 255);
    C
  end

  def test_shared_graph
    translation = compile(<<~RUBY)
      # @rbs!
      #   # @kikyo compare_by_identity
      #   type entries = Hash[Array[u32], u32?]
      #   # @kikyo indexed: u16
      #   type shared_rows = Array[Array[u32]]

      #: (entries table, Array[u32] key) -> u32?
      def self.lookup(table, key) = table[key]

      #: (shared_rows rows, usize i) -> Array[u32]
      def self.row(rows, i) = rows[i]
    RUBY
    translation.verify!
    graph = Kikyo::CCode::ObjectGraph.new(translation.program)
    first = [1]
    second = [1]
    lookup = translation.functions.find { it.decl.name == :lookup }.decl.params.first.last
    indexed = translation.functions.find { it.decl.name == :row }.decl.params.first.last
    rows = graph.store([first, second] * 256, indexed)
    hash = {}.compare_by_identity
    hash[first] = 12
    hash[second] = 34
    table = graph.store(hash, lookup)
    run_c(translation, <<~C)
      #{graph.definitions.join("\n")}
      struct storage { #{graph.fields.join("\n")} } a, b;
      struct storage *state = &a;
      #{graph.setup.join("\n")}
      demo_u32_array_t *one = demo_row(#{rows}, 0);
      demo_u32_array_t *two = demo_row(#{rows}, 1);
      assert((#{rows})->pages != NULL);
      assert(one != two && one == demo_row(#{rows}, 256) && two == demo_row(#{rows}, 511));
      one->items[0] = 9;
      assert(demo_lookup(#{table}, one) == 12 && demo_lookup(#{table}, two) == 34);
      assert(two->items[0] == 1);
      state = &b;
      #{graph.setup.join("\n")}
      assert(demo_row(#{rows}, 0)->items[0] == 1);
      assert(demo_lookup(#{table}, one) == UINT64_MAX);
    C
    assert_raises(ArgumentError) { graph.store({}, lookup) }
    assert_raises(ArgumentError) { graph.store([[1 << 32]], indexed) }
  end

  def test_tuple_storage_preserves_identity
    project = Kikyo::Project.new(root: 'Demo', prefix: 'demo', signatures: ['demo.rbs'])
    sig = <<~RBS
      module Demo
        %a{kikyo:reference}
        %a{kikyo:fields first last}
        type pair = [u32, u32]
        def self.row: (Array[pair], usize) -> pair
      end
    RBS
    source = "module Demo\n  def self.row(rows, i) = rows[i]\nend"
    translation = project.compile(['demo.rb'], sources: { 'demo.rb' => source, 'demo.rbs' => sig })
    type = translation.functions.first.decl.params.first.last
    graph = Kikyo::CCode::ObjectGraph.new(translation.program)
    values = Array.new(64) { |i| [i >> 1, 7] }
    rows = graph.store(values, type)
    assert_equal 2, graph.setup.size
    first = graph.store(values.first, type.elem)
    shared = graph.store([values.first] * 64, type)
    run_c(translation, <<~C)
      struct storage { #{graph.fields.join("\n")} } a;
      struct storage *state = &a;
      #{graph.setup.join("\n")}
      for (size_t i = 0; i < 64; ++i) {
        assert(demo_row(#{rows}, i)->first == i / 2);
        assert(demo_row(#{shared}, i) == #{first});
      }
      demo_row(#{shared}, 63)->last = 42;
      assert(demo_row(#{rows}, 0)->last == 42);
      assert(demo_row(#{rows}, 1)->last == 7);
    C
  end

  def test_indexed_array_fallback
    translation = compile(<<~RUBY)
      # @rbs!
      #   # @kikyo indexed: u8
      #   type byte_rows = Array[u32]

      #: (byte_rows rows, usize i) -> u32
      def self.read(rows, i) = rows[i]
    RUBY
    type = translation.functions.first.decl.params.first.last
    graph = Kikyo::CCode::ObjectGraph.new(translation.program)
    rows = graph.store(Kikyo::CCode::ObjectGraph::Indexed.new([2, 3, 2], 42), type)
    values = ([2] * 256) + ([3] * 256) + ([2] * 256)
    paged = graph.store(Kikyo::CCode::ObjectGraph::Indexed.new(values, 42), type)
    distinct = graph.store(values.first(512), type)
    partial = graph.store(values + [3], type)
    run_c(translation, <<~C)
      #{graph.definitions.join("\n")}
      struct storage { #{graph.fields.join("\n")} } a;
      struct storage *state = &a;
      #{graph.setup.join("\n")}
      assert(demo_read(#{rows}, 0) == 2 && demo_read(#{rows}, 1) == 3);
      assert(demo_read(#{rows}, 3) == 42 && demo_read(#{rows}, SIZE_MAX) == 42);
      assert((#{distinct})->pages == NULL && (#{partial})->pages == NULL);
      assert((#{paged})->pages != NULL);
      for (size_t i = 0; i < 768; ++i)
        assert(demo_read(#{paged}, i) == (i / 256 == 1 ? 3 : 2));
      assert(demo_read(#{paged}, 768) == 42 && demo_read(#{paged}, SIZE_MAX) == 42);
    C
    assert_raises(ArgumentError) { graph.store((0..256).to_a, type) }
  end

  def test_reference_tuple_cache_and_shape
    project = Kikyo::Project.new(root: 'Demo', prefix: 'demo', signatures: ['demo.rbs'])
    sig = <<~RBS
      module Demo
        %a{kikyo:reference}
        %a{kikyo:fields first last}
        type pair = [u32, u32]
        %a{kikyo:local pairs Hash[u32, pair]}
        def self.build: (u32 x) -> pair
      end
    RBS
    source = <<~RUBY
      module Demo
        def self.build(x)
          pairs = {}
          pairs[0] ||= [x, 2]
          pairs.each_value { |row| row.uniq! { |item| item.object_id } }
          pairs[0]
        end
      end
    RUBY
    translation = project.compile(['demo.rb'], sources: { 'demo.rb' => source, 'demo.rbs' => sig })
    run_c(translation, <<~C)
      static demo_context_t ctx;
      demo_pair_t *pair = demo_build(&ctx, &ctx.arenas[0], 9);
      assert(pair->first == 9 && pair->last == 2);
      jmp_buf target;
      ctx.rescue = &target;
      if (!setjmp(target)) {
        demo_build(&ctx, &ctx.arenas[0], 2);
        assert(0);
      }
      demo_context_free(&ctx);
    C
    assert_raises(Kikyo::Error) do
      project.compile(['demo.rb'], sources: { 'demo.rb' => source.sub('item.object_id', 'item + 1'), 'demo.rbs' => sig })
    end
  end

  def test_writable_handler_table
    project = Kikyo::Project.new(root: 'BuiltinsTest', prefix: 'demo', signatures: ['demo.rbs'])
    sig = <<~RBS
      module BuiltinsTest
        class Device
          %a{kikyo:indexed u8}
          type slots = Array[handler]
          %a{kikyo:method_set}
          type handler = Method
          @value: u32
          @cache: Hash[handler?, handler?]
          @slots: slots
          %a{kikyo:method handler}
          def read: () -> u32
          def reader: () -> handler
          def reset: () -> void
          def intern: (handler?, handler?) -> handler?
          def install: (usize, handler?) -> void
        end
      end
    RBS
    source = <<~RUBY
      module BuiltinsTest
        class Device
          def read = @value
          def reader = method(:read)
          def reset
            @slots = [nil] * 4
            install(0, method(:read))
          end
          def intern(h, other)
            h = @cache[h] ||= other
            h
          end
          def install(i, h)
            h = @cache[h] ||= h
            @slots[i] = h || method(:read)
          end
        end
      end
    RUBY
    translation = project.compile(['demo.rb'], sources: { 'demo.rb' => source, 'demo.rbs' => sig }).verify!
    run_c(translation, <<~C)
      demo_context_t ctx = {0};
      demo_device_handler_optional_to_device_handler_optional_map_t cache = {0};
      demo_device_t a = {.cache = &cache}, b = {0};
      demo_device_handler_t handlers[] = {demo_device_reader(&a), demo_device_reader(&b)};
      uint8_t indices[2] = {0};
      demo_device_handler_u8_indexed_array_t slots = {
        .indices = indices, .writable = indices, .len = 2, .items = handlers, .count = 2
      };
      a.slots = &slots;
      demo_device_install(&ctx, &ctx.arenas[0], &a, 0, handlers[0]);
      demo_device_install(&ctx, &ctx.arenas[0], &a, 1, handlers[1]);
      demo_device_install(&ctx, &ctx.arenas[0], &a, 1, demo_device_reader(&b));
      assert(indices[0] == 0 && indices[1] == 1 && cache.len == 2);
      demo_device_install(&ctx, &ctx.arenas[0], &a, 1, (demo_device_handler_t){0});
      assert(indices[1] == 0 && cache.len == 3);
      demo_device_handler_t none = {0};
      demo_device_intern(&ctx, &ctx.arenas[0], &a, none, handlers[1]);
      demo_device_handler_t cached = demo_device_intern(&ctx, &ctx.arenas[0], &a, none, handlers[0]);
      assert(demo_device_handler_equal(cached, handlers[1]) && cache.len == 3);
      demo_device_reset(&ctx, &ctx.arenas[0], &a);
      assert(a.slots->count == 1 && a.slots->indices[0] == 0 && a.slots->indices[1] == UINT8_MAX);
      demo_device_install(&ctx, &ctx.arenas[0], &a, 1, handlers[1]);
      assert(a.slots->count == 2 && a.slots->indices[1] == 1);
      demo_context_free(&ctx);
    C
  end

  def test_identity_hash_cache
    translation = compile(<<~RUBY)
      # @rbs!
      #   # @kikyo compare_by_identity
      #   type entries = Hash[Array[u32], Array[u32]]

      #: (Array[Array[u32]] banks) -> entries
      def self.build(banks)
        table = {}.compare_by_identity #: entries
        banks.each do |bank|
          (table[bank] ||= []) << bank[0]
        end
        table
      end

      #: (entries table, Array[u32] bank) -> Array[u32]
      def self.lookup(table, bank) = table[bank]
    RUBY
    run_c(translation, <<~C)
      demo_context_t ctx = {0};
      uint32_t data[] = {42};
      demo_u32_array_t a = {data, 1, 1}, b = a, c = a;
      demo_u32_array_t *items[] = {&a, &b, &a, &c};
      demo_u32_array_array_t banks = {items, 4, 4};
      demo_u32_array_to_u32_array_identity_hash_t *table = demo_build(&ctx, &ctx.arenas[0], &banks);
      assert(table->len == 3);
      assert(demo_lookup(table, &a)->len == 2);
      assert(demo_lookup(table, &b)->len == 1);
      assert(demo_lookup(table, &c)->items[0] == 42);
      assert(demo_lookup(table, &a) != demo_lookup(table, &b));
      demo_context_free(&ctx);
    C
  end

  def test_nested_index_cache
    translation = compile(<<~RUBY)
      #: () -> Array[Array[u32]?]
      def self.unreachable
        raise "unexpected initialization"
      end

      #: () -> Array[Array[Array[u32]?]?]
      def self.groups
        groups = {} #: Hash[u32, Array[Array[Array[u32]?]?]]
        (0..15).each do |i|
          (((groups[1] ||= [])[i & 3] ||= [nil, nil])[0] ||= []) << i
        end
        rows = groups[1] ||= []
        rows[8] ||= [[42], nil]
        rows[8] ||= unreachable
        rows
      end
    RUBY
    run_c(translation, <<~C)
      demo_context_t ctx = {0};
      demo_arena_t *arena = &ctx.arenas[0];
      demo_u32_array_optional_array_optional_array_t *rows = demo_groups(&ctx, arena);
      assert(rows->len == 9 && !rows->items[4] && !rows->items[7]);
      assert(rows->items[8]->items[0]->items[0] == 42);
      for (size_t i = 0; i < 4; i++) {
        assert(rows->items[i]->len == 2 && !rows->items[i]->items[1]);
        assert(rows->items[i]->items[0]->len == 4);
        for (size_t j = 0; j < 4; j++) assert(rows->items[i]->items[0]->items[j] == i + 4 * j);
      }
      demo_context_free(&ctx);
    C
  end

  def test_sequence_argument
    translation = compile(<<~RUBY)
      #: (Enumerator::ArithmeticSequence addresses, u32? fallback) -> i64
      def self.total(addresses, fallback)
        n = 0 #: i64
        (addresses.is_a?(Integer) ? [addresses] : addresses).each do |addr|
          n += addr
        end
        add = fallback || 3 #: u32
        n + add
      end

      #: () -> i64
      def self.sample = total(2.step(10, 3), nil) + total(2, 0) + total(2...5, 1)
    RUBY
    run_c(translation, 'assert(demo_sample() == 30);')
  end

  def test_constructor_literals
    translation = compile(<<~RUBY)
      #: () -> Hash[u32, String]
      def self.names = { 1 => "one", 2 => "two", 1 => "ONE" }

      #: (u32? n) -> u32
      def self.check(n)
        case n
        when 0 then 1
        else 2
        end
      end
    RUBY
    run_c(translation, <<~C)
      demo_context_t ctx = {0};
      demo_u32_to_u8_array_map_t *names = demo_names(&ctx, &ctx.arenas[0]);
      assert(names->len == 2 && names->entries[0].value->items[0] == 'O');
      assert(names->entries[1].value->len == 3);
      assert(demo_check(0) == 1 && demo_check(UINT64_MAX) == 2);
      demo_context_free(&ctx);
    C
  end

  def test_reset_collections
    translation = compile(<<~RUBY)
      #: (Hash[u32, bool] flags, usize count) -> Array[u32]
      def self.reset(flags, count)
        rows = [1] * count #: Array[u32]
        rows.fill(7) if flags.fetch(1, true)
        rows
      end

      #: (i64 n, u16 factor) -> i64
      def self.scale(n, factor) = n * factor
    RUBY
    run_c(translation, <<~C)
      demo_context_t ctx = {0};
      demo_arena_t *arena = &ctx.arenas[0];
      demo_u32_to_bool_map_t flags = {0};
      demo_u32_array_t *rows = demo_reset(&ctx, arena, &flags, 4);
      assert(rows->len == 4 && rows->items[3] == 7);
      demo_u32_to_bool_map_put(&ctx, arena, &flags, 1, false);
      assert(demo_reset(&ctx, arena, &flags, 1)->items[0] == 1);
      assert(demo_scale(INT64_MIN, 1) == INT64_MIN && demo_scale(-1, 0) == 0);
      demo_context_free(&ctx);
    C
  end

  def test_integer_sequences
    translation = compile(<<~RUBY)
      #: () -> u32
      def self.total
        n = 0 #: u32
        (0...4).each do |a|
          next if a == 2
          n += a
        end
        0x2000.step(0x3fff, 8) { |addr| n += 1 }
        9.step(1, -2).each do |b|
          break if b == 3
          n += b
        end
        (2..1).each { n += 1 }
        (0xffffffff..0xffffffff).each { n += 1 }
        n
      end
    RUBY
    run_c(translation, 'assert(demo_total() == 4 + 1024 + 21 + 1);')
    assert_raises(Kikyo::Error) { compile("#: () -> void\ndef self.bad = 1.step(4, 0) { }") }
  end

  def test_array_growth_and_reuse
    translation = compile(<<~RUBY)
      #: (Array[i32] dst) -> usize
      def self.fill(dst)
        dst.clear
        dst << 1 << (dst.size + 1)
        dst.concat(dst)
        dst.size
      end

      #: (Array[u8?] slots) -> bool
      def self.sparse(slots)
        slots[0] = 1
        slots.clear
        slots[12] = 3
        slots[0].nil? && slots[11].nil? && !slots[12].nil? && slots[13].nil?
      end
    RUBY
    run_c(translation, <<~C)
      demo_context_t ctx = {0};
      demo_arena_t *arena = &ctx.arenas[0];
      demo_i32_array_t a = {0};
      assert(demo_fill(&ctx, arena, &a) == 4 && a.items[2] == 1 && a.items[3] == 2);
      int32_t *items = a.items;
      assert(demo_fill(&ctx, arena, &a) == 4 && a.items == items);
      demo_u8_optional_array_t slots = {0};
      assert(demo_sparse(&ctx, arena, &slots) && slots.len == 13);
      demo_context_free(&ctx);
    C
  end

  def run_c(translation, checks)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'demo.h'), translation.header('demo.h'))
      File.write(File.join(dir, 'demo.c'), translation.source('demo.rb', header: 'demo.h') + <<~C)
        #include <assert.h>
        #include <stdlib.h>
        int main(void) {
          #{checks}
          return 0;
        }
      C
      _, err, status = Open3.capture3(ENV.fetch('CLANG', 'clang'), '-std=c99', '-I.', 'demo.c', '-o', 'demo', chdir: dir)
      assert status.success?, err
      _, err, status = Open3.capture3('./demo', chdir: dir)
      assert status.success?, err
    end
  end

  def test_report_uses_the_signatures
    out = StringIO.new
    Kikyo::Builtins.report(out)
    assert_includes out.string, '| `Hash#key?` | `(Key) -> bool` | `has_key` |'
    assert_includes out.string, '| `String#getbyte` | `(usize) -> u8` | `get_byte` |'
  end

  def test_argument_checks
    error = assert_raises(Kikyo::Error) { compile("#: (String s) -> u8\ndef self.read(s) = s.getbyte") }
    assert_includes error.message, 'getbyte takes a value'
    assert_raises(Kikyo::Error) { compile("#: (Hash[u32, String] h) -> bool\ndef self.has(h) = h.key?('x')") }
    assert_raises(Kikyo::Error) { compile("#: (Set[String] s) -> bool\ndef self.has(s) = s.include?(1)") }
  end

  private

  def compile(body)
    project = Kikyo::Project.new(root: 'Demo', prefix: 'demo')
    project.compile(['demo.rb'], sources: { 'demo.rb' => "module Demo\n#{body}\nend\n" })
  end
end
