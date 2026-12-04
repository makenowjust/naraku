# frozen_string_literal: true

# The test cases written in the specification (`docs/ja/spec/*.md`), read as
# the format of `docs/ja/spec/README.md` describes:
#
#   > **テストケース**: `<name>`
#   >
#   > * `/<pattern>/<flags> =~ "<string>"` (enc=<encoding>) at <pos> => <result> (onigmo=<result>)
module SpecCases
  SPEC_DIR = File.expand_path('../../docs/ja/spec', __dir__)

  Case = Data.define(:name, :file, :asserts)
  Assert = Data.define(:line, :pattern, :flags, :string, :encoding, :pos, :result)

  HEADER = /\A>\s*\*\*テストケース\*\*\s*[:：]\s*`([^`]+)`/
  ASSERT = %r{
    \A>\s*\*\s*`/(?<pattern>(?:\\.|\[(?:\\.|[^\]])*\]|[^/\\\[])*)/(?<flags>[a-z]*)\s*=~\s*"(?<string>(?:\\.|[^"\\])*)"`
    (?:\s*\(enc=(?<encoding>[^)]+)\))?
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
        m = ASSERT.match(line) or raise "#{file}:#{number}: cannot read the test case: #{line}"
        cases.last.asserts << Assert.new(
          line: "#{File.basename(file)}:#{number}",
          pattern: m[:pattern].gsub('\/', '/'),
          flags: m[:flags],
          string: m[:string],
          encoding: m[:encoding] || 'UTF-8',
          pos: (m[:pos] || '0').to_i,
          result: parse_result(m[:result])
        )
      end
    end
    cases
  end

  # `[:match, [[b, e], [b, e] or nil, ...]]`, `[:no_match]` or `[:error, message]`.
  def self.parse_result(text)
    case text
    when /\AMATCH `\[(.*)\]`\z/
      [:match, Regexp.last_match(1).scan(/\(\s*(\d+)\s*,\s*(\d+)\s*\)|nil/).map { |b, e| b && [b.to_i, e.to_i] }]
    when 'NO MATCH' then [:no_match]
    when /\AERROR `"(.*)"`\z/ then [:error, Regexp.last_match(1)]
    else raise "cannot read the result: #{text}"
    end
  end
end
