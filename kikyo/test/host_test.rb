# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require_relative '../lib/kikyo'

class HostTest < Minitest::Test
  def host(members, **)
    Kikyo::CRuby::Host.new('bridge.rbs', prefix: 'bridge', source: "module Bridge\n#{members}\nend", **)
  end

  def test_operations
    bridge = host(<<~RBS, expressions: { answer: '42' })
      attr_accessor count(@total): i32
      attr_reader enabled: bool
      attr_writer item: value_t
      %a{kikyo:call}
      def add: (u64, bool) -> i64
      %a{kikyo:call String.new}
      def self.string: () -> value_t
      %a{kikyo:array get}
      def self.byte: (value_t, u32) -> u32
      %a{kikyo:convert}
      def self.wrap: (u32) -> value_t
      %a{kikyo:custom}
      def self.answer: () -> u32
    RBS

    Dir.mktmpdir do |dir|
      bridge.write(dir)
      header = File.read(File.join(dir, 'bridge.h'))
      assert_includes header, 'int32_t bridge_count(bridge_value_t x0);'
      assert_includes header, 'void bridge_set_count(bridge_value_t x0, int32_t x1);'
      refute_includes header, 'bridge_set_enabled('
      refute_includes header, 'bridge_item('
      assert_includes header, 'int64_t bridge_add(bridge_value_t x0, uint64_t x1, bool x2);'
      assert_includes header, 'bridge_value_t bridge_string(void);'
      c = File.read(File.join(dir, 'bridge.c'))
      assert_includes c, 'rb_intern("@total")'
      assert_includes c, 'rb_path2class("String")'
      assert_includes c, 'ULL2NUM(x1)'
      assert_includes c, 'NUM2UINT(rb_ary_entry('
      assert_includes c, 'return 42;'
      assert_equal 2, c.scan('rb_funcall(').size

      source = <<~RUBY
        module Demo
          # @kikyo c_header: bridge.h, c_prefix: bridge
          module Bridge
          end

          #: (Bridge::value_t obj) -> i32
          def self.bump(obj)
            Bridge.set_count(obj, 2)
            Bridge.count(obj)
          end
        end
      RUBY
      project = Kikyo::Project.new(prefix: 'demo', root: 'Demo', include_dirs: [dir])
      translation = project.translate(['demo.rb'], sources: { 'demo.rb' => source }).verify!
      assert_includes translation.source('demo.rb', header: 'demo.h'), 'bridge_set_count('
    end
  end

  def test_receiver_calls
    bridge = host(<<~RBS)
      attr_accessor count: i32
      %a{kikyo:call}
      def reset: () -> void
      %a{kikyo:call}
      def read: () -> u32
      %a{kikyo:array get}
      def at: (u32) -> i32
      %a{kikyo:array set}
      def put: (u32, i32) -> void
      alias [] at
      alias []= put
    RBS
    source = <<~RUBY
      module Demo
        # @kikyo c_header: bridge.h, c_prefix: bridge
        module Bridge
        end

        #: (Bridge::value_t obj) -> i32
        def self.run(obj)
          obj.reset
          obj.count = obj[0]
          obj[1] = obj.count
          Bridge.count(obj)
        end

        #: (Bridge::value_t obj) -> u32
        def self.sum(obj) = obj.read + Bridge.read(obj)
      end
    RUBY
    Dir.mktmpdir do |dir|
      bridge.write(dir)
      project = Kikyo::Project.new(prefix: 'demo', root: 'Demo', include_dirs: [dir], hosts: [bridge])
      compile = ->(rb) { project.translate(['demo.rb'], sources: { 'demo.rb' => rb }).verify! }
      c = compile.call(source).source('demo.rb', header: 'demo.h')
      %w[reset count set_count at put].each { |name| assert_includes c, "bridge_#{name}(" }
      assert_equal 2, c.scan('bridge_read(').size
      refute_match(/assert.*bridge_read/, c)
      assert_raises(Kikyo::Error) { compile.call(source.sub('obj.reset', 'obj.reset(1)')) }
      assert_raises(Kikyo::Error) { compile.call(source.sub('obj[0]', 'obj[true]')) }
      assert_raises(Kikyo::Error) { compile.call(source.sub('obj.reset', 'obj.unknown')) }
    end
  end

  def test_external_handle
    bridge = host('attr_reader count: u32')
    rb = <<~RUBY
      module Demo
        # @kikyo c_header: bridge.h, c_prefix: bridge
        module Bridge
        end
        def self.size = TABLE.count
      end
    RUBY
    sig = <<~RBS
      module Demo
        %a{kikyo:extern}
        TABLE: Bridge::value_t
        def self.size: () -> u32
      end
    RBS
    Dir.mktmpdir do |dir|
      bridge.write(dir)
      project = Kikyo::Project.new(prefix: 'demo', root: 'Demo', include_dirs: [dir], hosts: [bridge], signatures: ['demo.rbs'])
      translation = project.translate(['demo.rb'], sources: { 'demo.rb' => rb, 'demo.rbs' => sig }).verify!
      assert_includes translation.header('demo.h'), 'extern const bridge_value_t* const DEMO_TABLE;'
      assert_includes translation.source('demo.rb', header: 'demo.h'), 'bridge_count((*DEMO_TABLE))'
    end
  end

  def test_rejects_invalid_signatures
    {
      "attr_accessor x: u32\nattr_reader set_x: u32" => /duplicate/,
      'attr_accessor name: String' => /unsupported host type/,
      'alias [] missing' => /unknown host method/,
      "attr_reader x: u32\nalias x x" => /duplicate host method/,
      'def implicit: () -> void' => /operation/,
      "%a{kikyo:call}\ndef f: (?u32) -> void" => /fixed positional/,
      "%a{kikyo:call}\ndef self.f: () -> void" => /receiver/,
      "%a{kikyo:array get}\ndef self.f: (u32) -> u32" => /array get/,
      "%a{kikyo:convert}\ndef self.f: (u32) -> bool" => /conversion/,
      "%a{kikyo:custom}\ndef self.f: () -> void" => /missing expression/,
    }.each do |members, pattern|
      error = assert_raises(Kikyo::Error) { host(members) }
      assert_equal 'bridge.rbs', error.path
      assert_match pattern, error.message
    end
    assert_raises(Kikyo::Error) { host('', expressions: { missing: '0' }) }
  end
end
