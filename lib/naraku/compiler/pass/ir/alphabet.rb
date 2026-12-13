# frozen_string_literal: true

module Naraku
  class Compiler
    # The alphabet of the DFA of an NFA: the classes of the characters that the
    # states of the NFA do not tell apart.
    module Alphabet # :nodoc:
      # @rbs!
      #   # The argument of SPLIT is the state after `next`.
      #   %a{kikyo:fields: op arg next}
      #   type nfa_state = [Internal::nfa_op_t, u32, u32]
      #
      #   # `ranges` are pairs of a first code and a class, up to the next first code.
      #   %a{kikyo:fields: num_classes invalid end final_newline ranges}
      #   type classes = [u32, u32, u32, u32, Array[u32]]
      #
      #   %a{kikyo:fields: first klass}
      #   type class_range = [u32, u32]
      #
      #   %a{kikyo:fields: in_sets code}
      #   type class_key = [Array[bool], usize]
      #
      #   %a{kikyo:bits: 64}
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
      #: (IR ir, Array[nfa_state] states, C::Encoding enc, C::EncodingCache encoding_cache) -> classes?
      def of(ir, states, enc, encoding_cache)
        sets = [] #: Array[Array[C::range]]
        builtin_sets = [] #: Array[Array[C::range]]
        keys = [] #: Array[u32]
        codes = [] #: Array[u32]
        lines = false
        loose = false
        states.each do |op, arg, _|
          case op
          when Internal::NFA_CODE then codes << arg
          when Internal::NFA_SET, Internal::NFA_WORD_BOUNDARY, Internal::NFA_NOT_WORD_BOUNDARY
            key = ir.builtin_key(arg)
            if key.nil?
              sets << ir.sets[arg]
            elsif !keys.include?(key)
              keys << key
              builtin_sets << ir.sets[arg]
            end
          when Internal::NFA_PEEK then sets << peek_set(ir.strs[arg])
          when Internal::NFA_BEGIN_LINE, Internal::NFA_END_LINE then lines = true
          when Internal::NFA_END_STRING_LOOSE then lines = loose = true
          end
        end
        sets << [NEWLINE..NEWLINE] if lines
        if keys.size > MAX_BUILTINS
          builtin_sets.each { sets << it }
          keys.clear
        end
        sets = sets.uniq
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
      #: (String table) -> Array[C::range]
      def peek_set(table)
        other = table.getbyte(256).odd?
        ranges = [] #: Array[C::range]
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

      #: (Array[Array[C::range]] sets, Array[u32] codes) -> Array[u32]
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

      # A part only splits, so the parting stops once there are more than
      # `limit` parts.
      #
      #: (Array[u32] intervals, Array[Array[C::range]] sets, Array[u32] codes, usize limit) -> Array[u32]?
      def classes_of(intervals, sets, codes, limit)
        sizes = Array.new(codes.size + 1, 0) #: Array[usize]
        k = 0 #: usize
        parts = intervals.map do |first|
          k += 1 while k < codes.size && codes[k] < first
          part = k < codes.size && codes[k] == first ? k : codes.size
          sizes[part] += 1
          part
        end
        parted(intervals, parts, sizes, sets, limit)
      end

      # The parts of the intervals, split by `sets`, as the classes numbered
      # in the order of the intervals.
      #
      #: (Array[u32] intervals, Array[usize] parts, Array[usize] sizes, Array[Array[C::range]] sets, usize limit) -> Array[u32]?
      def parted(intervals, parts, sizes, sets, limit)
        count = 0 #: usize
        sizes.each { count += 1 if it.positive? }
        return nil if count > limit

        had = Array.new(sizes.size, 0) #: Array[usize]
        split = Array.new(sizes.size, nil) #: Array[usize?]
        touched = [] #: Array[usize]
        sets.each do |ranges|
          i = 0 #: usize
          ranges.each do |range|
            i = index_from(intervals, i, range.first)
            while i < intervals.size && intervals[i] <= range.last
              part = parts[i]
              touched << part if had[part].zero?
              had[part] += 1
              i += 1
            end
          end
          touched.each do |part|
            next if had[part] == sizes[part]

            split[part] = sizes.size
            sizes << 0
            had << 0
            split << nil
            count += 1
          end
          return nil if count > limit

          i = 0
          ranges.each do |range|
            i = index_from(intervals, i, range.first)
            while i < intervals.size && intervals[i] <= range.last
              part = parts[i]
              to = split[part]
              unless to.nil?
                parts[i] = to
                sizes[part] -= 1
                sizes[to] += 1
              end
              i += 1
            end
          end
          until touched.empty?
            part = touched.pop
            had[part] = 0
            split[part] = nil
          end
        end
        ids = Array.new(sizes.size, nil) #: Array[u32?]
        next_id = 0 #: u32
        parts.map do |part|
          found = ids[part]
          id = next_id
          if found.nil?
            ids[part] = id
            next_id += 1
          else
            id = found
          end
          id
        end
      end

      # The number of the classes of `sets`, 0 if there are too many, and
      # then their ranges.
      #
      #: (Array[Array[C::range]] sets, Array[u32] keys, C::Encoding enc, C::EncodingCache encoding_cache) -> Array[u32]
      def builtin_classes(sets, keys, enc, encoding_cache)
        keys = keys.sort
        cached = Internal.encoding_cached_alphabet(enc, encoding_cache, keys)
        return cached unless cached.empty?

        base = swept(sets)
        Internal.encoding_cache_alphabet(enc, encoding_cache, keys, base)
        base
      end

      # The classes of up to `MAX_BUILTINS` sets as `builtin_classes`, by
      # going through the bounds of their ranges in order.
      #
      #: (Array[Array[C::range]] sets) -> Array[u32]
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
      #: (Array[C::range] ranges, usize i) -> u32?
      def bound(ranges, i)
        return nil if i >= 2 * ranges.size

        range = ranges[i / 2]
        return range.first if i.even?

        range.last < CodeRanges::MAX_CODE ? range.last + 1 : nil
      end

      # The classes of `base` (`builtin_classes`), parted by `sets` and
      # `codes`, of the intervals that it adds to `intervals`.
      #
      #: (Array[u32] base, Array[Array[C::range]] sets, Array[u32] codes, usize limit, Array[u32] intervals) -> Array[u32]?
      def refined(base, sets, codes, limit, intervals)
        cuts = intervals_of(sets, codes)
        parts = [] #: Array[usize]
        sizes = Array.new(codes.size + base[0], 0) #: Array[usize]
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
          sizes[part] += 1
        end
        parted(intervals, parts, sizes, sets, limit)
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
