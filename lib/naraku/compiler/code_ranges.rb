# frozen_string_literal: true

module Naraku
  class Compiler
    # @rbs!
    #   # A range of codes, from the first code to the last.
    #   %a{fields: first last}
    #   type code_range = [u32, u32]

    # Sets of codes as arrays of ranges `[first, last]`, sorted, that neither
    # overlap nor touch. The operations take time in proportion to the
    # numbers of the ranges, but `normalize`, which sorts them.
    #
    # It is translated to C (tools/lib/translator/README.md).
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
        sorted = ranges.dup
        sort_by_first!(sorted) unless sorted_by_first?(sorted)
        merged = [] #: Array[code_range]
        sorted.each { |first, last| add(merged, first, last) }
        merged
      end

      #: (Array[code_range] a, Array[code_range] b) -> Array[code_range]
      def union(a, b)
        result = [] #: Array[code_range]
        i = 0 #: usize
        j = 0 #: usize
        while i < a.size || j < b.size
          if j == b.size || (i < a.size && a[i][0] <= b[j][0])
            add(result, a[i][0], a[i][1])
            i += 1
          else
            add(result, b[j][0], b[j][1])
            j += 1
          end
        end
        result
      end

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
        i = 0 #: usize
        j = 0 #: usize
        while i < a.size && j < b.size
          first = [a[i][0], b[j][0]].max
          last = [a[i][1], b[j][1]].min
          result << [first, last] if first <= last
          if a[i][1] < b[j][1]
            i += 1
          else
            j += 1
          end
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
        # The first range that does not end before the code.
        low = 0 #: usize
        high = a.size
        while low < high
          middle = low + ((high - low) / 2)
          if a[middle][1] < code
            low = middle + 1
          else
            high = middle
          end
        end
        low < a.size && a[low][0] <= code
      end

      # Adds a range to sorted ranges whose last one begins before it or at
      # its first code: merged with that one if they overlap or touch.
      #
      #: (Array[code_range] ranges, u32 first, u32 last) -> void
      def add(ranges, first, last)
        if ranges.empty? || first > ranges.last[1] + 1
          ranges << [first, last]
        elsif last > ranges.last[1]
          ranges.last[1] = last
        end
      end

      #: (Array[code_range] ranges) -> bool
      def sorted_by_first?(ranges)
        i = 1 #: usize
        while i < ranges.size
          return false if ranges[i - 1][0] > ranges[i][0]

          i += 1
        end
        true
      end

      # Sorts the ranges by their first codes in place, by a heapsort (in
      # no more memory and without recursion).
      #
      #: (Array[code_range] ranges) -> void
      def sort_by_first!(ranges)
        size = ranges.size
        root = size / 2
        while root.positive?
          root -= 1
          sift_down(ranges, root, size)
        end
        while size > 1
          size -= 1
          ranges[0], ranges[size] = ranges[size], ranges[0]
          sift_down(ranges, 0, size)
        end
      end

      # Moves the range at `root` down the heap of the first `size` ranges,
      # whose subtrees under it are heaps, to make it a heap.
      #
      #: (Array[code_range] ranges, usize root, usize size) -> void
      def sift_down(ranges, root, size)
        loop do
          child = (2 * root) + 1
          break if child >= size

          child += 1 if child + 1 < size && ranges[child + 1][0] > ranges[child][0]
          break if ranges[root][0] >= ranges[child][0]

          ranges[root], ranges[child] = ranges[child], ranges[root]
          root = child
        end
      end
    end
  end
end
