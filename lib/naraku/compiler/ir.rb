# frozen_string_literal: true

module Naraku
  class Compiler
    # The intermediate representation of a pattern compiled for an encoding:
    # blocks of operations joined by their terminators, in arrays that refer to
    # each other by their indices. The `kind` of an operation but `Assert` is
    # also the name of its instruction.
    # @nodoc
    class IR # rubocop:disable Metrics/ClassLength
      # The most units of the instructions, and of each part they refer to by
      # indices of 24 bits. The memo locations are fewer, up to
      # `Lowering::NO_MEMO`.
      MAX_PARTS = 1 << 24 #: usize

      # @rbs!
      #   type assertion = :begin_line | :end_line | :begin_string | :end_string | :end_string_loose | :end_previous_match
      #
      #   # @kikyo fields: min max checks_empty
      #   type repetition = [u32, u32?, bool]
      #
      #   # @kikyo fields: positive sets_groups backward
      #   type look = [bool, bool, bool]
      #
      #   # @kikyo fields: charset_mode kind locale
      #   type fold = [C::charset_mode_t, C::case_fold_kind_t, C::case_fold_locale_t]
      #
      #   # @kikyo fields: charset_mode case_fold
      #   type case_folding = [C::charset_mode_t, C::case_fold_t]
      #
      #   # @kikyo fields: entry backward
      #   type shortest_match_contents = [usize, bool]
      #
      #   # @kikyo fields: set key
      #   type builtin_set = [usize, u32]

      # @kikyo skip
      ASSERTIONS = %i[begin_line end_line begin_string end_string end_string_loose end_previous_match].freeze #: Array[assertion]

      # ----------------------------------------------------------------------
      # Operations
      # ----------------------------------------------------------------------

      Str = Data.define(
        :str #: usize
      ) do
        def kind = :str
      end

      CharSet = Data.define(
        :set #: usize
      ) do
        def kind = :set
      end

      Any = Data.define do
        def kind = :any
      end

      AnyButNewline = Data.define do
        def kind = :any_but_newline
      end

      GraphemeCluster = Data.define(
        :mode #: u32
      ) do
        def kind = :grapheme_cluster
      end

      # Reads the characters whose case foldings by `fold`, joined, are the
      # codes of `fold_str`.
      StrFold = Data.define(
        :fold_str, #: usize
        :fold #: usize
      ) do
        def kind = :str_fold
      end

      StrBack = Data.define(
        :str #: usize
      ) do
        def kind = :str_back
      end

      CharSetBack = Data.define(
        :set #: usize
      ) do
        def kind = :set_back
      end

      AnyBack = Data.define do
        def kind = :any_back
      end

      AnyButNewlineBack = Data.define do
        def kind = :any_but_newline_back
      end

      StrFoldBack = Data.define(
        :fold_str, #: usize
        :fold #: usize
      ) do
        def kind = :str_fold_back
      end

      GraphemeClusterBack = Data.define(
        :mode #: u32
      ) do
        def kind = :grapheme_cluster_back
      end

      Assert = Data.define(
        :assertion #: assertion
      ) do
        def kind = :assert
      end

      # At a byte whose entry of the string `table` has the bit 0.
      Peek = Data.define(
        :table #: usize
      ) do
        def kind = :peek
      end

      WordBoundary = Data.define(
        :set #: usize
      ) do
        def kind = :word_boundary
      end

      NotWordBoundary = Data.define(
        :set #: usize
      ) do
        def kind = :not_word_boundary
      end

      GraphemeBoundary = Data.define(
        :mode #: u32
      ) do
        def kind = :grapheme_boundary
      end

      NotGraphemeBoundary = Data.define(
        :mode #: u32
      ) do
        def kind = :not_grapheme_boundary
      end

      CaptureBegin = Data.define(
        :group #: u32
      ) do
        def kind = :capture_begin
      end

      CaptureEnd = Data.define(
        :group #: u32
      ) do
        def kind = :capture_end
      end

      CaptureEndBack = Data.define(
        :group #: u32
      ) do
        def kind = :capture_end_back
      end

      # Reads the string of the first group of the list `groups` that is set
      # and whose string is there.
      BackRef = Data.define(
        :groups #: usize
      ) do
        def kind = :back_ref
      end

      BackRefBack = Data.define(
        :groups #: usize
      ) do
        def kind = :back_ref_back
      end

      BackRefFold = Data.define(
        :groups, #: usize
        :fold #: usize
      ) do
        def kind = :back_ref_fold
      end

      BackRefFoldBack = Data.define(
        :groups, #: usize
        :fold #: usize
      ) do
        def kind = :back_ref_fold_back
      end

      # `BackRef` with the groups set at the depth of the calls `level` from
      # the current one (in two's complement).
      BackRefLevel = Data.define(
        :groups, #: usize
        :level #: u32
      ) do
        def kind = :back_ref_level
      end

      BackRefLevelBack = Data.define(
        :groups, #: usize
        :level #: u32
      ) do
        def kind = :back_ref_level_back
      end

      BackRefLevelFold = Data.define(
        :groups, #: usize
        :fold, #: usize
        :level #: u32
      ) do
        def kind = :back_ref_level_fold
      end

      BackRefLevelFoldBack = Data.define(
        :groups, #: usize
        :fold, #: usize
        :level #: u32
      ) do
        def kind = :back_ref_level_fold_back
      end

      # Moves the beginning of the match to the position (`\K`).
      Keep = Data.define do
        def kind = :keep
      end

      RepeatInit = Data.define(
        :repeat #: usize
      ) do
        def kind = :repeat_init
      end

      AtomicBegin = Data.define(
        :atomic #: usize
      ) do
        def kind = :atomic_begin
      end

      AtomicEnd = Data.define(
        :atomic #: usize
      ) do
        def kind = :atomic_end
      end

      LookBegin = Data.define(
        :look #: usize
      ) do
        def kind = :look_begin
      end

      LookEnd = Data.define(
        :look #: usize
      ) do
        def kind = :look_end
      end

      # X of the shortest match `shortest_match` is read from the position.
      ShortestMatchFrom = Data.define(
        :shortest_match #: usize
      ) do
        def kind = :shortest_match_from
      end

      # Where the position is nearer than the end that the shortest match
      # `shortest_match` found.
      BeforeShortestMatch = Data.define(
        :shortest_match #: usize
      ) do
        def kind = :before_shortest_match
      end

      # @rbs!
      #   type op = Str | CharSet | Any | AnyButNewline | GraphemeCluster | StrFold | StrBack | CharSetBack | AnyBack
      #           | AnyButNewlineBack | StrFoldBack | GraphemeClusterBack | Assert | Peek | WordBoundary
      #           | NotWordBoundary | GraphemeBoundary | NotGraphemeBoundary | CaptureBegin | CaptureEnd
      #           | CaptureEndBack | BackRef | BackRefBack | BackRefFold | BackRefFoldBack | BackRefLevel
      #           | BackRefLevelBack | BackRefLevelFold | BackRefLevelFoldBack | Keep | RepeatInit | AtomicBegin
      #           | AtomicEnd | LookBegin | LookEnd | ShortestMatchFrom | BeforeShortestMatch

      # @kikyo skip
      BACK_REFS = [
        BackRef, BackRefBack, BackRefFold, BackRefFoldBack,
        BackRefLevel, BackRefLevelBack, BackRefLevelFold, BackRefLevelFoldBack
      ].freeze #: Array[Class]

      # ----------------------------------------------------------------------
      # Terminators
      # ----------------------------------------------------------------------

      Goto = Data.define(
        :block #: usize
      ) do
        def kind = :goto
      end

      # Goes to the blocks `blocks`, in the order of the priority.
      Split = Data.define(
        :blocks #: Array[usize]
      ) do
        def kind = :split
      end

      Repeat = Data.define(
        :repeat, #: usize
        :greedy, #: bool
        :body, #: usize
        :exit #: usize
      ) do
        def kind = :repeat
      end

      RepeatEnd = Data.define(
        :repeat, #: usize
        :head, #: usize
        :exit #: usize
      ) do
        def kind = :repeat_end
      end

      NegLook = Data.define(
        :look, #: usize
        :body, #: usize
        :after #: usize
      ) do
        def kind = :neg_look
      end

      # The end of the contents of the negative lookaround `look` (it fails).
      NegLookEnd = Data.define(
        :look #: usize
      ) do
        def kind = :neg_look_end
      end

      IfSet = Data.define(
        :group, #: u32
        :yes, #: usize
        :no #: usize
      ) do
        def kind = :if_set
      end

      IfSetLevel = Data.define(
        :group, #: u32
        :level, #: u32
        :yes, #: usize
        :no #: usize
      ) do
        def kind = :if_set_level
      end

      # The shortest match of `.*?X` of an absence operator; the matching goes on
      # at `after` when all its ways have failed.
      ShortestMatch = Data.define(
        :shortest_match, #: usize
        :body, #: usize
        :after #: usize
      ) do
        def kind = :shortest_match
      end

      # The end of `.*?X` of the shortest match `shortest_match`: records the
      # end, and fails.
      ShortestMatchEnd = Data.define(
        :shortest_match #: usize
      ) do
        def kind = :shortest_match_end
      end

      Call = Data.define(
        :target, #: usize
        :after #: usize
      ) do
        def kind = :call
      end

      Return = Data.define do
        def kind = :return
      end

      Match = Data.define do
        def kind = :match
      end

      Fail = Data.define do
        def kind = :fail
      end

      # @rbs!
      #   type term = Goto | Split | Repeat | RepeatEnd | NegLook | NegLookEnd | IfSet | IfSetLevel | ShortestMatch
      #             | ShortestMatchEnd | Call | Return | Match | Fail

      # ----------------------------------------------------------------------
      # Regions
      # ----------------------------------------------------------------------

      PatternRegion = Data.define

      LookaroundRegion = Data.define(
        :look #: usize
      )

      AtomicRegion = Data.define(
        :atomic #: usize
      )

      ShortestMatchRegion = Data.define(
        :shortest_match #: usize
      )

      # The body of a loop that counts nothing: of a repetition, or of the
      # ranges of the absence operator whose shortest match is `shortest_match`.
      LoopRegion = Data.define(
        :shortest_match #: u32?
      )

      CaptureRegion = Data.define(
        :group #: u32
      )

      SubroutineRegion = Data.define(
        :group, #: u32
        :backward #: bool
      )

      RepeatRegion = Data.define(
        :repeat #: usize
      )

      # @rbs!
      #   type region_kind = PatternRegion | LookaroundRegion | AtomicRegion | ShortestMatchRegion | LoopRegion
      #                    | CaptureRegion | SubroutineRegion | RepeatRegion

      # The terminator is in the region where it was set.
      Block = Struct.new(
        :ops, #: Array[op]
        :term, #: term?
        :region #: u32?
      )

      # The parent is `nil` for the pattern and the subroutines.
      Region = Struct.new(
        :kind, #: region_kind
        :parent, #: u32?
        :entry #: usize
      )

      attr_reader :blocks #: Array[Block]
      attr_reader :regions #: Array[Region]
      attr_reader :strs #: Array[String]
      attr_reader :fold_strs #: Array[Array[u32]]
      attr_reader :folds #: Array[fold]
      attr_reader :sets #: Array[Array[C::code_range]]
      attr_reader :group_lists #: Array[Array[u32]]
      attr_reader :repeats #: Array[repetition]
      attr_reader :repeat_sets_groups #: Array[bool]
      attr_reader :looks #: Array[look]
      attr_reader :shortest_match_contents #: Array[shortest_match_contents]
      attr_accessor :num_atomics #: usize
      attr_accessor :num_looks #: usize
      attr_accessor :num_shortest_matches #: usize
      attr_accessor :num_captures #: u32
      attr_accessor :current_region #: u32?
      # The sets that are those of the built-in classes, with their keys.
      attr_reader :builtin_sets #: Array[builtin_set]

      # @rbs @str_index: Hash[String, usize]
      # @rbs @fold_str_index: Hash[Array[u32], usize]
      # @rbs @fold_index: Hash[fold, usize]
      # @rbs @set_index: Hash[Array[C::code_range], usize]
      # @rbs @group_list_index: Hash[Array[u32], usize]

      # @rbs @pattern_length: usize

      #: (usize pattern_length) -> void
      def initialize(pattern_length)
        @pattern_length = pattern_length
        @blocks = []
        @regions = []
        @strs = []
        @str_index = {}
        @fold_strs = []
        @fold_str_index = {}
        @folds = []
        @fold_index = {}
        @sets = []
        @set_index = {}
        @builtin_sets = []
        @group_lists = []
        @group_list_index = {}
        @repeats = []
        @repeat_sets_groups = []
        @looks = []
        @shortest_match_contents = []
        @num_atomics = 0
        @num_looks = 0
        @num_shortest_matches = 0
        @num_captures = 0
        @current_region = nil
      end

      #: (usize count) -> void
      def check_parts(count)
        raise PatternError.new(C::ERR_PROGRAM_TOO_LARGE, 0, @pattern_length) if count > MAX_PARTS
      end

      #: (usize count) -> usize
      def part_index(count)
        check_parts(count)
        count - 1
      end

      # Blocks, regions, operations and frames have internal indices independent of the instruction operands.
      #
      #: (usize index) -> void
      def check_index(index)
        raise PatternError.new(C::ERR_PROGRAM_TOO_LARGE, 0, @pattern_length) if index > 0xFFFF_FFFF
      end

      #: () -> usize
      def new_block
        check_index(@blocks.size)
        @blocks << Block.new([], nil, nil)
        @blocks.size - 1
      end

      #: (usize block, op op) -> void
      def add_op(block, op)
        ops = @blocks[block].ops
        check_index(ops.size)
        ops << op
      end

      # In the order they are laid out.
      #
      #: (term? term) -> Array[usize]
      def successors(term)
        case term
        when Goto then [term.block]
        when Split then term.blocks
        when Repeat then [term.body, term.exit]
        when RepeatEnd then [term.exit, term.head]
        when IfSet, IfSetLevel then [term.no, term.yes]
        when NegLook, ShortestMatch then [term.body, term.after]
        when Call then [term.after, term.target]
        else []
        end
      end

      # The block where the matching from `block` goes on first, past the blocks
      # that only go to another; for a loop of them, the first block of the loop
      # (Floyd's cycle detection).
      #
      #: (usize block) -> usize
      def through(block)
        slow = passed_to(block)
        fast = passed_to(slow)
        until slow == fast
          slow = passed_to(slow)
          fast = passed_to(passed_to(fast))
        end
        slow = block
        until slow == fast
          slow = passed_to(slow)
          fast = passed_to(fast)
        end
        slow
      end

      #: (usize block, term term) -> void
      def terminate(block, term)
        raise ArgumentError, "the block #{block} is terminated" if @blocks[block].term

        @blocks[block].term = term
        @blocks[block].region = @current_region
      end

      #: (region_kind kind, u32? parent, usize entry) -> usize
      def new_region(kind, parent, entry)
        check_index(@regions.size)
        @regions << Region.new(kind, parent, entry)
        @regions.size - 1
      end

      #: (String bytes) -> usize
      def str(bytes)
        str = @str_index.fetch(bytes, @strs.size)
        return str if str < @strs.size

        key = bytes.b.freeze
        str = part_index((@strs << key).size)
        @str_index[key] = str
        str
      end

      # As `str`, keeping `bytes`, which nothing changes after.
      #
      #: (String bytes) -> usize
      def own_str(bytes)
        str = @str_index.fetch(bytes, @strs.size)
        return str if str < @strs.size

        str = part_index((@strs << bytes).size)
        @str_index[bytes] = str
        str
      end

      #: (Array[u32] codes) -> usize
      def fold_str(codes)
        fold_str = @fold_str_index.fetch(codes, @fold_strs.size)
        return fold_str if fold_str < @fold_strs.size

        key = codes.dup.freeze
        fold_str = part_index((@fold_strs << key).size)
        @fold_str_index[key] = fold_str
        fold_str
      end

      #: (fold fold) -> usize
      def fold(fold)
        key = fold.dup.freeze
        @fold_index[key] ||= part_index((@folds << key).size)
      end

      #: (usize fold) -> case_folding
      def case_fold_of(fold)
        charset_mode, kind, locale = @folds[fold]
        [charset_mode, { kind:, locale: }]
      end

      #: (Array[C::code_range] ranges) -> usize
      def set(ranges)
        set = @set_index.fetch(ranges, @sets.size)
        return set if set < @sets.size

        key = ranges.dup.freeze
        set = part_index((@sets << key).size)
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

      #: (Array[u32] nums) -> usize
      def group_list(nums)
        group_list = @group_list_index.fetch(nums, @group_lists.size)
        return group_list if group_list < @group_lists.size

        key = nums.dup.freeze
        group_list = part_index((@group_lists << key).size)
        @group_list_index[key] = group_list
        group_list
      end

      #: (u32 min, u32? max, bool checks_empty, bool sets_groups) -> usize
      def new_repeat(min, max, checks_empty, sets_groups)
        @repeats << [min, max, checks_empty]
        @repeat_sets_groups << sets_groups
        part_index(@repeats.size)
      end

      #: () -> usize
      def new_atomic
        @num_atomics += 1
        part_index(@num_atomics)
      end

      #: (bool positive, bool sets_groups, bool backward) -> usize
      def new_look(positive, sets_groups, backward)
        @looks << [positive, sets_groups, backward]
        @num_looks += 1
        part_index(@num_looks)
      end

      #: () -> usize
      def new_shortest_match
        @num_shortest_matches += 1
        part_index(@num_shortest_matches)
      end

      # @kikyo skip
      #: () -> String
      def dump
        @blocks.each_with_index.map do |block, i|
          ops = block.ops.map { dump_values(it) }
          "B#{i}: #{[*ops, block.term&.then { dump_term(it) }].compact.join('; ')}"
        end.join("\n")
      end

      private

      #: (usize block) -> usize
      def passed_to(block)
        return block unless @blocks[block].ops.empty?

        term = @blocks[block].term
        term.is_a?(Goto) ? term.block : block
      end

      # @kikyo skip
      #: (term term) -> String
      def dump_term(term)
        case term
        when Goto then "goto B#{term.block}"
        when Split then "split #{term.blocks.map { "B#{it}" }.join(', ')}"
        when Repeat
          "repeat #{term.repeat} #{term.greedy ? 'greedy' : 'reluctant'} body B#{term.body} exit B#{term.exit}"
        when RepeatEnd then "repeat_end #{term.repeat} head B#{term.head} exit B#{term.exit}"
        when NegLook then "neg_look #{term.look} body B#{term.body} after B#{term.after}"
        when ShortestMatch then "shortest_match #{term.shortest_match} body B#{term.body} after B#{term.after}"
        when IfSet then "if_set #{term.group} then B#{term.yes} else B#{term.no}"
        else dump_values(term)
        end
      end

      # @kikyo skip
      #: (op | term part) -> String
      def dump_values(part) = [part.kind, *part.to_h.values].join(' ')
    end
  end
end
