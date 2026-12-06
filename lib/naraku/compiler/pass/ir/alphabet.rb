# frozen_string_literal: true

module Naraku
  class Compiler
    # The alphabet of the DFA of an NFA (see `ink_alphabet_t` of
    # naraku/internal/engine.h): the classes of the characters that the
    # states of the NFA do not tell apart. Two codes are in a class if each
    # set of the NFA (of SET, of the word boundaries, and the bytes that a
    # table of PEEK lets through apart from the others) has both or neither,
    # neither or both are the code of a CODE, and neither or both are the
    # newline where an assertion of the lines reads it. An invalid character,
    # the end of the string and, for `\Z`, the newline that ends the string
    # are classes of their own.
    #
    # It is translated to C (kikyo/README.md).
    module Alphabet # :nodoc:
      # @rbs!
      #   # A state of an NFA (`ink_nfa_state_t`): its kind, and the argument
      #   # and the states after it, as the kind takes them.
      #   %a{fields: op arg next alt}
      #   type nfa_state = [Internal::nfa_op_t, u32, u32, u32]
      #
      #   # An alphabet: the number of its classes, the classes of an invalid
      #   # character, of the end of the string and of the newline that ends
      #   # the string, and the ranges of the codes of the classes (the first
      #   # and the last codes, and the class of each in a row, from 0 to the
      #   # largest code).
      #   %a{fields: num_classes invalid end final_newline ranges}
      #   type classes = [u32, u32, u32, u32, Array[u32]]
      #
      #   # The codes from `first` to `last` of the class `klass`.
      #   %a{fields: first last klass}
      #   type class_range = [u32, u32, u32]
      #
      #   # The intervals of a class: whether each set has them, and the index
      #   # of their code in the codes of the CODEs (their number if none).
      #   %a{fields: in_sets code}
      #   type class_key = [Array[bool], usize]

      # The most classes of an alphabet (`INK_MAX_CLASSES`): the transitions
      # of a state of the DFA are an array by the classes.
      MAX_CLASSES = 1024 #: u32

      # The newline that the assertions of the lines read.
      NEWLINE = 0x0A #: u32

      module_function

      # The alphabet of the states, or nil if it would have too many classes.
      #
      #: (IR ir, Array[nfa_state] states) -> classes?
      def of(ir, states)
        sets = [] #: Array[Array[code_range]]
        codes = [] #: Array[u32]
        lines = false
        loose = false
        states.each do |op, arg, _, _|
          case op
          when Internal::NFA_CODE then codes << arg
          when Internal::NFA_SET, Internal::NFA_WORD_BOUNDARY, Internal::NFA_NOT_WORD_BOUNDARY then sets << ir.sets[arg]
          when Internal::NFA_PEEK then sets << peek_set(ir.strs[arg])
          when Internal::NFA_BEGIN_LINE, Internal::NFA_END_LINE then lines = true
          when Internal::NFA_END_STRING_LOOSE then lines = loose = true
          end
        end
        sets << [[NEWLINE, NEWLINE]] if lines
        sets = sets.uniq
        codes = codes.uniq.sort
        intervals = intervals_of(sets, codes)
        # The classes of the codes, and those of the end of the string (and
        # of the newline that ends it).
        classes = classes_of(intervals, sets, codes, loose ? MAX_CLASSES - 3 : MAX_CLASSES - 2)
        return nil if classes.nil?

        num_codes = classes.max + 1 #: u32
        num = loose ? num_codes + 3 : num_codes + 2

        # The class of the interval of the newline.
        newline = (intervals.bsearch_index { it > NEWLINE } || intervals.size) - 1
        final_newline = loose ? num_codes + 2 : classes[newline]
        [num, num_codes, num_codes + 1, final_newline, merge(intervals, classes).flatten]
      end

      # The codes below 0x80 whose entries of a table of PEEK are not that of
      # the other bytes and the end of the string (each code below 0x80 is its
      # byte; a character out of ASCII, or an invalid one, begins with a byte
      # from 0x80).
      #
      #: (String table) -> Array[code_range]
      def peek_set(table)
        other = table.getbyte(256).odd?
        ranges = [] #: Array[code_range]
        0x80.times do |code|
          next if table.getbyte(code).odd? == other

          if !ranges.empty? && ranges.last[1] + 1 == code
            ranges.last[1] = code
          else
            ranges << [code, code]
          end
        end
        ranges
      end

      # The first codes of the intervals where the sets and the codes do not
      # change, from 0.
      #
      #: (Array[Array[code_range]] sets, Array[u32] codes) -> Array[u32]
      def intervals_of(sets, codes)
        cuts = [0] #: Array[u32]
        sets.each do |ranges|
          ranges.each do |first, last|
            cuts << first
            cuts << (last + 1) if last < CodeRanges::MAX_CODE
          end
        end
        codes.each do |code|
          cuts << code
          cuts << (code + 1) if code < CodeRanges::MAX_CODE
        end
        cuts.uniq.sort
      end

      # The class of each interval, numbered in the order of their first
      # intervals: two intervals are of the same class if the same sets have
      # them, and neither is the code of a CODE or both are the same one. Nil
      # if there would be more than `limit` classes.
      #
      # The intervals are parted by the codes first, then by each set in turn:
      # the intervals that it has of a part that it does not have whole are a
      # part of their own. A set reads only the intervals that it has, and a
      # part only splits, so the parting stops once there are more than
      # `limit` parts; the memory is that of the intervals and of the codes,
      # whatever the number of the sets.
      #
      #: (Array[u32] intervals, Array[Array[code_range]] sets, Array[u32] codes, usize limit) -> Array[u32]?
      def classes_of(intervals, sets, codes, limit)
        # The part of each interval, and the number of the intervals of each
        # part; the parts of the codes are by their indices, and the part of
        # the other intervals is `codes.size`.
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

        # The intervals of each part that the set has, and the part that they
        # make (for the parts that the set has).
        had = Array.new(sizes.size, 0) #: Array[usize]
        split = Array.new(sizes.size, nil) #: Array[usize?]
        touched = [] #: Array[usize]
        sets.each do |ranges|
          ranges.each do |first, last|
            i = intervals.bsearch_index { it >= first } || intervals.size
            while i < intervals.size && intervals[i] <= last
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

          ranges.each do |first, last|
            i = intervals.bsearch_index { it >= first } || intervals.size
            while i < intervals.size && intervals[i] <= last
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
        # The parts numbered in the order of their first intervals.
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

      # The ranges of the classes: the intervals, with the next ones of the
      # same class joined.
      #
      #: (Array[u32] intervals, Array[u32] classes) -> Array[class_range]
      def merge(intervals, classes)
        ranges = [] #: Array[class_range]
        intervals.each_with_index do |first, i|
          last = i + 1 < intervals.size ? intervals[i + 1] - 1 : CodeRanges::MAX_CODE #: u32
          if !ranges.empty? && ranges.last[2] == classes[i]
            ranges.last[1] = last
          else
            ranges << [first, last, classes[i]]
          end
        end
        ranges
      end
    end
  end
end
