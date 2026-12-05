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
    class Alphabet
      # The most classes of an alphabet (`INK_MAX_CLASSES`): the transitions
      # of a state of the DFA are an array by the classes.
      MAX_CLASSES = 1024

      LINE_ASSERTIONS = %i[begin_line end_line end_string_loose].freeze

      def initialize(ir, states)
        @ir = ir
        @states = states
      end

      # `[num_classes, invalid, end, final_newline, ranges]`, with the ranges
      # of the codes of the classes (the first and the last codes, and the
      # class of each in a row, from 0 to the largest code), or nil if it
      # would have too many classes.
      def to_a
        sets = []
        codes = []
        ops = @states.map(&:first)
        @states.each do |op, arg, _, _|
          case op
          when :code then codes << arg
          when :set, :word_boundary, :not_word_boundary then sets << @ir.sets[arg]
          when :peek then sets << peek_set(@ir.strs[arg])
          end
        end
        sets << [[NEWLINE, NEWLINE]] if ops.intersect?(LINE_ASSERTIONS)
        sets = sets.uniq
        codes = codes.uniq.sort
        intervals = intervals_of(sets, codes)
        classes = classes_of(intervals, sets, codes)
        num_codes = classes.max + 1
        final = ops.include?(:end_string_loose) ? num_codes + 2 : nil
        num = final ? final + 1 : num_codes + 2
        return nil if num > MAX_CLASSES

        ranges = merge(intervals, classes)
        final ||= ranges.find { |first, last, _| (first..last).cover?(NEWLINE) }[2]
        [num, num_codes, num_codes + 1, final, ranges.flatten]
      end

      private

      # The codes below 0x80 whose entries of a table of PEEK are not that of
      # the other bytes and the end of the string (each code below 0x80 is its
      # byte; a character out of ASCII, or an invalid one, begins with a byte
      # from 0x80).
      def peek_set(table)
        other = table.getbyte(256) & 1
        codes = (0...0x80).reject { (table.getbyte(it) & 1) == other }
        codes.slice_when { |a, b| b != a + 1 }.map { [it.first, it.last] }
      end

      # The first codes of the intervals where the sets and the codes do not
      # change, from 0.
      def intervals_of(sets, codes)
        cuts = [0]
        sets.each { it.each { |first, last| cuts << first << (last + 1) } }
        codes.each { cuts << it << (it + 1) }
        cuts.select { it <= MAX_CODE }.uniq.sort
      end

      # The class of each interval: by the sets that have it, and the code it
      # is if it is that of a CODE.
      def classes_of(intervals, sets, codes)
        members = sets.map { |ranges| members_of(intervals, ranges) }
        code_index = codes.each_with_index.to_h
        ids = {}
        intervals.each_with_index.map do |first, i|
          key = [members.map { it[i] }, code_index[first]]
          ids[key] ||= ids.size
        end
      end

      # Whether each interval is in the ranges (sorted).
      def members_of(intervals, ranges)
        j = 0
        intervals.map do |first|
          j += 1 while j < ranges.size && ranges[j][1] < first
          j < ranges.size && ranges[j][0] <= first
        end
      end

      # The ranges of the classes: the intervals, with the next ones of the
      # same class joined.
      def merge(intervals, classes)
        ranges = []
        intervals.each_with_index do |first, i|
          last = i + 1 < intervals.size ? intervals[i + 1] - 1 : MAX_CODE
          if ranges.last && ranges.last[2] == classes[i]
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
