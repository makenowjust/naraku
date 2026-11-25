# frozen_string_literal: true

# A tool to extract the compat charsets (D-7) from Ruby once. It is not used by
# the build or the tests.
#
# A compat charset reproduces the character properties and the case folding of
# Ruby (Onigmo) for a non-Unicode encoding. The source of truth in the
# repository is two files per charset:
#
# - `tools/compat/NAME.extracted.txt`: the table extracted from Ruby
#   EXTRACTED_FROM_VERSION as it is, made by this tool. It records the version
#   and the revision of Ruby. Do not edit it by hand.
# - `tools/compat/NAME.fixes.txt` (optional): the fixes, one per item of
#   `docs/ja/design/encoding-design/behavior-changes.md`, written by hand.
#
# `tools/gen_compat_charset.rb` makes the C tables from the two files at build
# time, without Ruby's regular expressions.
#
# Usage (with Ruby EXTRACTED_FROM_VERSION):
#
#   ruby tools/extract_compat_charset.rb UNICODE_VERSION ENCODING > tools/compat/NAME.extracted.txt

require_relative 'unicode/cprop_catalog'

# The version of Ruby the extracted tables come from (revision a704b7cd95).
EXTRACTED_FROM_VERSION = '4.0.10'

abort "the compat charsets are extracted from Ruby #{EXTRACTED_FROM_VERSION} (this is #{RUBY_VERSION})" unless RUBY_VERSION == EXTRACTED_FROM_VERSION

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

# Returns `[cprop, members, name]` for each property the charset has. `name` is
# the name that `\p{...}` accepts, or `nil` when the property is not accepted by
# `\p{...}` but is needed for a POSIX bracket (e.g. `XPosixPunct` for
# `[[:punct:]]` in non-Unicode encodings).
def extract_props(cat, enc, codes)
  props = []
  cat.cprops.each do |cprop|
    name, regexp = cprop.possible_names.lazy.filter_map do |candidate|
      [candidate, Regexp.new("\\A\\p{#{candidate}}\\z".encode(enc))]
    rescue RegexpError, EncodingError, ArgumentError
      nil
    end.first
    next unless regexp

    members = codes.select { |code| regexp.match?(char(code, enc)) }.to_set
    props << [cprop, members, name]
  end

  POSIX_BRACKETS.each do |bracket, constant_name|
    regexp = Regexp.new("\\A[[:#{bracket}:]]\\z".encode(enc))
    members = codes.select { |code| regexp.match?(char(code, enc)) }.to_set
    entry = props.find { |cprop, _, _| cprop.constant_name == constant_name }
    if entry
      raise "[[:#{bracket}:]] differs from \\p{#{constant_name}} in #{enc}" unless entry[1] == members
    else
      cprop = cat.cprops.find { it.constant_name == constant_name }
      props << [cprop, members, nil]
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

def format_result(enc, result)
  lines = []
  lines << "# The compat charset for #{enc.name}, extracted as it is by tools/extract_compat_charset.rb."
  lines << '# DO NOT EDIT. The fixes are in the .fixes.txt file next to this.'
  lines << "ruby #{RUBY_VERSION} #{RUBY_REVISION[0, 10]}"
  lines << "encoding #{enc.name}"
  result[:props].each do |cprop, members, name|
    ranges = ranges_of(result[:codes], members).map { |a, b| format('%X-%X', a, b) }
    keyword = name ? 'prop' : 'prop_internal'
    lines << [keyword, cprop.constant_name, name || cprop.name, *ranges].join(' ')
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

version, enc_name = ARGV
abort 'usage: extract_compat_charset.rb UNICODE_VERSION ENCODING' unless version && enc_name

enc = Encoding.find(enc_name)
print format_result(enc, extract(version, enc))
