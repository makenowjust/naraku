# frozen_string_literal: true

module Naraku
  class Compiler
    # The alphabet of the DFA of an NFA: the classes of the characters that the
    # states of the NFA do not tell apart. An invalid character, the end of the
    # string and, for `\Z`, the newline that ends the string are classes of
    # their own.
    module Alphabet # :nodoc:
      # @rbs!
      #   # The argument of SPLIT is the state after `next`.
      #   %a{fields: op arg next}
      #   type nfa_state = [Internal::nfa_op_t, u32, u32]
      #
      #   # The ranges are the first code and the class of each in a row, from
      #   # 0; a range ends before the first code of the next one.
      #   %a{fields: num_classes invalid end final_newline ranges}
      #   type classes = [u32, u32, u32, u32, Array[u32]]
      #
      #   %a{fields: first klass}
      #   type class_range = [u32, u32]
      #
      #   %a{fields: in_sets code}
      #   type class_key = [Array[bool], usize]

      # The transitions of a state of the DFA are an array by the classes.
      MAX_CLASSES = 1024 #: u32

      NEWLINE = 0x0A #: u32

      module_function

      #: (IR ir, Array[nfa_state] states) -> classes?
      def of(ir, states)
        sets = [] #: Array[Array[C::range]]
        codes = [] #: Array[u32]
        lines = false
        loose = false
        states.each do |op, arg, _|
          case op
          when Internal::NFA_CODE then codes << arg
          when Internal::NFA_SET, Internal::NFA_WORD_BOUNDARY, Internal::NFA_NOT_WORD_BOUNDARY then sets << ir.sets[arg]
          when Internal::NFA_PEEK then sets << peek_set(ir.strs[arg])
          when Internal::NFA_BEGIN_LINE, Internal::NFA_END_LINE then lines = true
          when Internal::NFA_END_STRING_LOOSE then lines = loose = true
          end
        end
        sets << [NEWLINE..NEWLINE] if lines
        sets = sets.uniq
        codes = codes.uniq.sort
        intervals = intervals_of(sets, codes)
        classes = classes_of(intervals, sets, codes, loose ? MAX_CLASSES - 3 : MAX_CLASSES - 2)
        return nil if classes.nil?

        num_codes = classes.max + 1 #: u32
        num = loose ? num_codes + 3 : num_codes + 2

        newline = (intervals.bsearch_index { it > NEWLINE } || intervals.size) - 1
        final_newline = loose ? num_codes + 2 : classes[newline]
        [num, num_codes, num_codes + 1, final_newline, merge(intervals, classes).flatten]
      end

      # The codes below 0x80 whose entries of a table of PEEK are not that of
      # the other bytes and the end of the string. A character out of ASCII, or
      # an invalid one, begins with a byte from 0x80.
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
        cuts = [0] #: Array[u32]
        sets.each do |ranges|
          ranges.each do |range|
            cuts << range.first
            cuts << (range.last + 1) if range.last < CodeRanges::MAX_CODE
          end
        end
        codes.each do |code|
          cuts << code
          cuts << (code + 1) if code < CodeRanges::MAX_CODE
        end
        cuts.uniq.sort
      end

      # The class of each interval, or nil if there would be more than `limit`
      # classes.
      #
      # The intervals are parted by the codes first, then by each set in turn.
      # A part only splits, so the parting stops once there are more than
      # `limit` parts; the memory does not grow with the number of the sets.
      #
      #: (Array[u32] intervals, Array[Array[C::range]] sets, Array[u32] codes, usize limit) -> Array[u32]?
      def classes_of(intervals, sets, codes, limit)
        # The parts of the codes are by their indices, and the part of the
        # other intervals is `codes.size`.
        parts = [] #: Array[usize]
        sizes = Array.new(codes.size + 1, 0) #: Array[usize]
        k = 0 #: usize
        intervals.each do |first|
          k += 1 while k < codes.size && codes[k] < first
          part = k < codes.size && codes[k] == first ? k : codes.size
          parts << part
          sizes[part] += 1
        end
        count = 0 #: usize
        sizes.each { count += 1 if it.positive? }
        return nil if count > limit

        had = Array.new(sizes.size, 0) #: Array[usize]
        split = Array.new(sizes.size, nil) #: Array[usize?]
        touched = [] #: Array[usize]
        sets.each do |ranges|
          ranges.each do |range|
            i = intervals.bsearch_index { it >= range.first } || intervals.size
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

          ranges.each do |range|
            i = intervals.bsearch_index { it >= range.first } || intervals.size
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
        classes = [] #: Array[u32]
        next_id = 0 #: u32
        parts.each do |part|
          id = ids[part]
          if id.nil?
            ids[part] = next_id
            classes << next_id
            next_id += 1
          else
            classes << id
          end
        end
        classes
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
