# frozen_string_literal: true

require 'minitest/autorun'
require 'open3'
require 'tmpdir'
require_relative '../lib/kikyo/ruby_checks'

class RubyChecksTest < Minitest::Test
  Checks = Kikyo::RubyChecks
  Error = Checks::CheckError

  def setup
    Object.const_set(:CheckedSample, Class.new)
  end

  def teardown
    Object.send(:remove_const, :CheckedSample)
  end

  def compile(body, project: Kikyo::Project.new(prefix: 't'))
    source = "class CheckedSample\n#{body}\nend"
    project.translate(['sample.rb'], sources: { 'sample.rb' => source }).verify!
  end

  def test_each_check_is_exercised_by_both_writers
    translation = compile(<<~RUBY)
      #: (Array[u8] a, usize i) -> u8
      def read(a, i) = a[i]

      #: (Array[u8] a) -> u8
      def first(a) = a.first

      #: (Hash[u32, u32] h) -> u32
      def find(h) = h[0]

      #: (Array[u8] a) -> Array[u8]
      def slice(a) = a[0, 1]

      #: (Array[u8] a, Array[u8] b) -> void
      def replace(a, b)
        a[0, 1] = b
      end

      #: (u32 x, usize n) -> u32
      def shift(x, n) = x << n

      #: (u32 x) -> u32
      def previous(x) = x - 1
    RUBY
    seen = Set.new
    translation.functions.each do |fn|
      Kikyo::IR.walk(fn.body) do |ir|
        check = Kikyo::Checks.for(ir)
        seen << check.class if check
      end
    end
    checks = Kikyo::Checks.constants.map { Kikyo::Checks.const_get(it) }.select { it.is_a?(Class) && it < Data }
    assert_equal checks.to_set, seen
    Checks.with(translation) { assert_equal 3, CheckedSample.new.previous(4) }
  end

  def test_slice_writes
    translation = compile(<<~RUBY)
      #: (Array[u8] a, usize i, usize n, Array[u8] b) -> void
      def replace(a, i, n, b)
        a[i, n] = b
      end
    RUBY
    # Turn abort into a distinctive exit status in this translation unit.
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 't.h'), translation.header('t.h'))
      File.write(File.join(dir, 'sample.c'), <<~C)
        #include <stdlib.h>
        #include <t.h>
        #define abort() exit(23)
        #{translation.source('sample.rb', header: 't.h')}
        int main(int argc, char **argv) {
          uint8_t data[] = {1, 2, 3}, src[] = {8, 9};
          t_u8_array_t a = {data, 3, 3}, b = {src, 2, 2};
          t_checked_sample_replace(&a, atoi(argv[1]), atoi(argv[2]), &b);
          return data[1] == 8 && data[2] == 9 ? 0 : 1;
        }
      C
      _, err, status = Open3.capture3(ENV.fetch('CLANG', 'clang'), '-std=c99', '-I.', 'sample.c', '-o', 'sample', chdir: dir)
      assert status.success?, err
      [[1, 2, 0], [1, 1, 23], [2, 2, 23], [4, 2, 23]].each do |start, length, expected|
        _, _, status = Open3.capture3('./sample', start.to_s, length.to_s, chdir: dir)
        assert_equal expected, status.exitstatus
      end
    end
    Checks.with(translation) do
      sample = CheckedSample.new
      a = [1, 2, 3]
      sample.replace(a, 1, 2, [8, 9])
      sample.replace(a, 3, 0, [])
      assert_raises(Error) { sample.replace(a, 1, 2, [4]) }
      assert_raises(Error) { sample.replace(a, 2, 2, [4, 5]) }
      assert_raises(Error) { sample.replace(a, 4, 0, []) }
      assert_equal [1, 8, 9], a
    end
  end

  def test_evaluates_receiver_once_and_preserves_optional_reads
    translation = compile(<<~RUBY)
      #: (Array[Array[u8]] rows) -> u8
      def take(rows) = rows.pop[0]

      #: (Array[u8?] a) -> u8?
      def read(a) = a[3]

      #: (String s) -> u8
      def byte(s) = s.getbyte(1)
    RUBY
    Checks.with(translation) do
      sample = CheckedSample.new
      rows = [[1], [2]]
      assert_equal 2, sample.take(rows)
      assert_equal [[1]], rows
      assert_nil sample.read([])
      assert_equal 0xa9, sample.byte('é')
    end
  end

  def test_assumed_bounds_still_allow_nil_elements
    project = Kikyo::Project.new(prefix: 't', assume_array_bounds: true)
    translation = compile(<<~RUBY, project:)
      #: (Array[usize?] a, usize i) -> usize?
      def read(a, i) = a[i]

      #: (Array[usize?] a, usize i) -> void
      def write(a, i)
        a[i] = 0
      end
    RUBY
    source = translation.source('sample.rb', header: 't.h')
    refute_includes source, 'optional_array_get'
    refute_includes source, 'optional_array_set'
    Checks.with(translation) do
      sample = CheckedSample.new
      a = [nil]
      assert_nil sample.read(a, 0)
      sample.write(a, 0)
      assert_equal 0, sample.read(a, 0)
      assert_raises(Error) { sample.read(a, 1) }
      assert_raises(Error) { sample.write(a, 1) }
      assert_equal [0], a
    end
  end

  def test_required_and_optional_lookups
    translation = compile(<<~RUBY)
      #: (Hash[u32, u32] h) -> u32
      def required(h) = h[1]

      #: (Hash[u32, u32?] h) -> u32?
      def optional(h) = h[1]
    RUBY
    Checks.with(translation) do
      sample = CheckedSample.new
      assert_nil sample.optional({})
      assert_equal 0, sample.required({ 1 => 0 })
      assert_raises(Error) { sample.required({}) }
    end
  end

  def test_swap_and_tuple_stores
    CheckedSample.class_eval { def initialize(items) = @items = items }
    translation = compile(<<~RUBY)
      # @rbs!
      #   # @kikyo fields: first last
      #   type pair = [u8, u8]

      # @rbs @items: Array[u8]

      #: (Array[u8] items) -> void
      def initialize(items)
        @items = items
      end

      #: () -> void
      def swap
        @items[0, 2], @items[2, 2] = @items[2, 2], @items[0, 2]
      end

      #: (pair p) -> void
      def store(p)
        @items[2, 2] = p
      end
    RUBY
    Checks.with(translation) do
      items = [1, 2, 3, 4]
      sample = CheckedSample.new(items)
      sample.swap
      assert_equal [3, 4, 1, 2], items
      sample.store([5, 6])
      assert_equal [3, 4, 5, 6], items
      items.pop
      assert_raises(Error) { sample.swap }
      assert_raises(Error) { sample.store([1, 2]) }
      assert_equal [3, 4, 5], items
    end
  end

  def test_generated_instance_methods_are_scoped_even_on_failure
    CheckedSample.class_eval do
      private

      def answer = 42
    end
    project = Kikyo::Project.new(prefix: 't')
    project.add_instance_methods('CheckedSample') do
      <<~RUBY
        #: (Array[u8] a) -> u8
        def self.answer(a) = a.first

        #: () -> u8
        def extra = 1
      RUBY
    end
    translation = compile('', project:)
    assert_raises(Error) do
      Checks.with(translation) do
        assert_equal 1, CheckedSample.new.extra
        CheckedSample.new.answer([])
      end
    end
    assert CheckedSample.private_method_defined?(:answer)
    assert_equal 42, CheckedSample.new.send(:answer)
    refute CheckedSample.method_defined?(:extra)
    refute_respond_to CheckedSample, :answer
  end
end
