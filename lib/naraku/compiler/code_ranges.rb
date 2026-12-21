# frozen_string_literal: true

module Naraku
  class Compiler
    # Sets of codes as sorted arrays of ranges that neither overlap nor touch.
    # @nodoc
    module CodeRanges
      MAX_CODE = 0xFFFF_FFFF #: u32

      # In `disjoint_union` and `disjoint?`, the ranges of a set of more ranges
      # are not sorted again with the others.
      SORTED_SET = 8 #: usize

      # @kikyo skip
      ALL = [0..MAX_CODE].freeze #: Array[Range[Integer]]
      # @kikyo skip
      EMPTY = [].freeze #: Array[Range[Integer]]

      module_function

      # @kikyo c_ext
      #: (Array[C::code_range] ranges) -> Array[C::code_range]
      def normalize(ranges) = merge_sorted(ranges.sort_by(&:first))

      # @kikyo c_ext
      #: (Array[C::code_range] a, Array[C::code_range] b) -> Array[C::code_range]
      def union(a, b)
        joined = a + b
        joined.sort_by!(&:first)
        merge_sorted(joined)
      end

      #: (Array[C::code_range] sorted) -> Array[C::code_range]
      def merge_sorted(sorted)
        merged = [] #: Array[C::code_range]
        sorted.each do |range|
          if merged.empty? || range.first > merged.last.last + 1
            merged << range
          elsif range.last > merged.last.last
            merged[merged.size - 1] = merged.last.first..range.last
          end
        end
        merged
      end

      # @kikyo c_ext
      #: (Array[C::code_range] a) -> Array[C::code_range]
      def complement(a)
        result = [] #: Array[C::code_range]
        next_code = 0 #: i64
        a.each do |range|
          result << (next_code..(range.first - 1)) if range.first > next_code
          next_code = range.last + 1
        end
        result << (next_code..MAX_CODE) if next_code <= MAX_CODE
        result
      end

      # @kikyo c_ext
      #: (Array[C::code_range] a, Array[C::code_range] b) -> Array[C::code_range]
      def intersection(a, b)
        result = [] #: Array[C::code_range]
        i = j = 0 #: usize
        while i < a.size && j < b.size
          first = [a[i].first, b[j].first].max
          last = [a[i].last, b[j].last].min
          result << (first..last) if first <= last
          a[i].last < b[j].last ? i += 1 : j += 1
        end
        result
      end

      # @kikyo c_ext
      #: (Array[C::code_range] a, Array[C::code_range] b) -> Array[C::code_range]
      def difference(a, b) = intersection(a, complement(b))

      # @kikyo c_ext
      #: (Array[C::code_range] a, u32 code) -> bool
      def include?(a, code)
        i = a.bsearch_index { it.last >= code } || a.size
        i < a.size && a[i].first <= code
      end

      # The union of the sets, or nil if two of them have a code in common.
      #
      #: (Array[Array[C::code_range]] sets) -> Array[C::code_range]?
      def disjoint_union(sets)
        return [] if sets.empty?
        return sets[0] if sets.size == 1

        union = [] #: Array[C::code_range]
        sorted = [] #: Array[C::code_range]
        sets.each do |set|
          if set.size > SORTED_SET
            merged = disjoint_merge(union, set)
            return nil if merged.nil?

            union = merged
          else
            set.each { sorted << it }
          end
        end
        sorted.sort_by!(&:first)
        disjoint_merge(union, sorted)
      end

      # Whether no two of the sets have a code in common.
      #
      #: (Array[Array[C::code_range]] sets) -> bool
      def disjoint?(sets)
        size = 0 #: usize
        sets.each { size += it.size unless it.size > SORTED_SET }
        sorted = Array.new(size, 0..0) #: Array[C::code_range]
        large = [] #: Array[Array[C::code_range]]
        at = 0 #: usize
        sets.each do |set|
          if set.size > SORTED_SET
            large << set
          else
            set.each do |range|
              sorted[at] = range
              at += 1
            end
          end
        end
        sorted.sort_by!(&:first)
        k = 1 #: usize
        while k < sorted.size
          return false if sorted[k].first <= sorted[k - 1].last

          k += 1
        end
        large.each_with_index do |set, l|
          return false if intersect?(set, sorted)

          m = 0 #: usize
          while m < l
            return false if intersect?(set, large[m])

            m += 1
          end
        end
        true
      end

      #: (Array[C::code_range] a, Array[C::code_range] b) -> bool
      def intersect?(a, b)
        small = a.size <= b.size ? a : b
        large = a.size <= b.size ? b : a
        small.each do |range|
          i = large.bsearch_index { it.last >= range.first } || large.size
          return true if i < large.size && large[i].first <= range.last
        end
        false
      end

      #: (Array[C::code_range] a, Array[C::code_range] b) -> Array[C::code_range]?
      def disjoint_merge(a, b)
        merged = [] #: Array[C::code_range]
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
