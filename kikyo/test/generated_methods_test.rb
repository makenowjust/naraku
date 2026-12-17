# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/kikyo'

class GeneratedMethodsTest < Minitest::Test
  def setup
    @project = Kikyo::Project.new(prefix: 't', signatures: ['input.rbs'], skip_undeclared: true)
  end

  def compile(source = 'class X; end', methods = 'def answer: () -> u32')
    sources = { 'input.rb' => source, 'input.rbs' => "class X\n#{methods}\nend" }
    @project.translate(['input.rb'], sources:)
  end

  def test_generated_methods_override_fallbacks_and_add_new_methods
    calls = 0
    @project.add_instance_methods('X') do
      calls += 1
      "def self.answer = 42\ndef other = answer"
    end
    2.times do
      translation = compile('class X; def answer = ruby_only; end', "def answer: () -> u32\ndef other: () -> u32").verify!
      assert_includes translation.source('input.rb', header: 't.h'), 'return 42;'
      methods = translation.program.namespaces.fetch('X').methods
      assert_predicate methods.fetch(:answer), :instance?
      assert_predicate methods.fetch(:other), :instance?
    end
    assert_equal 1, calls
  end

  def test_reopened_class
    @project.add_instance_methods('X') { 'def answer = 1' }
    @project.add_instance_methods('X') { 'def other = 2' }
    compile('class X; end; class X; def answer = ruby_only; end', "def answer: () -> u32\ndef other: () -> u32").verify!
  end

  def test_inline_signature
    project = Kikyo::Project.new(prefix: 't')
    project.add_instance_methods('X') { "#: () -> u32\ndef answer = 42" }
    project.translate(['input.rb'], sources: { 'input.rb' => 'class X; end' }).verify!
  end

  def test_invalid_source
    assert_raises(ArgumentError) { @project.add_instance_methods('X') { nil } }
    assert_raises(ArgumentError) { @project.add_instance_methods('X') { '' } }
    ['def answer(', 'def obj.answer = 42', 'def answer = 42; exit'].each do |source|
      assert_raises(Kikyo::Error) { @project.add_instance_methods('X') { source } }
    end
    @project.add_instance_methods('X') { 'def answer = 17' }
    assert_raises(Kikyo::Error) { @project.add_instance_methods('X') { 'def self.answer = 42' } }
    assert_includes compile.source('input.rb', header: 't.h'), 'return 17;'
  end

  def test_missing_class
    @project.add_instance_methods('Other') { 'def answer = 42' }
    assert_raises(ArgumentError) { compile }
  end

  def test_checks_generated_body
    @project.add_instance_methods('X') { 'def answer = unknown_value' }
    assert_raises(Kikyo::Error) { compile }
  end
end
