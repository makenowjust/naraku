# frozen_string_literal: true

module Naraku
  class Compiler
    # Sets of codes as arrays of ranges `[first, last]`, sorted, that neither
    # overlap nor touch. The operations take time in proportion to the
    # numbers of the ranges.
    module CodeRanges # :nodoc:
      # The largest code (of any encoding).
      MAX_CODE = 0xFFFF_FFFF

      ALL = [[0, MAX_CODE].freeze].freeze
      EMPTY = [].freeze

      module_function

      # Sorts and merges any ranges.
      def normalize(ranges)
        merged = []
        ranges.sort_by(&:first).each do |first, last|
          if merged.empty? || first > merged.last[1] + 1
            merged << [first, last]
          elsif last > merged.last[1]
            merged.last[1] = last
          end
        end
        merged
      end

      def union(a, b) = normalize(a + b)

      def complement(a)
        result = []
        next_code = 0
        a.each do |first, last|
          result << [next_code, first - 1] if first > next_code
          next_code = last + 1
        end
        result << [next_code, MAX_CODE] if next_code <= MAX_CODE
        result
      end

      def intersection(a, b)
        result = []
        i = j = 0
        while i < a.size && j < b.size
          first = [a[i][0], b[j][0]].max
          last = [a[i][1], b[j][1]].min
          result << [first, last] if first <= last
          a[i][1] < b[j][1] ? i += 1 : j += 1
        end
        result
      end

      def difference(a, b) = intersection(a, complement(b))

      # The ranges as `Naraku::Encoding#prop_ranges` gives them (Ruby ranges).
      def from_ruby_ranges(ranges) = normalize(ranges.map { [it.begin, it.end] })

      def include?(a, code)
        a.bsearch { |_, last| last >= code }&.then { |first, _| first <= code } || false
      end
    end
  end
end
