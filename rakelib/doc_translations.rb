# frozen_string_literal: true

require 'digest'
require 'uri'

module DocTranslations
  class Error < StandardError; end

  LANGUAGES = %w[ja en].freeze

  NOTICE = 'The maintainers update the English translations, so a contributor does not need to do anything about these differences.'

  FRONTMATTER = /\A---\r?\n(.*?)^---[ \t]*(?:\r?\n|\z)/m
  FIELD = /\A([A-Za-z0-9_]+):[ \t]*(.*?)[ \t]*\z/
  FENCE = /\A {0,3}(`{3,}|~{3,})/
  ATX_HEADING = /\A {0,3}\#{1,6}(?:[ \t]+(.*?))?[ \t]*\z/
  UNDERSCORE_EMPHASIS = /(?<![\p{Alnum}_])(_+)(?=\S)(.+?)(?<=\S)\1(?![\p{Alnum}_])/
  ESCAPED_START = 0xE000
  CODE_SPAN = /(?<!`)(`+)(?!`)(.*?)(?<!`)\1(?!`)/
  LINK = /\]\(\s*(?:<([^>\n]*)>|([^\s)]+))(?:\s+(?:"[^"]*"|'[^']*'))?\s*\)/
  SCHEME = %r{\A(?:[A-Za-z][A-Za-z0-9+.-]*:|//)}

  TEST_CASE_HEADERS = {
    'ja' => /\A>\s*\*\*テストケース\*\*\s*[:：]\s*`([^`]+)`/,
    'en' => /\A>\s*\*\*Test case\*\*\s*:\s*`([^`]+)`/,
  }.freeze
  TEST_CASE_LINE = /\A>\s*\*\s*`/

  module_function

  def check(root)
    files = LANGUAGES.flat_map do |language|
      Dir.glob('**/*.md', base: File.join(root, 'docs', language)).map { File.join('docs', language, it) }
    end.sort
    texts = files.to_h { [it, File.read(File.join(root, it))] }
    anchors = Hash.new { |cache, file| cache[file] = anchors_of(texts[file] || File.read(File.join(root, file))) }
    failures = []
    files.each do |file|
      failures.concat(link_failures(root, file, texts[file], anchors))
      partner = partner_of(file)
      unless texts.key?(partner)
        failures << "#{partner}: missing (the translation of #{file})"
        next
      end
      failures.concat(frontmatter_failures(file, texts[file], partner, texts[partner]))
      failures.concat(test_case_failures(file, texts[file], partner, texts[partner])) if language_of(file) == 'ja'
    end
    failures
  end

  def stamp(root, path)
    file = docs_path(root, path)
    pair = [file, partner_of(file)]
    pair.each { raise Error, "#{it}: missing" unless File.file?(File.join(root, it)) }
    texts = pair.to_h { [it, File.read(File.join(root, it))] }
    pair.zip(pair.reverse).each do |target, source|
      fields = { 'translation' => translation_path(target), 'translation_sha256' => body_sha256(texts[source]) }
      File.write(File.join(root, target), with_fields(texts[target], fields))
    end
    pair
  end

  def docs_path(root, path)
    file = Pathname(File.expand_path(path, root)).relative_path_from(File.expand_path(root)).to_s
    unless LANGUAGES.any? { file.start_with?("docs/#{it}/") } && file.end_with?('.md')
      raise Error, "#{path}: not a Markdown file of #{LANGUAGES.map { "docs/#{it}" }.join(' or ')}"
    end

    file
  end

  def language_of(file) = file.split('/', 3)[1]

  def partner_of(file)
    _, language, rest = file.split('/', 3)
    File.join('docs', LANGUAGES.find { it != language }, rest)
  end

  def translation_path(file) = Pathname(partner_of(file)).relative_path_from(File.dirname(file)).to_s

  def split(text)
    m = FRONTMATTER.match(text)
    m ? [m[1], m.post_match] : [nil, text]
  end

  def fields_of(frontmatter)
    frontmatter.to_s.each_line.filter_map { FIELD.match(it.chomp)&.captures }.to_h
  end

  def body_sha256(text) = Digest::SHA256.hexdigest(split(text).last)

  def with_fields(text, fields)
    frontmatter, body = split(text)
    lines = frontmatter.to_s.each_line.map(&:chomp)
    fields.each do |key, value|
      line = "#{key}: #{value}"
      index = lines.index { FIELD.match(it)&.[](1) == key }
      index ? lines[index] = line : lines << line
    end
    "---\n#{lines.map { "#{it}\n" }.join}---\n#{body}"
  end

  def frontmatter_failures(file, text, partner, partner_text)
    fields = fields_of(split(text).first)
    failures = []
    expected = translation_path(file)
    case fields['translation']
    when nil then failures << "#{file}: no `translation: #{expected}` in the frontmatter"
    when expected then nil
    else failures << "#{file}: `translation` is `#{fields['translation']}`, not `#{expected}`"
    end
    case fields['translation_sha256']
    when nil then failures << "#{file}: no `translation_sha256` in the frontmatter"
    when body_sha256(partner_text) then nil
    else failures << "#{file}: `translation_sha256` is not the SHA-256 of the body of #{partner}, which has changed"
    end
    failures
  end

  def lines_outside_code(text)
    frontmatter, body = split(text)
    fence = nil
    body.each_line.with_index(frontmatter ? text.lines.size - body.lines.size + 1 : 1).filter_map do |line, number|
      line = line.chomp
      if fence
        fence = nil if line.match?(/\A {0,3}#{Regexp.escape(fence[0])}{#{fence.size},}[ \t]*\z/)
        next
      end
      if (m = FENCE.match(line))
        fence = m[1]
        next
      end
      [line, number]
    end
  end

  def test_cases(text, language)
    cases = []
    lines_outside_code(text).map(&:first).each do |line|
      if (m = TEST_CASE_HEADERS.fetch(language).match(line))
        cases << [m[1], []]
      elsif line.match?(TEST_CASE_LINE)
        cases << [nil, []] if cases.empty?
        cases.last.last << line
      end
    end
    cases
  end

  def test_case_failures(file, text, partner, partner_text)
    cases = test_cases(text, language_of(file))
    partner_cases = test_cases(partner_text, language_of(partner))
    return [] if cases == partner_cases

    names = cases.map(&:first)
    partner_names = partner_cases.map(&:first)
    failures = (names - partner_names).map { "#{partner}: no test case `#{it}` of #{file}" } +
               (partner_names - names).map { "#{partner}: the test case `#{it}` is not in #{file}" }
    failures << "#{partner}: the test cases are not in the order of #{file}" if failures.empty? && names != partner_names
    groups = cases.group_by(&:first)
    partner_cases.group_by(&:first).each do |name, partner_group|
      next unless (group = groups[name])

      group.zip(partner_group).each do |(_, lines), (_, partner_lines)|
        next if lines.nil? || partner_lines.nil? || lines == partner_lines

        missing = lines - partner_lines
        extra = partner_lines - lines
        details = missing.map { "\n  - #{it}" } + extra.map { "\n  + #{it}" }
        details = ["\n  (in another order)"] if details.empty?
        failures << "#{partner}: the lines of the test case `#{name}` differ from #{file}:#{details.join}"
      end
    end
    failures
  end

  def anchors_of(text)
    counts = Hash.new(0)
    lines_outside_code(text).filter_map do |line, _|
      next unless (m = ATX_HEADING.match(line))

      slug = slug(heading_text(m[1].to_s.sub(/(?:\A|[ \t]+)#+\z/, '')))
      count = counts[slug]
      counts[slug] += 1
      count.zero? ? slug : "#{slug}-#{count}"
    end
  end

  def slug(text) = text.downcase.gsub(/[^\p{Word}\- ]/, '').tr(' ', '-')

  def heading_text(source)
    parts = source.split(CODE_SPAN, -1)
    parts.each_slice(3).map do |plain, _, code|
      escaped = []
      plain = plain.gsub(/\\([[:punct:]&&[\x21-\x7e]])/) do
        escaped << Regexp.last_match(1)
        (ESCAPED_START + escaped.size - 1).chr(Encoding::UTF_8)
      end
      plain = plain.gsub(/!\[[^\]]*\]\([^)]*\)/, '').gsub(/\[([^\]]*)\]\([^)]*\)/, '\1').gsub(/<[^>]*>/, '')
      nil while plain.gsub!(UNDERSCORE_EMPHASIS, '\2')
      plain = plain.gsub(/[\u{E000}-\u{F8FF}]/) { escaped[it.ord - ESCAPED_START] }
      code = code[1...-1] if code&.match?(/\A .*[^ ].* \z/)
      "#{plain}#{code}"
    end.join
  end

  def link_failures(root, file, text, anchors)
    failures = []
    lines_outside_code(text).each do |line, number|
      line.gsub(CODE_SPAN, '').scan(LINK) do |angled, bare|
        destination = angled || bare
        next if destination.match?(SCHEME)

        failure = link_failure(root, file, destination, anchors)
        failures << "#{file}:#{number}: the link `#{destination}` #{failure}" if failure
      end
    end
    failures
  end

  def link_failure(root, file, destination, anchors)
    path, fragment = destination.split('#', 2).map { URI.decode_uri_component(it) }
    target =
      if path.empty? then file
      elsif path.start_with?('/') then Pathname(path.delete_prefix('/')).cleanpath.to_s
      else Pathname(File.dirname(file)).join(path).cleanpath.to_s
      end
    return 'leads out of the repository' if target == '..' || target.start_with?('../')
    return 'leads to no file' unless File.exist?(File.join(root, target))
    return if fragment.nil? || fragment.empty? || !target.start_with?('docs/') || !target.end_with?('.md')
    return if anchors[target].include?(fragment)

    "leads to no heading of #{target}"
  end
end
