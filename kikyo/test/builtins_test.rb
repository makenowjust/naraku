# frozen_string_literal: true

require 'minitest/autorun'
require 'stringio'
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
