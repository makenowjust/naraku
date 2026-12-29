# frozen_string_literal: true

module Naraku
  class Compiler
    # Character sets indexed by their operands in a single program.
    # @nodoc
    class CharSetTable
      # @rbs!
      #   # @kikyo fields: set key
      #   type builtin_set = [usize, u32]

      attr_reader :sets #: Array[Array[C::code_range]]
      attr_reader :builtin_sets #: Array[builtin_set]

      # @rbs @pattern_length: usize
      # @rbs @set_index: Hash[Array[C::code_range], usize]
      # @rbs @any: u32?
      # @rbs @any_but_newline: u32?
      # @rbs @zero: u32?

      #: (usize pattern_length) -> void
      def initialize(pattern_length)
        @pattern_length = pattern_length
        @sets = []
        @set_index = {}
        @builtin_sets = []
        @any = nil
        @any_but_newline = nil
        @zero = nil
      end

      #: (usize set) -> Array[C::code_range]
      def [](set) = @sets[set]

      #: () -> usize
      def size = @sets.size

      #: (Array[C::code_range] ranges) -> usize
      def register(ranges)
        set = @set_index.fetch(ranges, @sets.size)
        return set if set < @sets.size

        key = ranges.dup.freeze
        set = @sets.size
        IR.check_part_count(set + 1, @pattern_length)
        @sets << key
        @set_index[key] = set
        set
      end

      #: (Array[C::code_range] ranges, u32 key) -> void
      def note_builtin(ranges, key)
        return if @builtin_sets.any? { it[1] == key }

        set = @set_index.fetch(ranges, @sets.size)
        return if set == @sets.size || @builtin_sets.any? { it[0] == set }

        @builtin_sets << [set, key]
      end

      #: (usize set) -> u32?
      def builtin_key(set)
        @builtin_sets.each { |s, key| return key if s == set }
        nil
      end

      #: () -> usize
      def any
        cached = @any
        return cached unless cached.nil?

        set = register([0..CodeRanges::MAX_CODE])
        @any = set
        set
      end

      #: () -> usize
      def any_but_newline
        cached = @any_but_newline
        return cached unless cached.nil?

        set = register(CodeRanges.any_but_newline)
        @any_but_newline = set
        set
      end

      #: () -> usize
      def zero
        cached = @zero
        return cached unless cached.nil?

        set = register([0..0])
        @zero = set
        set
      end
    end
  end
end
