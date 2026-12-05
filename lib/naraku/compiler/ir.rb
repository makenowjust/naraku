# frozen_string_literal: true

module Naraku
  class Compiler
    # The intermediate representation of a pattern compiled for an encoding:
    # blocks of operations, which keep the concatenations, joined by their
    # terminators. A block runs its operations in order (each may fail),
    # then its terminator moves to other blocks.
    #
    # The parts are in arrays, and refer to each other by their indices.
    #
    # The operations and the terminators are values of a class for each
    # kind (below), with named fields. `kind` is the kind as a Symbol, which
    # `dump` writes before the fields in their order; that of an operation
    # but `Assert` is also the name of its instruction
    # (tools/lib/engine_insns.rb). A field of an index is that of an array of the
    # IR: `str` and `table` of `strs`, `fold_str` of `fold_strs`, `fold` of
    # `folds`, `set` of `sets`, `groups` of `group_lists`, `repeat` of
    # `repeats`, `look` of `looks`, and the blocks of `blocks`; `atomic` and
    # `shortest_match` are the indices of their registers. `mode` is a charset
    # mode as the value of the C API, and `group` the number of a group.
    #
    # Regions: the nesting of the structures of the pattern (`kind`, the
    # region that encloses it, and the blocks where it begins and where it
    # goes on after it), for the analyses. The terminator of a block is in
    # the region of the block (`region`): the region where it was set.
    class IR # :nodoc:
      # @rbs!
      #   # The assertions of the position (`Assert`).
      #   type assertion = :begin_line | :end_line | :begin_string | :end_string | :end_string_loose | :begin_matching

      ASSERTIONS = %i[begin_line end_line begin_string end_string end_string_loose begin_matching].freeze

      # ----------------------------------------------------------------------
      # Operations
      # ----------------------------------------------------------------------

      # Reads the bytes of the string `str`.
      Str = Data.define(
        :str #: usize
      ) do
        def kind = :str
      end

      # Reads a character of the set `set`.
      CharSet = Data.define(
        :set #: usize
      ) do
        def kind = :set
      end

      # Reads a character.
      Any = Data.define do
        def kind = :any
      end

      # Reads a character other than the newline.
      AnyButNewline = Data.define do
        def kind = :any_but_newline
      end

      # Reads up to the next boundary of the grapheme clusters by the charset
      # of `mode` (`\X`).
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

      # `Str` read backward (in a lookbehind).
      StrBack = Data.define(
        :str #: usize
      ) do
        def kind = :str_back
      end

      # `CharSet` read backward.
      CharSetBack = Data.define(
        :set #: usize
      ) do
        def kind = :set_back
      end

      # `Any` read backward.
      AnyBack = Data.define do
        def kind = :any_back
      end

      # `AnyButNewline` read backward.
      AnyButNewlineBack = Data.define do
        def kind = :any_but_newline_back
      end

      # `StrFold` read backward.
      StrFoldBack = Data.define(
        :fold_str, #: usize
        :fold #: usize
      ) do
        def kind = :str_fold_back
      end

      # `GraphemeCluster` read backward.
      GraphemeClusterBack = Data.define(
        :mode #: u32
      ) do
        def kind = :grapheme_cluster_back
      end

      # The assertion `assertion` (of `ASSERTIONS`) at the position.
      Assert = Data.define(
        :assertion #: assertion
      ) do
        def kind = :assert
      end

      # At a byte whose entry of the string `table` (of `INK_PEEK_SIZE` bytes)
      # has the bit 0 (see `PEEK`).
      Peek = Data.define(
        :table #: usize
      ) do
        def kind = :peek
      end

      # Between a character of the set `set` and one that is not (`\b`).
      WordBoundary = Data.define(
        :set #: usize
      ) do
        def kind = :word_boundary
      end

      # Not between a character of the set `set` and one that is not (`\B`).
      NotWordBoundary = Data.define(
        :set #: usize
      ) do
        def kind = :not_word_boundary
      end

      # At a boundary of the grapheme clusters by the charset of `mode` (`\y`).
      GraphemeBoundary = Data.define(
        :mode #: u32
      ) do
        def kind = :grapheme_boundary
      end

      # Not at a boundary of the grapheme clusters by the charset of `mode`
      # (`\Y`).
      NotGraphemeBoundary = Data.define(
        :mode #: u32
      ) do
        def kind = :not_grapheme_boundary
      end

      # Enters the group `group`.
      CaptureBegin = Data.define(
        :group #: u32
      ) do
        def kind = :capture_begin
      end

      # Leaves the group `group`.
      CaptureEnd = Data.define(
        :group #: u32
      ) do
        def kind = :capture_end
      end

      # Leaves the group `group` read backward.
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

      # `BackRef` read backward.
      BackRefBack = Data.define(
        :groups #: usize
      ) do
        def kind = :back_ref_back
      end

      # `BackRef` by the case foldings by `fold`.
      BackRefFold = Data.define(
        :groups, #: usize
        :fold #: usize
      ) do
        def kind = :back_ref_fold
      end

      # `BackRefFold` read backward.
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

      # `BackRefLevel` read backward.
      BackRefLevelBack = Data.define(
        :groups, #: usize
        :level #: u32
      ) do
        def kind = :back_ref_level_back
      end

      # `BackRefLevel` by the case foldings by `fold`.
      BackRefLevelFold = Data.define(
        :groups, #: usize
        :fold, #: usize
        :level #: u32
      ) do
        def kind = :back_ref_level_fold
      end

      # `BackRefLevelFold` read backward.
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

      # Begins the repetition `repeat`.
      RepeatInit = Data.define(
        :repeat #: usize
      ) do
        def kind = :repeat_init
      end

      # Enters the atomic group `atomic`.
      AtomicBegin = Data.define(
        :atomic #: usize
      ) do
        def kind = :atomic_begin
      end

      # Leaves the atomic group `atomic`.
      AtomicEnd = Data.define(
        :atomic #: usize
      ) do
        def kind = :atomic_end
      end

      # Enters the positive lookaround `look`.
      LookBegin = Data.define(
        :look #: usize
      ) do
        def kind = :look_begin
      end

      # Leaves the positive lookaround `look`.
      LookEnd = Data.define(
        :look #: usize
      ) do
        def kind = :look_end
      end

      # X of the shortest match `shortest_match` is read from the position
      # (see `SHORTEST_MATCH_FROM`).
      ShortestMatchFrom = Data.define(
        :shortest_match #: usize
      ) do
        def kind = :shortest_match_from
      end

      # Where the position is nearer than the end that the shortest match
      # `shortest_match` found (see `BEFORE_SHORTEST_MATCH`).
      BeforeShortestMatch = Data.define(
        :shortest_match #: usize
      ) do
        def kind = :before_shortest_match
      end

      # The back references, of all the kinds.
      BACK_REFS = [
        BackRef, BackRefBack, BackRefFold, BackRefFoldBack,
        BackRefLevel, BackRefLevelBack, BackRefLevelFold, BackRefLevelFoldBack
      ].freeze

      # ----------------------------------------------------------------------
      # Terminators
      # ----------------------------------------------------------------------

      # Goes to `block`.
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

      # The head of the repetition `repeat` (see `REPEAT_GREEDY` and
      # `REPEAT_LAZY` of tools/lib/engine_insns.rb), whose iterations begin at
      # `body`, and after which the matching goes on at `exit`.
      Repeat = Data.define(
        :repeat, #: usize
        :greedy, #: bool
        :body, #: usize
        :exit #: usize
      ) do
        def kind = :repeat
      end

      # The end of an iteration of the repetition `repeat`, whose head is
      # `head`.
      RepeatEnd = Data.define(
        :repeat, #: usize
        :head, #: usize
        :exit #: usize
      ) do
        def kind = :repeat_end
      end

      # The negative lookaround `look`, whose contents begin at `body`, and
      # after which the matching goes on at `after` (see `NEG_LOOK_BEGIN`).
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

      # To `yes` if the group `group` is set, otherwise to `no`.
      IfSet = Data.define(
        :group, #: u32
        :yes, #: usize
        :no #: usize
      ) do
        def kind = :if_set
      end

      # `IfSet` with the group set at the depth `level` from the current one.
      IfSetLevel = Data.define(
        :group, #: u32
        :level, #: u32
        :yes, #: usize
        :no #: usize
      ) do
        def kind = :if_set_level
      end

      # The shortest match `shortest_match` of `.*?X` of an absence operator
      # (`.` reads any character), which begins at `body`; the matching goes
      # on at `after` when all its ways have failed (see
      # `SHORTEST_MATCH_BEGIN`).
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

      # Calls the subroutine that begins at `target`, and goes on at `after`
      # when it returns.
      Call = Data.define(
        :target, #: usize
        :after #: usize
      ) do
        def kind = :call
      end

      # The end of a subroutine.
      Return = Data.define do
        def kind = :return
      end

      # The match.
      Match = Data.define do
        def kind = :match
      end

      # Fails.
      Fail = Data.define do
        def kind = :fail
      end

      Block = Struct.new(:ops, :term, :region)
      Region = Struct.new(:kind, :parent, :entry, :exit, :data)

      attr_reader :blocks, :regions, :strs, :fold_strs, :folds, :sets, :group_lists, :repeats, :repeat_sets_groups,
                  :looks, :shortest_match_contents
      attr_accessor :num_atomics, :num_looks, :num_shortest_matches, :num_captures, :current_region

      def initialize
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
        @group_lists = []
        @group_list_index = {}
        @repeats = []
        @repeat_sets_groups = []
        @looks = []
        # The contents X of each shortest match: the block where X begins, and
        # whether it is read backward (in a lookbehind).
        @shortest_match_contents = []
        @num_atomics = 0
        @num_looks = 0
        @num_shortest_matches = 0
        @num_captures = 0
      end

      def new_block
        @blocks << Block.new([], nil, nil)
        @blocks.size - 1
      end

      def add_op(block, op) = @blocks[block].ops << op

      # The blocks a terminator goes to, in the order they are laid out.
      def successors(term)
        case term
        when Goto then [term.block]
        when Split then term.blocks
        when Repeat then [term.body, term.exit]
        # The exit, or the block where the matching goes on when the group is
        # not set, first.
        when RepeatEnd then [term.exit, term.head]
        when IfSet, IfSetLevel then [term.no, term.yes]
        when NegLook, ShortestMatch then [term.body, term.after]
        # The block after the call, then the subroutine.
        when Call then [term.after, term.target]
        else []
        end
      end

      # The block where the matching from `block` goes on first: past the
      # blocks that only go to another.
      def through(block)
        seen = {}
        while @blocks[block].ops.empty? && @blocks[block].term.is_a?(Goto) && !seen[block]
          seen[block] = true
          block = @blocks[block].term.block
        end
        block
      end

      def terminate(block, term)
        raise ArgumentError, "the block #{block} is terminated" if @blocks[block].term

        @blocks[block].term = term
        @blocks[block].region = @current_region
      end

      def new_region(kind, parent, entry, data = nil)
        @regions << Region.new(kind, parent, entry, nil, data)
        @regions.size - 1
      end

      # The index of the string `bytes` (the same strings are one).
      def str(bytes)
        bytes = bytes.b.freeze
        @str_index[bytes] ||= (@strs << bytes).size - 1
      end

      # The index of the string of the codes `codes`, after the case folding.
      def fold_str(codes)
        key = codes.dup.freeze
        @fold_str_index[key] ||= (@fold_strs << key).size - 1
      end

      # The index of the case folding `fold`: `[charset mode, mode, locale]`,
      # as the values of the C API.
      def fold(fold)
        key = fold.dup.freeze
        @fold_index[key] ||= (@folds << key).size - 1
      end

      # The index of the set of the code ranges `ranges`.
      def set(ranges)
        key = ranges.map { it.dup.freeze }.freeze
        @set_index[key] ||= (@sets << key).size - 1
      end

      # The index of the list of the numbers of groups `nums`.
      def group_list(nums)
        key = nums.dup.freeze
        @group_list_index[key] ||= (@group_lists << key).size - 1
      end

      # A repetition from `min` to `max` (`nil` for no upper bound), whose
      # iterations are checked for emptiness if `checks_empty`, and whose
      # contents may set a group if `sets_groups`.
      def new_repeat(min, max, checks_empty, sets_groups)
        @repeats << [min, max, checks_empty]
        @repeat_sets_groups << sets_groups
        @repeats.size - 1
      end

      def new_atomic
        @num_atomics += 1
        @num_atomics - 1
      end

      # A lookaround: whether it is positive, whether its contents may set a
      # group, and whether it reads backward.
      def new_look(positive, sets_groups, backward)
        @looks << [positive, sets_groups, backward]
        @num_looks += 1
        @num_looks - 1
      end

      def new_shortest_match
        @num_shortest_matches += 1
        @num_shortest_matches - 1
      end

      # A text of the blocks, for the tests and the debugging.
      def dump
        @blocks.each_with_index.map do |block, i|
          ops = block.ops.map { dump_values(it) }
          "B#{i}: #{[*ops, block.term&.then { dump_term(it) }].compact.join('; ')}"
        end.join("\n")
      end

      private

      def dump_term(term)
        case term
        when Goto then "goto B#{term.block}"
        when Split then "split #{term.blocks.map { "B#{it}" }.join(', ')}"
        when Repeat
          "repeat #{term.repeat} #{term.greedy ? 'greedy' : 'lazy'} body B#{term.body} exit B#{term.exit}"
        when RepeatEnd then "repeat_end #{term.repeat} head B#{term.head} exit B#{term.exit}"
        when NegLook then "neg_look #{term.look} body B#{term.body} after B#{term.after}"
        when ShortestMatch then "shortest_match #{term.shortest_match} body B#{term.body} after B#{term.after}"
        when IfSet then "if_set #{term.group} then B#{term.yes} else B#{term.no}"
        else dump_values(term)
        end
      end

      # The kind of an operation or a terminator, and its fields in their order.
      def dump_values(part) = [part.kind, *part.to_h.values].join(' ')
    end
  end
end
