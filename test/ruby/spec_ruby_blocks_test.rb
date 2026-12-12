# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'spec_cases'
require 'json'
require 'open3'
require 'tempfile'

# The Ruby code in the sections of the current behavior of Onigmo/Ruby of the spec, on the Ruby that runs the tests.
#
# A line `code # => result` of a code block is run, and its result must be `result`. The other lines are run as they
# are, since a line may use the variable of a line before it. The results of the errors are the class and the start of
# the message in parentheses, as in `RegexpError (invalid POSIX bracket type)`. A result of words is not checked.
class SpecRubyBlocksTest < Minitest::Test
  SECTION = '## 現在のOnigmo/Rubyの挙動'
  ARROW = /\A(.*?)[ \t]*#[ \t]*=>[ \t]*(.*?)\s*\z/m
  WORDS = /\A\d*[\p{Han}\p{Hiragana}\p{Katakana}]/
  PREAMBLE = <<~RUBY
    require 'json'
    Regexp.timeout = 3
    $stdout.sync = true
    def __ok(line, value) = puts(JSON.generate(line:, actual: value.inspect))
    def __error(line, error) = puts(JSON.generate(line:, error: error.class.to_s, message: error.message))
  RUBY

  # The lines of the spec that are known to differ: [file, line] => the reason.
  KNOWN = {}.freeze

  Dir.glob(File.join(SpecCases::SPEC_DIR, '*/*.md')).each do |file|
    name = file.delete_prefix("#{SpecCases::SPEC_DIR}/")
    define_method("test_#{name.tr('/.', '__')}") { blocks(file).each { check(name, it) } }
  end

  private

  # The first line number and the lines of each Ruby code block of the section.
  def blocks(file)
    section = in_block = false
    File.readlines(file, chomp: true).each_with_index.with_object([]) do |(line, i), result|
      if in_block
        line == '```' ? in_block = false : result.last.last << line
      elsif line.start_with?('## ')
        section = line == SECTION
      elsif section && line == '```ruby'
        in_block = true
        result << [i + 2, []]
      end
    end
  end

  def check(name, (first, code_lines))
    script, statements = script_of(code_lines, first)
    return if statements.empty?

    Tempfile.create(%w[spec_block .rb]) do |f|
      f.write(script)
      f.flush
      out, = Open3.capture3(RbConfig.ruby, '-W0', f.path)
      results = out.lines.to_h { JSON.parse(it, symbolize_names: true).then { |r| [r[:line], r] } }
      statements.each do |line, code, expected|
        next if KNOWN.key?([name, line]) || expected.match?(WORDS)

        assert agree?(expected, results[line]), "#{name}:#{line}: #{code} # => #{expected}, got #{results[line]}"
      end
    end
  end

  def script_of(code_lines, first)
    magic = code_lines.take_while { it.match?(/\A#\s*(-\*-|frozen_string|encoding)/) }
    script = "#{magic.join("\n")}\n#{PREAMBLE}"
    statements = []
    pending = []
    code_lines.each_with_index.drop(magic.size).each do |line, i|
      pending << [line, i]
      source = pending.map(&:first).join("\n")
      next unless complete?(source)

      line_no = first + pending.first.last
      pending = []
      m = source.match(ARROW)
      if m && complete?(m[1])
        statements << [line_no, m[1].strip, m[2]]
        script << wrap(line_no, m[1].strip, m[2])
      else
        script << "#{source}\n"
      end
    end
    [script, statements]
  end

  def wrap(line, code, expected)
    return "begin; eval(#{code.dump}); __ok(#{line}, nil); rescue SyntaxError => e; __error(#{line}, e); end\n" if expected.start_with?('SyntaxError')

    "begin; __ok(#{line}, (#{code})); rescue Exception => e; __error(#{line}, e); end\n"
  end

  def complete?(source)
    RubyVM::InstructionSequence.compile(source)
    true
  rescue SyntaxError
    false
  end

  def agree?(expected, result)
    return false unless result

    if result[:error]
      klass, message = expected.match(/\A([A-Z][\w:]*)(?: \((.*)\))?\z/m)&.captures
      return klass == result[:error] && (message.nil? || result[:message].gsub("\t", '\t').include?(message))
    end
    actual = result[:actual]
    expected = expected.delete_prefix('#<Encoding:').delete_suffix('>')
    actual = actual.delete_prefix('#<Encoding:').delete_suffix('>').sub(/\ABINARY \((.*)\)\z/, '\1')
    expected == actual || expected.start_with?("#{actual} ") || expected.start_with?("#{actual}(")
  end
end
