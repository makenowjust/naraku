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
    # It is translated to C (tools/lib/kikyo/README.md).
    module Alphabet # :nodoc:
      # @rbs!
      #   # A state of an NFA (`ink_nfa_state_t`): its kind, and the argument
      #   # and the states after it, as the kind takes them.
      #   %a{fields: op arg next alt}
      #   type nfa_state = [nfa_op, u32, u32, u32]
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
          when :code then codes << arg
          when :set, :word_boundary, :not_word_boundary then sets << ir.sets[arg]
          when :peek then sets << peek_set(ir.strs[arg])
          when :begin_line, :end_line then lines = true
          when :end_string_loose then lines = loose = true
          end
        end
        sets << [[NEWLINE, NEWLINE]] if lines
        sets = sets.uniq
        codes = codes.uniq.sort
        intervals = intervals_of(sets, codes)
        classes = classes_of(intervals, sets, codes)
        num_codes = classes.max + 1 #: u32
        num = loose ? num_codes + 3 : num_codes + 2
        return nil if num > MAX_CLASSES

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

      # The class of each interval: by the sets that have it, and the code it
      # is if it is that of a CODE.
      #
      #: (Array[u32] intervals, Array[Array[code_range]] sets, Array[u32] codes) -> Array[u32]
      def classes_of(intervals, sets, codes)
        members = [] #: Array[Array[bool]]
        sets.each { members << members_of(intervals, it) } # rubocop:disable Style/MapIntoArray
        ids = {} #: Hash[class_key, u32]
        classes = [] #: Array[u32]
        k = 0 #: usize
        intervals.each_with_index do |first, i|
          in_sets = [] #: Array[bool]
          members.each { in_sets << it[i] } # rubocop:disable Style/MapIntoArray
          k += 1 while k < codes.size && codes[k] < first
          code = k < codes.size && codes[k] == first ? k : codes.size
          classes << (ids[[in_sets, code]] ||= ids.size)
        end
        classes
      end

      # Whether each interval is in the ranges (sorted).
      #
      #: (Array[u32] intervals, Array[code_range] ranges) -> Array[bool]
      def members_of(intervals, ranges)
        members = [] #: Array[bool]
        j = 0 #: usize
        intervals.each do |first|
          j += 1 while j < ranges.size && ranges[j][1] < first
          members << (j < ranges.size && ranges[j][0] <= first)
        end
        members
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
