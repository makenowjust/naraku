# frozen_string_literal: true

module Naraku
  class Compiler
    # @rbs!
    #   # A range of codes, from the first code to the last.
    #   %a{fields: first last}
    #   type code_range = [u32, u32]

    # Sets of codes as arrays of ranges `[first, last]`, sorted, that neither
    # overlap nor touch. The operations take time in proportion to the
    # numbers of the ranges. It is translated to C (tools/lib/translator/README.md).
    module CodeRanges # :nodoc:
      # The largest code (of any encoding).
      MAX_CODE = 0xFFFF_FFFF #: u32

      # @rbs skip
      ALL = [[0, MAX_CODE].freeze].freeze
      # @rbs skip
      EMPTY = [].freeze

      module_function

      # Sorts and merges any ranges.
      #: (Array[code_range] ranges) -> Array[code_range]
      def normalize(ranges)
        merged = [] #: Array[code_range]
        ranges.sort_by(&:first).each do |first, last|
          if merged.empty? || first > merged.last[1] + 1
            merged << [first, last]
          elsif last > merged.last[1]
            merged.last[1] = last
          end
        end
        merged
      end

      #: (Array[code_range] a, Array[code_range] b) -> Array[code_range]
      def union(a, b) = normalize(a + b)

      #: (Array[code_range] a) -> Array[code_range]
      def complement(a)
        result = [] #: Array[code_range]
        next_code = 0 #: i64
        a.each do |first, last|
          result << [next_code, first - 1] if first > next_code
          next_code = last + 1
        end
        result << [next_code, MAX_CODE] if next_code <= MAX_CODE
        result
      end

      #: (Array[code_range] a, Array[code_range] b) -> Array[code_range]
      def intersection(a, b)
        result = [] #: Array[code_range]
        i = j = 0 #: usize
        while i < a.size && j < b.size
          first = [a[i][0], b[j][0]].max
          last = [a[i][1], b[j][1]].min
          result << [first, last] if first <= last
          a[i][1] < b[j][1] ? i += 1 : j += 1
        end
        result
      end

      #: (Array[code_range] a, Array[code_range] b) -> Array[code_range]
      def difference(a, b) = intersection(a, complement(b))

      # The ranges as `Naraku::Encoding#prop_ranges` gives them (Ruby ranges).
      #
      # @rbs skip
      def from_ruby_ranges(ranges) = normalize(ranges.map { [it.begin, it.end] })

      #: (Array[code_range] a, u32 code) -> bool
      def include?(a, code)
        i = a.bsearch_index { |_, last| last >= code } || a.size
        i < a.size && a[i][0] <= code
      end
    end
  end
end
