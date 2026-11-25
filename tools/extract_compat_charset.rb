# frozen_string_literal: true

# Extracts the behavior of a "compat charset" (D-7) from the reference Ruby.
#
# A compat charset reproduces the character properties and the case folding of
# the current Ruby (Onigmo) for a non-Unicode encoding. This script probes the
# reference Ruby exhaustively, applies the intended differences listed in
# `docs/ja/design/encoding-design/behavior-changes.md`, and writes the result
# as a text file under `tools/compat/`. The C tables are generated from that
# file by `tools/gen_compat_charset.rb`, so building Naraku does not depend on
# the Ruby used for the build.
#
# Usage (run with the reference Ruby, i.e. the latest release):
#
#   mise exec ruby@4.0.10 -- ruby tools/extract_compat_charset.rb UNICODE_VERSION ENCODING > tools/compat/NAME.txt
#   mise exec ruby@4.0.10 -- ruby tools/extract_compat_charset.rb UNICODE_VERSION ENCODING --check tools/compat/NAME.txt
#
# `--check` re-extracts the behavior and reports any difference from the file
# other than the intended ones.

require_relative 'reference_ruby'
require_relative 'unicode/cprop_catalog'

unless RUBY_VERSION == REFERENCE_RUBY_VERSION
  abort "the compat charsets must be extracted with the reference Ruby #{REFERENCE_RUBY_VERSION} (this is #{RUBY_VERSION})"
end

# Intended differences from the reference Ruby (behavior-changes.md).
# Each entry adds codes to (or removes codes from) a property, keyed by the
# constant name of the property.
INTENDED_DIFFS = {
  'Shift_JIS' => [
    # C-6: `\p{Katakana}` does not match half-width katakana although Onigmo's
    # table (`CR_Katakana` in `enc/shift_jis.h`) contains them.
    { id: 'C-6', prop: 'SCRIPT_KATAKANA', add: [0xA6..0xAF, 0xB1..0xDD] },
  ],
}.freeze

def valid_codes(enc)
  codes = (0x00..0xFF).to_a
  codes += (0x8000..0xFFFF).to_a if enc.name == 'Shift_JIS'
  codes.select do |code|
    str = code < 0x100 ? code.chr.b : [code].pack('n').b
    str.force_encoding(enc)
    str.valid_encoding? && str.length == 1
  end
end

def char(code, enc)
  (code < 0x100 ? code.chr.b : [code].pack('n').b).force_encoding(enc)
end

# Returns the ranges of `members` (a sorted subset of `codes`). Codes that are
# not valid characters are "don't care", so a range may span them.
def ranges_of(codes, members)
  ranges = []
  current = nil
  codes.each do |code|
    if members.include?(code)
      if current
        current[1] = code
      else
        current = [code, code]
      end
    elsif current
      ranges << current
      current = nil
    end
  end
  ranges << current if current
  ranges
end

# POSIX bracket names and the properties they correspond to.
POSIX_BRACKETS = {
  'alnum' => 'ALNUM', 'alpha' => 'ALPHA', 'blank' => 'BLANK', 'cntrl' => 'CNTRL', 'digit' => 'DIGIT',
  'graph' => 'GRAPH', 'lower' => 'LOWER', 'print' => 'PRINT', 'punct' => 'XPOSIXPUNCT', 'space' => 'SPACE',
  'upper' => 'UPPER', 'xdigit' => 'XDIGIT', 'word' => 'WORD', 'ascii' => 'ASCII'
}.freeze

# Returns `[cprop, members, named]` for each property the charset has. `named`
# is false when the property is not accepted by `\p{...}` but is needed for a
# POSIX bracket (e.g. `XPosixPunct` for `[[:punct:]]` in non-Unicode encodings).
def extract_props(cat, enc, codes)
  props = []
  cat.cprops.each do |cprop|
    regexp = cprop.possible_names.lazy.filter_map do |name|
      Regexp.new("\\A\\p{#{name}}\\z".encode(enc))
    rescue RegexpError, EncodingError, ArgumentError
      nil
    end.first
    next unless regexp

    members = codes.select { |code| regexp.match?(char(code, enc)) }.to_set
    props << [cprop, members, true]
  end

  POSIX_BRACKETS.each do |bracket, constant_name|
    regexp = Regexp.new("\\A[[:#{bracket}:]]\\z".encode(enc))
    members = codes.select { |code| regexp.match?(char(code, enc)) }.to_set
    entry = props.find { |cprop, _, _| cprop.constant_name == constant_name }
    if entry
      raise "[[:#{bracket}:]] differs from \\p{#{constant_name}} in #{enc}" unless entry[1] == members
    else
      cprop = cat.cprops.find { it.constant_name == constant_name }
      props << [cprop, members, false]
    end
  end

  props.sort_by { |cprop, _, _| cprop.id }
end

def extract_folds(enc, codes)
  chars = codes.map { |code| char(code, enc) }
  # One character per line, so that a single-character pattern cannot match
  # across characters.
  text = chars.join("\n".encode(enc))
  offsets = {}
  pos = 0
  codes.each_with_index do |code, i|
    offsets[pos] = code
    pos += chars[i].bytesize + 1
  end

  partners = {}
  codes.each_with_index do |code, i|
    regexp = Regexp.new(Regexp.escape(chars[i]), Regexp::IGNORECASE)
    found = []
    text.scan(regexp) { found << offsets[Regexp.last_match.byteoffset(0)[0]] }
    found.compact!
    found.uniq!
    partners[code] = found.sort unless found == [code]
  end

  # Multi-character folds onto ASCII letters (e.g. `ß` and `ss` in ISO-8859-1).
  letters = [*'a'..'z', *'A'..'Z']
  multi = {}
  codes.each_with_index do |code, i|
    next if code < 0x80

    regexp = Regexp.new("\\A#{Regexp.escape(chars[i])}\\z", Regexp::IGNORECASE)
    letters.each do |a|
      letters.each do |b|
        next unless regexp.match?((a + b).encode(enc))

        (multi[code] ||= []) << (a + b).downcase
      end
    end
  end

  [partners, multi.transform_values(&:uniq)]
end

def representative(members, enc)
  folded = members.select do |code|
    utf8 = char(code, enc).encode('UTF-8')
    utf8.downcase(:fold) == utf8
  rescue EncodingError
    false
  end
  (folded.empty? ? members : folded).min
end

def extract(version, enc)
  cat = Unicode::CpropCatalog.new(version)
  codes = valid_codes(enc)
  props = extract_props(cat, enc, codes)
  partners, multi = extract_folds(enc, codes)

  classes = []
  seen = Set.new
  partners.each do |code, list|
    next if seen.include?(code)

    members = ([code] + list).uniq.sort
    members.each { seen << it }
    classes << members
  end

  { codes:, props:, classes:, multi: }
end

def apply_intended_diffs(enc, result)
  (INTENDED_DIFFS[enc.name] || []).each do |diff|
    entry = result[:props].find { |cprop, _, _| cprop.constant_name == diff[:prop] }
    raise "unknown property #{diff[:prop]}" unless entry

    diff.fetch(:add, []).each { |range| range.each { entry[1] << it } }
    diff.fetch(:remove, []).each { |range| range.each { entry[1].delete(it) } }
  end
end

def format_result(enc, result)
  lines = []
  lines << "# Compat charset for #{enc.name}, extracted from ruby #{RUBY_VERSION} by tools/extract_compat_charset.rb."
  lines << '# DO NOT EDIT. Intended differences from Ruby are listed in INTENDED_DIFFS of the script.'
  (INTENDED_DIFFS[enc.name] || []).each do |diff|
    lines << "# intended: #{diff[:id]} #{diff[:prop]}"
  end
  lines << "encoding #{enc.name}"
  result[:props].each do |cprop, members, named|
    ranges = ranges_of(result[:codes], members)
    keyword = named ? 'prop' : 'prop_internal'
    lines << "#{keyword} #{cprop.constant_name} #{ranges.map { |a, b| format('%X-%X', a, b) }.join(' ')}".rstrip
  end
  result[:classes].each do |members|
    rep = representative(members, enc)
    members.each do |code|
      next if code == rep

      lines << format('fold %X %X', code, rep)
    end
  end
  result[:multi].sort.each do |code, list|
    list.each do |str|
      lines << "fold_full #{format('%X', code)} #{str.bytes.map { format('%X', it) }.join(' ')}"
    end
  end
  lines.join("\n") << "\n"
end

version, enc_name, mode, file = ARGV
abort 'usage: extract_compat_charset.rb UNICODE_VERSION ENCODING [--check FILE]' unless version && enc_name

enc = Encoding.find(enc_name)
result = extract(version, enc)
apply_intended_diffs(enc, result)
output = format_result(enc, result)

if mode == '--check'
  expected = File.read(file).lines.reject { it.start_with?('#', 'encoding ') }
  actual = output.lines.reject { it.start_with?('#', 'encoding ') }
  if expected == actual
    puts "OK: #{file} matches ruby #{RUBY_VERSION}"
  else
    puts "DIFF: #{file} does not match ruby #{RUBY_VERSION}"
    (expected - actual).each { puts "- #{it}" }
    (actual - expected).each { puts "+ #{it}" }
    exit 1
  end
else
  print output
end
