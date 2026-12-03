# frozen_string_literal: true

# The codes that begin a constant name of Ruby in a charset other than the
# Unicode charset (as Ruby's `rb_sym_constant_char_p` for a non-Unicode
# encoding): an uppercase code, or a code neither uppercase nor lowercase that
# the case folding changes (the full folding when the code has one, otherwise
# the simple one, as `nk_encoding_fold` with `NK_FOLD_DEFAULT`).
#
# The sets are made at build time, so that `nk_encoding_starts_constant`
# answers with one lookup. The ranges are arrays of `[from, to]`.
module ConstantStart
  module_function

  # Sorts and merges `ranges` (adjacent ones too).
  def normalize(ranges)
    ranges.sort.each_with_object([]) do |(a, b), merged|
      if merged.last && merged.last[1] + 1 >= a
        merged.last[1] = [merged.last[1], b].max
      else
        merged << [a, b]
      end
    end
  end

  # Whether the normalized `ranges` contain `code`.
  def include?(ranges, code)
    i = ranges.bsearch_index { |_, b| b >= code }
    !i.nil? && ranges[i][0] <= code
  end

  # The codes whose folding (`CompatCharset::Fold`s) changes them.
  def changed_by_folding(folds)
    folds.group_by(&:code).filter_map do |code, entries|
      folding = entries.find(&:full_only) || entries.find { !it.full_only }
      code if folding && folding.to != [code]
    end
  end

  # The set: `upper` (ranges), and the codes of `folded` (changed by the
  # folding) for which `lower` (a predicate) is false.
  def set(upper:, folded:, lower:)
    normalize(upper + folded.reject { lower.call(it) }.map { [it, it] })
  end

  # Writes the set `ranges` as the `ink_constant_start_set_t` named `symbol`
  # (`static` when `static`), with the static array of the ranges above 0xFF
  # (`PREFIX_CONSTANT_START_RANGES`, when there are some).
  def emit(prefix, symbol, ranges, static:)
    bytes = [0, 0, 0, 0]
    wide = []
    ranges.each do |a, b|
      (a..[b, 0xFF].min).each { bytes[it / 64] |= 1 << (it % 64) } if a <= 0xFF
      wide << [[a, 0x100].max, b] if b > 0xFF
    end
    unless wide.empty?
      puts "static const uint32_t #{prefix}_CONSTANT_START_RANGES[] = {"
      wide.each_slice(4) { |slice| puts "  #{slice.map { |a, b| format('0x%X, 0x%X,', a, b) }.join(' ')}" }
      puts '};'
      puts
    end
    puts "#{'static ' if static}const ink_constant_start_set_t #{symbol} = {"
    puts "  .bytes = {#{bytes.map { format('0x%XULL', it) }.join(', ')}},"
    puts "  .range_count = #{wide.size},"
    puts "  .ranges = #{wide.empty? ? 'NULL' : "#{prefix}_CONSTANT_START_RANGES"},"
    puts '};'
  end
end
