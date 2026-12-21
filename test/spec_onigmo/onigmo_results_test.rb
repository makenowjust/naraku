# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../ruby/spec_cases'

class OnigmoResultsTest < Minitest::Test
  FLAG_OPTIONS = { 'i' => Regexp::IGNORECASE, 'm' => Regexp::MULTILINE, 'x' => Regexp::EXTENDED }.freeze

  PARSERS = { 'parse.y' => :compile_parsey, 'prism' => :compile_prism }.freeze

  # The field that each field falls back to, and in the end the result of Naraku.
  FALLBACKS = {
    'onigmo' => nil,
    'onigmo/literal' => 'onigmo',
    'onigmo/parse.y' => 'onigmo/literal',
    'onigmo/prism' => 'onigmo/literal',
  }.freeze

  SpecCases.all.each do |spec_case|
    define_method("test_#{spec_case.name}") do
      failures = spec_case.asserts.filter_map { check(it) }
      assert failures.empty?, failures.join("\n")
    end
  end

  def setup
    unless RUBY_ENGINE == 'ruby' && RUBY_VERSION == SpecCases::ONIGMO_RUBY_VERSION
      skip "the onigmo fields are the results of Ruby #{SpecCases::ONIGMO_RUBY_VERSION} " \
           "(this is #{RUBY_ENGINE} #{RUBY_VERSION})"
    end
    # Onigmo takes gigabytes of memory a second on the patterns whose iterations do not stop.
    Regexp.timeout = 0.1
  end

  private

  def check(assert)
    redundant = assert.onigmo.keys.select { |name| same?(assert.onigmo[name], fallback(assert, FALLBACKS[name])) }
    problems = redundant.map { "#{it} is the same as what it falls back to" }
    paths = { 'Regexp.new' => 'onigmo' }
    if literal?(assert)
      PARSERS.each_key { paths[it] = "onigmo/#{it}" }
    elsif (assert.onigmo.keys - ['onigmo']).any?
      raise "#{assert.line}: a field of the literal on a pattern that cannot be a literal"
    end
    actuals = in_child { paths.keys.map { |path| outcome(assert) { compile(assert, path) } } }
    paths.zip(actuals) do |(path, name), actual|
      expected = fallback(assert, name)
      problems << "#{path} gives #{notation(actual)}, not #{notation(expected)}" unless agree?(assert, name, expected, actual)
    end
    "#{assert.line}: #{problems.join('; ')}" unless problems.empty?
  end

  # The message of an error of Ruby is checked only against a field of the path.
  def agree?(assert, name, expected, actual)
    return expected == actual unless expected.first == :error && actual.first == :error

    own = name == 'onigmo' ? %w[onigmo] : [name, 'onigmo/literal']
    own.none? { assert.onigmo.key?(it) } || escape(actual[1]).include?(expected[1].b)
  end

  # Ruby does not free the memory of a matching that times out.
  def in_child
    reader, writer = IO.pipe
    pid = fork do
      reader.close
      Marshal.dump(yield, writer)
      exit!(true)
    rescue Exception => e # rubocop:disable Lint/RescueException
      warn e.full_message
      exit!
    end
    writer.close
    result = reader.read
    reader.close
    _, status = Process.wait2(pid)
    raise "the process of the check failed: #{status}" unless status.success?

    Marshal.load(result) # rubocop:disable Security/MarshalLoad
  end

  def fallback(assert, name)
    name = FALLBACKS[name] while name && !assert.onigmo.key?(name)
    name ? assert.onigmo[name] : assert.result
  end

  def same?(result, other) = result == other || (result.first == :error && other.first == :error)

  def literal?(assert)
    Encoding.find(assert.encoding).ascii_compatible? && !assert.pattern.match?(/#[{@$]/)
  end

  def compile(assert, path)
    path == 'Regexp.new' ? by_regexp_new(assert) : by_literal(assert, PARSERS.fetch(path))
  end

  def by_regexp_new(assert)
    encoding = assert.encoding
    options = 0
    assert.flags.each_char do |flag|
      if (encoding_flag = SpecCases::ENCODING_FLAGS[flag])
        encoding, fixed_encoding, no_encoding = encoding_flag
        options |= fixed_encoding ? Regexp::FIXEDENCODING : 0
        options |= no_encoding ? Regexp::NOENCODING : 0
      else
        options |= FLAG_OPTIONS.fetch(flag) { raise "#{assert.line}: the flag #{flag} is not of Ruby" }
      end
    end
    Regexp.new(SpecCases.encode_pattern(assert.pattern, assert.encoding, encoding).force_encoding(encoding), options)
  end

  def by_literal(assert, compiler)
    body = +''.b
    escaped = false
    source = SpecCases.encode_pattern(assert.pattern, assert.encoding, assert.encoding).force_encoding(assert.encoding)
    source.each_char do |char|
      body << '\\' if char == '/' && !escaped
      escaped = !escaped && char == '\\'
      body << char.b
    end
    code = "# encoding: #{assert.encoding}\n/#{body}/#{assert.flags}".b.force_encoding(assert.encoding)
    RubyVM::InstructionSequence.public_send(compiler, code).eval
  end

  def outcome(assert)
    verbose = $VERBOSE
    $VERBOSE = nil
    regexp = yield
    string = SpecCases.encode_string(assert.string, assert.encoding, assert.string_encoding)
                      .force_encoding(assert.string_encoding)
    return [:matches, matches(regexp, string)] if assert.all

    match = regexp.match(string, string.byteslice(0, assert.pos).length)
    match ? [:match, ranges(match)] : [:no_match]
  rescue SyntaxError, RegexpError, Encoding::CompatibilityError => e
    [:error, e.message]
  ensure
    $VERBOSE = verbose
  end

  def matches(regexp, string)
    found = []
    string.gsub(regexp) do
      found << ranges(Regexp.last_match)
      ''
    end
    found
  end

  def ranges(match)
    Array.new(match.size) do |i|
      b, e = match.byteoffset(i)
      b && [b, e]
    end
  end

  # The control characters as in String#inspect.
  def escape(message) = message.b.gsub(/[\x00-\x1F\x7F]/n) { it.inspect[1..-2] }

  def notation(result)
    case result
    in [:match, ranges] then "MATCH `[#{notation_of_ranges(ranges)}]`"
    in [:matches, matches] then "MATCHES `[#{matches.map { "[#{notation_of_ranges(it)}]" }.join(', ')}]`"
    in [:no_match] then 'NO MATCH'
    in [:error, /\A[A-Z][A-Z0-9_]*\z/ => code] then "ERROR `#{code}`"
    in [:error, message] then "ERROR `\"#{escape(message).force_encoding(Encoding::UTF_8).scrub}\"`"
    end
  end

  def notation_of_ranges(ranges) = ranges.map { it ? "(#{it[0]}, #{it[1]})" : 'nil' }.join(', ')
end
