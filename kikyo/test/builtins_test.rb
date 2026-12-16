# frozen_string_literal: true

require 'minitest/autorun'
require 'stringio'
require 'open3'
require 'tmpdir'
require_relative '../lib/kikyo'

class BuiltinsTest < Minitest::Test
  RECEIVERS = { Array: 'Array[u32]', Hash: 'Hash[u32, String]', Set: 'Set[u32]', String: 'String', Integer: 'i64' }.freeze

  def test_every_signature_lowers_to_valid_c
    source = +''
    Kikyo::Builtins::METHODS.each do |owner, methods|
      methods.each_with_index do |(name, sig), index|
        fn = sig.method_type.type
        params = ["#{RECEIVERS.fetch(owner)} receiver"]
        args = fn.required_positionals.each_with_index.map do |param, i|
          params << "#{param.type} arg#{i}"
          "arg#{i}"
        end
        signature = "(#{params.join(', ')}) -> #{fn.return_type}".gsub(/\b(?:Elem|Key)\b/, 'u32')
        source << <<~RUBY
          #: #{signature}
          def self.#{owner.downcase}_#{index}(receiver#{args.map { ", #{it}" }.join}) = receiver.#{name}(#{args.join(', ')})
        RUBY
      end
    end
    translation = compile(source)
    assert_equal Kikyo::Builtins::METHODS.values.sum(&:size), translation.functions.size
    translation.verify!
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
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'demo.h'), translation.header('demo.h'))
      File.write(File.join(dir, 'demo.c'), translation.source('demo.rb', header: 'demo.h') + <<~C)
        #include <assert.h>
        int main(void) {
          demo_flags_t flags = {{1, 1, 2}};
          #{checks.join}
          assert(demo_mask(4) == 763);
          assert(demo_previous(0) == 255);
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
