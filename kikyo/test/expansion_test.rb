# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/kikyo'

class ExpansionTest < Minitest::Test
  class Builder
    def initialize(number)
      @number = number
    end

    def build = "def self.answer = #{@number}"
  end

  def compile(source, config: { load: nil, number: 42 }, calls: [Builder.method(:new), Builder.instance_method(:build)])
    project = Kikyo::Project.new(prefix: 't', signatures: ['input.rbs'], only_signatures: true)
    project.expand_eval('X', from: :initialize, arguments: { config: }, constants: { Builder: }, calls:)
    sources = { 'input.rb' => source, 'input.rbs' => "class X\n def answer: () -> u32\nend" }
    project.compile(['input.rb'], sources:)
  end

  SOURCE = <<~RUBY
    class X
      def initialize(config, device)
        @device = device
        @config = config
        if @config.load
          eval(File.read(@config.load))
        elsif @config.number
          eval(Builder.new(@config.number).build, nil, "(answer)")
        end
        init_runtime
      end
      def answer = ruby_only
    end
  RUBY

  def test_selected_eval
    translation = compile(SOURCE).verify!
    assert_includes translation.source('input.rb', header: 't.h'), 'return 42;'
    assert translation.program.namespaces.fetch('X').methods.fetch(:answer).instance?
    assert_raises(Kikyo::Error) { compile(SOURCE, config: { load: 'file' }) }
    assert_raises(Kikyo::Error) { compile(SOURCE, calls: [Builder.method(:new)]) }
    assert_raises(Kikyo::Error) { compile(SOURCE.sub('@config.load', '@device')) }
  end

  def test_only_method_definitions_are_imported
    source = 'class X; def initialize; eval("def self.answer = 17"); end; end'
    assert_includes compile(source).verify!.source('input.rb', header: 't.h'), 'return 17;'
    assert_raises(Kikyo::Error) { compile(source.sub('def self.answer = 17', 'exit')) }
    assert_raises(Kikyo::Error) { compile(source.sub('def self.answer = 17', 'def answer = 4')) }
    assert_raises(Kikyo::Error) { compile(source.sub('17', 'unknown_value')) }
  end
end
