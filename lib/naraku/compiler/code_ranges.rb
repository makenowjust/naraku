# frozen_string_literal: true

module Naraku
  class Compiler
    # Sets of codes as sorted arrays of ranges that neither overlap nor touch.
    module CodeRanges # :nodoc:
      MAX_CODE = 0xFFFF_FFFF #: u32

      # @rbs skip
      ALL = [0..MAX_CODE].freeze
      # @rbs skip
      EMPTY = [].freeze

      module_function

      #: (Array[C::range] ranges) -> Array[C::range]
      def normalize(ranges)
        merged = [] #: Array[C::range]
        ranges.sort_by(&:first).each do |range|
          if merged.empty? || range.first > merged.last.last + 1
            merged << range
          elsif range.last > merged.last.last
            merged[merged.size - 1] = merged.last.first..range.last
          end
        end
        merged
      end

      #: (Array[C::range] a, Array[C::range] b) -> Array[C::range]
      def union(a, b) = normalize(a + b)

      #: (Array[C::range] a) -> Array[C::range]
      def complement(a)
        result = [] #: Array[C::range]
        next_code = 0 #: i64
        a.each do |range|
          result << (next_code..(range.first - 1)) if range.first > next_code
          next_code = range.last + 1
        end
        result << (next_code..MAX_CODE) if next_code <= MAX_CODE
        result
      end

      #: (Array[C::range] a, Array[C::range] b) -> Array[C::range]
      def intersection(a, b)
        result = [] #: Array[C::range]
        i = j = 0 #: usize
        while i < a.size && j < b.size
          first = [a[i].first, b[j].first].max
          last = [a[i].last, b[j].last].min
          result << (first..last) if first <= last
          a[i].last < b[j].last ? i += 1 : j += 1
        end
        result
      end

      #: (Array[C::range] a, Array[C::range] b) -> Array[C::range]
      def difference(a, b) = intersection(a, complement(b))

      #: (Array[C::range] a, u32 code) -> bool
      def include?(a, code)
        i = a.bsearch_index { it.last >= code } || a.size
        i < a.size && a[i].first <= code
      end

      # The union of the sets, merged in pairs, or nil if two of them have a
      # code in common.
      #
      #: (Array[Array[C::range]] sets) -> Array[C::range]?
      def disjoint_union(sets)
        level = sets
        while level.size > 1
          merged = [] #: Array[Array[C::range]]
          k = 0 #: usize
          while k + 1 < level.size
            union = disjoint_merge(level[k], level[k + 1])
            return nil if union.nil?

            merged << union
            k += 2
          end
          merged << level[k] if k < level.size
          level = merged
        end
        level.empty? ? [] : level[0]
      end

      #: (Array[C::range] a, Array[C::range] b) -> Array[C::range]?
      def disjoint_merge(a, b)
        merged = [] #: Array[C::range]
        i = j = 0 #: usize
        while i < a.size || j < b.size
          from_a = j == b.size || (i < a.size && a[i].first < b[j].first)
          range = from_a ? a[i] : b[j]
          if from_a
            i += 1
          else
            j += 1
          end
          if merged.empty? || range.first > merged.last.last + 1
            merged << range
          elsif range.first <= merged.last.last
            return nil
          elsif range.last > merged.last.last
            merged[merged.size - 1] = merged.last.first..range.last
          end
        end
        merged
      end
    end
  end
end
