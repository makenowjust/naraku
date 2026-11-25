# frozen_string_literal: true

# A tool to extract the case mapping of the compat charsets (D-7) from Ruby
# once. It is not used by the build or the tests.
#
# In a compat charset, the case folding of regular expressions and the case
# mapping of strings (`String#upcase` and so on) are different data in Ruby
# (e.g. Shift_JIS folds full-width letters in `/i`, but `String#upcase` changes
# only ASCII). This tool extracts the latter into
# `tools/compat/NAME.casemap.extracted.txt`. The fixes, if any, are in
# `tools/compat/NAME.casemap.fixes.txt`, written by hand.
#
# Usage (with Ruby EXTRACTED_FROM_VERSION):
#
#   ruby tools/extract_compat_case_map.rb ENCODING > tools/compat/NAME.casemap.extracted.txt

EXTRACTED_FROM_VERSION = '4.0.10'

abort "the compat charsets are extracted from Ruby #{EXTRACTED_FROM_VERSION} (this is #{RUBY_VERSION})" unless RUBY_VERSION == EXTRACTED_FROM_VERSION

enc = Encoding.find(ARGV[0] || abort('usage: extract_compat_case_map.rb ENCODING'))

def char(code, enc)
  (code < 0x100 ? code.chr.b : [code].pack('n').b).force_encoding(enc)
end

codes = (0x00..0xFF).to_a
codes += (0x8000..0xFFFF).to_a if enc.name == 'Shift_JIS'
codes.select! do |code|
  str = char(code, enc)
  str.valid_encoding? && str.length == 1
end

# The operations on one character. `capitalize` is the mapping of the first
# character (the others are mapped by `downcase`).
OPS = {
  'upcase' => ->(s, opts) { s.upcase(*opts) },
  'downcase' => ->(s, opts) { s.downcase(*opts) },
  'capitalize' => ->(s, opts) { s.capitalize(*opts) },
  'swapcase' => ->(s, opts) { s.swapcase(*opts) },
  'fold' => ->(s, opts) { s.downcase(:fold, *opts) },
}.freeze

OPTIONS = {
  'none' => [],
  'ascii' => [:ascii],
  'turkic' => [:turkic],
}.freeze

puts "# The case mapping of the compat charset for #{enc.name}, extracted as it is by tools/extract_compat_case_map.rb."
puts '# DO NOT EDIT. The fixes are in the .casemap.fixes.txt file next to this.'
puts '#'
puts '#   map OP OPTION CODE TO...'
puts '#'
puts '# Only the characters that the operation changes are listed.'
puts "ruby #{RUBY_VERSION} #{RUBY_REVISION[0, 10]}"
puts "encoding #{enc.name}"

codes.each do |code|
  str = char(code, enc)
  OPS.each do |op, fn|
    OPTIONS.each do |option, opts|
      result =
        begin
          fn.call(str, opts)
        rescue ArgumentError
          next
        end
      to = result.codepoints
      next if to == [code]

      puts "map #{op} #{option} #{format('%X', code)} #{to.map { format('%X', it) }.join(' ')}"
    end
  end
end
