# frozen_string_literal: true

module Naraku
  class Compiler
    # The alphabet of the DFA of an NFA: the classes of the characters that the
    # states of the NFA do not tell apart.
    # @nodoc
    module Alphabet
      # @rbs!
      #   # `ranges` are pairs of a first code and a class, up to the next first code.
      #   # @kikyo fields: num_classes invalid end final_newline ranges
      #   type classes = [u32, u32, u32, u32, Array[u32]]
      #
      #   # @kikyo fields: first klass
      #   type class_range = [u32, u32]
      #
      #   # @kikyo fields: in_sets code
      #   type class_key = [Array[bool], usize]
      #
      #   # @kikyo bits: 64
      #   type builtin_bits = Integer

      # The transitions of a state of the DFA are an array by the classes.
      MAX_CLASSES = 1024 #: u32

      # A class of the built-in classes is a bit set of them.
      MAX_BUILTINS = 64 #: usize

      NEWLINE = 0x0A #: u32

      module_function

      # The classes of the sets of the built-in classes are kept in the
      # encoding cache, by their keys, and parted by the other sets and the
      # codes.
      #
      #: (IR ir, Array[Runtime::nfa_state_t] states, C::Encoding enc, C::EncodingCache encoding_cache) -> classes?
      def of(ir, states, enc, encoding_cache)
        sets = [] #: Array[Array[C::code_range]]
        builtin_sets = [] #: Array[Array[C::code_range]]
        keys = [] #: Array[u32]
        codes = [] #: Array[u32]
        seen_sets = Array.new(ir.sets.size, false)
        seen_peeks = Array.new(ir.strs.size, false)
        lines = false
        loose = false
        states.each do |state|
          arg = state[:arg]
          case state[:op] & Runtime::NFA_OP_MASK
          when Runtime::NFA_CODE then codes << arg
          when Runtime::NFA_SET, Runtime::NFA_WORD_BOUNDARY, Runtime::NFA_NOT_WORD_BOUNDARY
            next if seen_sets[arg]

            seen_sets[arg] = true
            key = ir.builtin_key(arg)
            if key.nil?
              sets << ir.sets[arg]
            elsif !keys.include?(key)
              keys << key
              builtin_sets << ir.sets[arg]
            end
          when Runtime::NFA_PEEK
            next if seen_peeks[arg]

            seen_peeks[arg] = true
            sets << peek_set(ir.strs[arg])
          when Runtime::NFA_BEGIN_LINE, Runtime::NFA_END_LINE then lines = true
          when Runtime::NFA_END_STRING_LOOSE then lines = loose = true
          end
        end
        sets << [NEWLINE..NEWLINE] if lines
        if keys.size > MAX_BUILTINS
          builtin_sets.each { sets << it }
          keys.clear
        end
        codes = codes.uniq.sort
        limit = loose ? MAX_CLASSES - 3 : MAX_CLASSES - 2
        intervals = [] #: Array[u32]
        if keys.empty?
          intervals = intervals_of(sets, codes)
          classes = classes_of(intervals, sets, codes, limit)
        else
          base = builtin_classes(builtin_sets, keys, enc, encoding_cache)
          return nil if base[0].zero?

          classes = refined(base, sets, codes, limit, intervals)
        end
        return nil if classes.nil?

        num_codes = classes.max + 1 #: u32
        num = loose ? num_codes + 3 : num_codes + 2

        newline = (intervals.bsearch_index { it > NEWLINE } || intervals.size) - 1
        final_newline = loose ? num_codes + 2 : classes[newline]
        [num, num_codes, num_codes + 1, final_newline, merge(intervals, classes).flatten]
      end

      # A character out of ASCII, or an invalid one, begins with a byte from
      # 0x80, so only the codes below 0x80 are told apart.
      #
      #: (String table) -> Array[C::code_range]
      def peek_set(table)
        other = table.getbyte(256).odd?
        ranges = [] #: Array[C::code_range]
        0x80.times do |code|
          next if table.getbyte(code).odd? == other

          if !ranges.empty? && ranges.last.last + 1 == code
            ranges[ranges.size - 1] = ranges.last.first..code
          else
            ranges << (code..code)
          end
        end
        ranges
      end

      #: (Array[Array[C::code_range]] sets, Array[u32] codes) -> Array[u32]
      def intervals_of(sets, codes)
        size = 1 + codes.size #: usize
        sets.each do |ranges|
          ranges.each { size += it.last < CodeRanges::MAX_CODE ? 2 : 1 }
        end
        codes.each { size += 1 if it < CodeRanges::MAX_CODE }
        cuts = Array.new(size, 0) #: Array[u32]
        k = 1 #: usize
        sets.each do |ranges|
          ranges.each do |range|
            cuts[k] = range.first
            k += 1
            if range.last < CodeRanges::MAX_CODE
              cuts[k] = range.last + 1
              k += 1
            end
          end
        end
        codes.each do |code|
          cuts[k] = code
          k += 1
          if code < CodeRanges::MAX_CODE
            cuts[k] = code + 1
            k += 1
          end
        end
        cuts = cuts.sort
        intervals = [] #: Array[u32]
        cuts.each { intervals << it if intervals.empty? || intervals.last != it }
        intervals
      end

      #: (Array[u32] intervals, usize i, u32 code) -> usize
      def index_from(intervals, i, code)
        if i.zero? || intervals[i - 1] < code
          stop = i + 4
          i += 1 while i < intervals.size && i < stop && intervals[i] < code
          return i if i == intervals.size || intervals[i] >= code
        end
        intervals.bsearch_index { it >= code } || intervals.size
      end

      #: (Array[u32] intervals, Array[Array[C::code_range]] sets, Array[u32] codes, usize limit) -> Array[u32]?
      def classes_of(intervals, sets, codes, limit)
        k = 0 #: usize
        parts = intervals.map do |first|
          k += 1 while k < codes.size && codes[k] < first
          k < codes.size && codes[k] == first ? k : codes.size
        end
        parted(intervals, parts, codes.size + 1, sets, limit)
      end

      # The parts of the intervals, split by `sets`, as the classes numbered
      # in the order of the intervals, or nil if there are more than `limit`.
      # The partitions of halves of the sets are merged, so that the time is
      # of the bounds of the ranges times the logarithm of the number of sets.
      #
      #: (Array[u32] intervals, Array[usize] parts, usize num_parts, Array[Array[C::code_range]] sets, usize limit) -> Array[u32]?
      def parted(intervals, parts, num_parts, sets, limit)
        runs = runs_of_parts(parts, num_parts, limit)
        return nil if runs.nil?

        partitions = [runs] #: Array[Array[usize]]
        sets.each { partitions << runs_of_set(intervals, it) }
        while partitions.size > 1
          halves = [] #: Array[Array[usize]]
          k = 0 #: usize
          while k + 1 < partitions.size
            merged = merged_runs(partitions[k], partitions[k + 1], limit)
            return nil if merged.nil?

            halves << merged
            k += 2
          end
          halves << partitions[k] if k < partitions.size
          partitions = halves
        end
        numbered(partitions[0], intervals.size)
      end

      # The runs of the parts: the number of the classes, and then the first
      # interval and the class of each run, numbered from 0 in their order.
      #
      #: (Array[usize] parts, usize num_parts, usize limit) -> Array[usize]?
      def runs_of_parts(parts, num_parts, limit)
        ids = Array.new(num_parts, nil) #: Array[u16?]
        runs = [0] #: Array[usize]
        parts.each_with_index do |part, i|
          found = ids[part]
          id = runs[0]
          if found.nil?
            return nil if id >= limit

            ids[part] = id
            runs[0] += 1
          else
            id = found
          end
          next if runs.size > 1 && runs.last == id

          runs << i
          runs << id
        end
        runs
      end

      #: (Array[u32] intervals, Array[C::code_range] ranges) -> Array[usize]
      def runs_of_set(intervals, ranges)
        bounds = [] #: Array[usize]
        i = 0 #: usize
        ranges.each do |range|
          i = index_from(intervals, i, range.first)
          if !bounds.empty? && bounds.last == i
            bounds.pop
          else
            bounds << i
          end
          next if range.last == CodeRanges::MAX_CODE

          i = index_from(intervals, i, range.last + 1)
          bounds << i
        end
        runs = [1, 0, 0] #: Array[usize]
        k = 0 #: usize
        k = 1 if !bounds.empty? && bounds[0].zero?
        klass = 1 #: usize
        while k < bounds.size
          runs[0] = 2
          runs << bounds[k]
          runs << klass
          klass = 1 - klass
          k += 1
        end
        runs
      end

      # The runs of the pairs of the classes of `a` and `b`, or nil if there
      # are more than `limit` classes.
      #
      #: (Array[usize] a, Array[usize] b, usize limit) -> Array[usize]?
      def merged_runs(a, b, limit)
        firsts = [] #: Array[usize]
        a_classes = [] #: Array[u16]
        b_classes = [] #: Array[u16]
        x = 1 #: usize
        y = 1 #: usize
        a_class = 0 #: u16
        b_class = 0 #: u16
        while x < a.size || y < b.size
          first = x < a.size ? a[x] : b[y]
          first = b[y] if x < a.size && y < b.size && b[y] < first
          if x < a.size && a[x] == first
            a_class = a[x + 1]
            x += 2
          end
          if y < b.size && b[y] == first
            b_class = b[y + 1]
            y += 2
          end
          firsts << first
          a_classes << a_class
          b_classes << b_class
        end
        starts = Array.new(a[0] + 1, 0) #: Array[usize]
        a_classes.each { starts[it + 1] += 1 }
        a[0].times { starts[it + 1] += starts[it] }
        order = Array.new(firsts.size, 0) #: Array[usize]
        a_classes.each_with_index do |klass, r|
          order[starts[klass]] = r
          starts[klass] += 1
        end
        seen = Array.new(b[0], nil) #: Array[u16?]
        ids = Array.new(b[0], 0) #: Array[u16]
        classes = Array.new(firsts.size, 0) #: Array[u16]
        count = 0 #: u16
        order.each do |r|
          a_class = a_classes[r]
          b_class = b_classes[r]
          if seen[b_class] != a_class
            return nil if count >= limit

            seen[b_class] = a_class
            ids[b_class] = count
            count += 1
          end
          classes[r] = ids[b_class]
        end

        runs = [count] #: Array[usize]
        firsts.each_with_index do |first, r|
          runs << first
          runs << classes[r]
        end
        runs
      end

      # The classes of the intervals of `runs`, numbered in their order.
      #
      #: (Array[usize] runs, usize num_intervals) -> Array[u32]
      def numbered(runs, num_intervals)
        classes = Array.new(num_intervals, 0) #: Array[u32]
        ids = Array.new(runs[0], nil) #: Array[u16?]
        next_id = 0 #: u16
        r = 1 #: usize
        while r < runs.size
          found = ids[runs[r + 1]]
          id = next_id
          if found.nil?
            ids[runs[r + 1]] = id
            next_id += 1
          else
            id = found
          end
          last = r + 2 < runs.size ? runs[r + 2] : num_intervals
          i = runs[r]
          while i < last
            classes[i] = id
            i += 1
          end
          r += 2
        end
        classes
      end

      # The number of the classes of `sets`, 0 if there are too many, and
      # then their ranges.
      #
      #: (Array[Array[C::code_range]] sets, Array[u32] keys, C::Encoding enc, C::EncodingCache encoding_cache) -> Array[u32]
      def builtin_classes(sets, keys, enc, encoding_cache)
        keys = keys.sort
        cached = Runtime.encoding_cached_alphabet(enc, encoding_cache, keys)
        return cached unless cached.empty?

        base = swept(sets)
        Runtime.encoding_cache_alphabet(enc, encoding_cache, keys, base)
        base
      end

      # The classes of up to `MAX_BUILTINS` sets as `builtin_classes`, by
      # going through the bounds of their ranges in order.
      #
      #: (Array[Array[C::code_range]] sets) -> Array[u32]
      def swept(sets)
        nexts = Array.new(sets.size, 0) #: Array[usize]
        classes = [] #: Array[builtin_bits]
        base = [0] #: Array[u32]
        inside = 0 #: builtin_bits
        code = 0 #: u32
        loop do
          upcoming = nil #: u32?
          sets.each_with_index do |ranges, s|
            at = bound(ranges, nexts[s])
            while !at.nil? && at == code
              inside ^= 1 << s
              nexts[s] += 1
              at = bound(ranges, nexts[s])
            end
            upcoming = at if !at.nil? && (upcoming.nil? || at < upcoming)
          end
          klass = 0 #: u32
          klass += 1 while klass < classes.size && classes[klass] != inside
          classes << inside if klass == classes.size
          if base.size == 1 || base.last != klass
            base << code
            base << klass
          end
          break if upcoming.nil?

          code = upcoming
        end
        return [0] if classes.size > MAX_CLASSES - 2

        base[0] = classes.size
        base
      end

      # The `i`th of the firsts and the ends of `ranges`, but the end of a range
      # to the last code.
      #
      #: (Array[C::code_range] ranges, usize i) -> u32?
      def bound(ranges, i)
        return nil if i >= 2 * ranges.size

        range = ranges[i / 2]
        return range.first if i.even?

        range.last < CodeRanges::MAX_CODE ? range.last + 1 : nil
      end

      # The classes of `base` (`builtin_classes`), parted by `sets` and
      # `codes`, of the intervals that it adds to `intervals`.
      #
      #: (Array[u32] base, Array[Array[C::code_range]] sets, Array[u32] codes, usize limit, Array[u32] intervals) -> Array[u32]?
      def refined(base, sets, codes, limit, intervals)
        cuts = intervals_of(sets, codes)
        parts = [] #: Array[usize]
        b = 1 #: usize
        c = 0 #: usize
        k = 0 #: usize
        klass = 0 #: u32
        while b < base.size || c < cuts.size
          if c == cuts.size || (b < base.size && base[b] <= cuts[c])
            first = base[b]
            klass = base[b + 1]
            b += 2
            c += 1 if c < cuts.size && cuts[c] == first
          else
            first = cuts[c]
            c += 1
          end
          intervals << first
          k += 1 while k < codes.size && codes[k] < first
          part = k < codes.size && codes[k] == first ? k : codes.size + klass
          parts << part
        end
        parted(intervals, parts, codes.size + base[0], sets, limit)
      end

      #: (Array[u32] intervals, Array[u32] classes) -> Array[class_range]
      def merge(intervals, classes)
        ranges = [] #: Array[class_range]
        intervals.each_with_index do |first, i|
          ranges << [first, classes[i]] if ranges.empty? || ranges.last[1] != classes[i]
        end
        ranges
      end
    end
  end
end
