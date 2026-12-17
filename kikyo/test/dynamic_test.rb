# frozen_string_literal: true

require 'minitest/autorun'
require 'open3'
require 'tmpdir'
require_relative '../lib/kikyo/c_ruby'

class DynamicTest < Minitest::Test
  def test_boxed_calls_and_compiled_features
    compiler = Kikyo::CRuby::Dynamic.new
    compiler.add('driver', <<~RUBY)
      module Sample
        class Driver
          def initialize(offset)
            @offset = offset
          end

          def find(rows)
            rows.each do |name, values|
              values.each { |n| return [name, n + @offset] if n.positive? }
            end
            nil
          end
        end
      end
    RUBY
    compiler.add('entry', <<~RUBY)
      module Sample
        def self.load(name)
          require_relative name
          Driver.new(2)
        rescue LoadError
          nil
        end
      end
    RUBY
    Dir.mktmpdir do |dir|
      File.open(File.join(dir, 'sample.c'), 'w') do |out|
        out.puts '#include <ruby.h>'
        compiler.write(out, entry: ['entry'])
        out.puts 'void Init_sample(void) { ky_init(); }'
      end
      check = <<~RUBY
        require_relative 'sample'
        abort if defined?(Sample::Driver)
        abort unless Sample.load('missing').nil?
        driver = Sample.load('driver')
        GC.compact if GC.respond_to?(:compact)
        abort unless driver.find({a: [-2, 0], b: [3, 4]}) == [:b, 5]
        abort unless Sample.load('driver').find({}).nil?
      RUBY
      File.write(File.join(dir, 'check.rb'), check)
      [[RbConfig.ruby, '-rmkmf', '-e', "create_makefile('sample')"], ['make'], [RbConfig.ruby, 'check.rb']].each do |cmd|
        log, status = Open3.capture2e(*cmd, chdir: dir)
        assert_predicate status, :success?, log
      end
    end
  end

  def test_rejects_dynamic_eval
    error = assert_raises(ArgumentError) { Kikyo::CRuby::Dynamic.new.add('entry', 'eval(code)') }
    assert_match(/entry:1: unsupported/, error.message)
  end
end
