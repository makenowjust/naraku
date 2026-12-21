# frozen_string_literal: true

require_relative '../ruby/spec_cases'

unless RUBY_ENGINE == 'ruby' && RUBY_VERSION == SpecCases::ONIGMO_RUBY_VERSION
  abort "The onigmo fields are the results of Ruby #{SpecCases::ONIGMO_RUBY_VERSION}, not of #{RUBY_ENGINE} " \
        "#{RUBY_VERSION}: run mise exec ruby@#{SpecCases::ONIGMO_RUBY_VERSION} -- bundle exec rake test:spec_onigmo"
end

require 'minitest/autorun'

class OnigmoResultsTest < Minitest::Test
  FLAG_OPTIONS = { 'i' => Regexp::IGNORECASE, 'm' => Regexp::MULTILINE, 'x' => Regexp::EXTENDED }.freeze

  PARSERS = { 'parse.y' => :compile_parsey, 'prism' => :compile_prism }.freeze

  SpecCases.all.each do |spec_case|
    define_method("test_#{spec_case.name}") do
      failures = spec_case.asserts.filter_map { check(it) }
      assert failures.empty?, failures.join("\n")
    end
  end

  def setup
    # Onigmo takes gigabytes of memory a second on the patterns whose iterations do not stop.
    Regexp.timeout = 0.1
  end

  private

  def check(assert)
    paths = literal?(assert) ? ['Regexp.new', *PARSERS.keys] : ['Regexp.new']
    actual = paths.zip(in_child { paths.map { outcome(assert, it) } }).to_h
    fields = fields_of(assert, actual)
    written = assert.onigmo.transform_values { it.first == :error ? [:error, it[1].b] : it }
    return if fields == written

    "#{assert.line}: the fields are (#{fields_notation(written)}), but Ruby gives (#{fields_notation(fields)})"
  end

  # An error code of Naraku is never the same as a message of Ruby.
  def fields_of(assert, actual)
    naraku = assert.result.first == :error ? [:error_code, assert.result[1]] : assert.result
    fields = {}
    fields['onigmo'] = actual['Regexp.new'] if actual['Regexp.new'] != naraku
    return fields unless actual.key?('parse.y')

    fallback = fields.fetch('onigmo', naraku)
    parse_y, prism = actual.values_at('parse.y', 'prism')
    if parse_y == prism
      fields['onigmo/literal'] = parse_y if parse_y != fallback
    else
      fields['onigmo/parse.y'] = parse_y if parse_y != fallback
      fields['onigmo/prism'] = prism if prism != fallback
    end
    fields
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

  def outcome(assert, path)
    verbose = $VERBOSE
    $VERBOSE = nil
    regexp = compile(assert, path)
    string = SpecCases.encode_string(assert.string, assert.encoding, assert.string_encoding)
                      .force_encoding(assert.string_encoding)
    return [:matches, matches(regexp, string)] if assert.all

    match = regexp.match(string, string.byteslice(0, assert.pos).length)
    match ? [:match, ranges(match)] : [:no_match]
  rescue SyntaxError, RegexpError, Encoding::CompatibilityError => e
    [:error, escape(message_of(e))]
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

  # The first error, without the location, the pattern and the lines of the source that Ruby adds.
  def message_of(error)
    message = error.message.b
    return message unless error.is_a?(SyntaxError) || error.is_a?(RegexpError)

    message = message.sub(/\A<compiled>:\d+: /n, '')
    return message[/^ *\| *\^~* (.*)$/n, 1] if message.match?(/\Asyntax errors? found$/n)

    message[%r{\A.*?(?=: /|\n|\z)}mn]
  end

  def escape(message) = message.b.gsub(/[\x00-\x1F\x7F]/n) { it.inspect[1..-2] }

  def fields_notation(fields)
    names = %w[onigmo onigmo/literal onigmo/parse.y onigmo/prism].select { fields.key?(it) }
    names.map { "#{it}=#{notation(fields[it])}" }.join(', ')
  end

  def notation(result)
    case result
    in [:match, ranges] then "MATCH `[#{notation_of_ranges(ranges)}]`"
    in [:matches, matches] then "MATCHES `[#{matches.map { "[#{notation_of_ranges(it)}]" }.join(', ')}]`"
    in [:no_match] then 'NO MATCH'
    in [:error, message] then "ERROR `\"#{message.dup.force_encoding(Encoding::UTF_8).scrub}\"`"
    end
  end

  def notation_of_ranges(ranges) = ranges.map { it ? "(#{it[0]}, #{it[1]})" : 'nil' }.join(', ')
end
