# frozen_string_literal: true

# The test cases written in the specification (`docs/ja/spec/*.md`), read as
# the format of `docs/ja/spec/README.md` describes:
#
#   > **テストケース**: `<name>`
#   >
#   > * `/<pattern>/<flags> =~ "<string>"` (enc=<encoding>, string_enc=<encoding>) at <pos> => <result> (onigmo=<result>)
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
    (?:\s+(?<all>ALL))?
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

  # An assertion of a line (`where` is `file:line`).
  def self.read_line(line, where)
    m = ASSERT.match(line) or raise "#{where}: cannot read the test case: #{line}"
    options = parse_options(m[:options], where)
    Assert.new(
      line: where,
      pattern: m[:pattern].gsub('\/', '/'),
      flags: m[:flags],
      string: m[:string],
      encoding: options.fetch('enc', 'UTF-8'),
      string_encoding: options['string_enc'] || options.fetch('enc', 'UTF-8'),
      pos: (m[:pos] || '0').to_i,
      all: !m[:all].nil?,
      result: parse_result(m[:result])
    )
  end

  # `enc=UTF-16LE, string_enc=Shift_JIS`: the encoding of the script, and of
  # the string when it is not the one of the script.
  def self.parse_options(text, where)
    return {} unless text

    text.split(/\s*,\s*/).to_h do |option|
      key, value = option.split('=', 2)
      raise "#{where}: unknown option: #{option}" unless OPTIONS.include?(key) && value

      [key, value]
    end
  end

  # `[:match, [[b, e], [b, e] or nil, ...]]`, `[:no_match]` or `[:error, name]`
  # (the name of an error code, as `COMPLEMENT_OF_STRINGS`).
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

  # `(b, e), nil, ...` as `[[b, e], nil, ...]`.
  def self.parse_ranges(text)
    text.scan(/\(\s*(\d+)\s*,\s*(\d+)\s*\)|nil/).map { |b, e| b && [b.to_i, e.to_i] }
  end
end
