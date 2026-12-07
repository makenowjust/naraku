# frozen_string_literal: true

# The test cases written in the specification.
module SpecCases
  SPEC_DIR = File.expand_path('../../docs/ja/spec', __dir__)

  Case = Data.define(:name, :file, :asserts)
  Assert = Data.define(:line, :pattern, :flags, :string, :encoding, :string_encoding, :pos, :all, :result)

  OPTIONS = %w[enc string_enc].freeze

  HEADER = /\A>\s*\*\*テストケース\*\*\s*[:：]\s*`([^`]+)`/
  ASSERT = %r{
    \A>\s*\*\s*`/(?<pattern>(?:\\.|\[(?:\\.|[^\]])*\]|[^/\\\[])*)/(?<flags>[a-z]*)\s*=~\s*"(?<string>(?:\\.|[^"\\])*)"`
    (?:\s*\((?<options>(?:enc|string_enc)=[^)]+)\))?
    (?:\s*at\s+(?<pos>\d+))?
    \s*=>\s*(?<result>.*?)
    (?:\s*\(onigmo=.*\))?\s*\z
  }x

  def self.all
    Dir.glob(File.join(SPEC_DIR, '*.md')).flat_map { read(it) }
  end

  def self.read(file)
    cases = []
    in_code_block = false
    File.foreach(file).with_index(1) do |line, number|
      line = line.chomp
      in_code_block = !in_code_block if line.start_with?('```')
      next if in_code_block

      if (m = HEADER.match(line))
        cases << Case.new(name: m[1], file:, asserts: [])
      elsif line.match?(/\A>\s*\*\s*`/)
        cases.last.asserts << read_line(line, "#{File.basename(file)}:#{number}")
      end
    end
    cases
  end

  def self.read_line(line, where)
    m = ASSERT.match(line) or raise "#{where}: cannot read the test case: #{line}"
    options = parse_options(m[:options], where)
    result = parse_result(m[:result])
    Assert.new(
      line: where,
      pattern: m[:pattern].gsub('\/', '/'),
      flags: m[:flags],
      string: m[:string],
      encoding: options.fetch('enc', 'UTF-8'),
      string_encoding: options['string_enc'] || options.fetch('enc', 'UTF-8'),
      pos: (m[:pos] || '0').to_i,
      all: result.first == :matches,
      result:
    )
  end

  def self.parse_options(text, where)
    return {} unless text

    text.split(/\s*,\s*/).to_h do |option|
      key, value = option.split('=', 2)
      raise "#{where}: unknown option: #{option}" unless OPTIONS.include?(key) && value

      [key, value]
    end
  end

  def self.parse_result(text)
    case text
    when /\AMATCH `\[(.*)\]`\z/
      [:match, parse_ranges(Regexp.last_match(1))]
    when /\AMATCHES `\[(.*)\]`\z/
      [:matches, Regexp.last_match(1).scan(/\[([^\[\]]*)\]/).map { |(match)| parse_ranges(match) }]
    when 'NO MATCH' then [:no_match]
    when /\AERROR `([A-Z][A-Z0-9_]*)`\z/ then [:error, Regexp.last_match(1)]
    else raise "cannot read the result: #{text}"
    end
  end

  def self.parse_ranges(text)
    text.scan(/\(\s*(\d+)\s*,\s*(\d+)\s*\)|nil/).map { |b, e| b && [b.to_i, e.to_i] }
  end

  module Inputs
    ENCODINGS = Naraku::Encoding.constants.map { Naraku::Encoding.const_get(it) }
                                          .grep(Naraku::Encoding).to_h { [it.name, it] }.freeze

    PLACEHOLDERS = { 'TAB' => "\t", 'LF' => "\n", 'VT' => "\v", 'FF' => "\f", 'CR' => "\r" }.freeze

    FLAG_OPTIONS = {
      'i' => { ignore_case: true },
      'm' => { dot_allows_newline: true },
      'x' => { extended_mode: true },
      'a' => { char_type_is_ascii_only: true, posix_char_class_is_ascii_only: true },
    }.freeze

    # As in Ruby, `n` does not fix the encoding, and makes a pattern of no
    # encoding, which a Unicode escape does not make one of UTF-8.
    ENCODING_FLAGS = {
      'u' => ['UTF-8', true, false],
      'e' => ['EUC-JP', true, false],
      's' => ['Windows-31J', true, false],
      'n' => ['ASCII-8BIT', false, true],
    }.freeze

    ERROR_NAMES = Naraku::ErrorCode.constants.to_h { [Naraku::ErrorCode.const_get(it), it.to_s] }.freeze

    # Naraku has no error code for it.
    INCOMPATIBLE_ENCODING = 'INCOMPATIBLE_ENCODING'

    Pattern = Data.define(:bytes, :encoding, :fixed_encoding, :no_encoding, :options)

    module_function

    def pattern_of(assert)
      options = {}
      pattern_encoding = assert.encoding
      fixed_encoding = no_encoding = false
      assert.flags.each_char do |flag|
        if (encoding_flag = ENCODING_FLAGS[flag])
          pattern_encoding, fixed_encoding, no_encoding = encoding_flag
        else
          options.merge!(FLAG_OPTIONS.fetch(flag) { yield flag })
        end
      end
      Pattern.new(
        bytes: encode_pattern(assert.pattern, assert.encoding, pattern_encoding),
        encoding: ENCODINGS.fetch(pattern_encoding), fixed_encoding:, no_encoding:, options:
      )
    end

    def string_of(assert)
      [encode_string(assert.string, assert.encoding, assert.string_encoding), ENCODINGS.fetch(assert.string_encoding)]
    end

    # The placeholders are replaced after the encoding.
    def encode_pattern(pattern, script, encoding)
      pattern.split(/(<(?:TAB|LF|VT|FF|CR|x\h\h|PARENS\*\d+)>)/).map do |part|
        if (m = part.match(/\A<x(\h\h)>\z/))
          m[1].to_i(16).chr.b
        elsif (m = part.match(/\A<PARENS\*(\d+)>\z/))
          transcode('()' * m[1].to_i, script, encoding)
        elsif (m = part.match(/\A<(\w+)>\z/)) && PLACEHOLDERS.key?(m[1])
          transcode(PLACEHOLDERS.fetch(m[1]), script, encoding)
        else
          transcode(part, script, encoding)
        end
      end.join.b
    end

    # The string is a Ruby string literal (with its escapes) in the script
    # encoding: an escape of a byte (`\xHH`) is the byte itself, and the other
    # characters are encoded.
    def encode_string(string, script, encoding)
      string.scan(/\\x\h{1,2}|\\[0-7]{1,3}|\\u\{[^}]*\}|\\u\h{4}|\\.|./m).map do |token|
        if token.start_with?('\x')
          token[2..].to_i(16).chr.b
        elsif token.match?(/\A\\[0-7]/)
          token[1..].to_i(8).chr.b
        elsif token.start_with?('\\')
          transcode("\"#{token}\"".undump, script, encoding)
        else
          transcode(token, script, encoding)
        end
      end.join.b
    end

    # For ASCII-8BIT, the bytes in the script encoding, as a literal of Ruby
    # with `n`.
    def transcode(text, script, encoding)
      encoding == 'ASCII-8BIT' ? text.encode(script).b : text.encode(encoding).b
    end
  end
end
