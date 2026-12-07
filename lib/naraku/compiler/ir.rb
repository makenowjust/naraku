# frozen_string_literal: true

module Naraku
  class Compiler
    # The intermediate representation of a pattern compiled for an encoding:
    # blocks of operations, which keep the concatenations, joined by their
    # terminators. A block runs its operations in order (each may fail),
    # then its terminator moves to other blocks. The parts are in arrays, and
    # refer to each other by their indices.
    #
    # The `kind` of an operation but `Assert` is also the name of its
    # instruction. `atomic` and `shortest_match` are the indices of their
    # registers.
    #
    # The regions are the nesting of the structures of the pattern, for the
    # analyses.
    #
    # `dump` is not translated to C.
    class IR # :nodoc:
      # @rbs!
      #   type assertion = :begin_line | :end_line | :begin_string | :end_string | :end_string_loose | :begin_matching
      #
      #   %a{fields: min max checks_empty}
      #   type repetition = [u32, u32?, bool]
      #
      #   # `sets_groups` is whether its contents may set a group.
      #   %a{fields: positive sets_groups backward}
      #   type look = [bool, bool, bool]
      #
      #   %a{fields: charset_mode kind locale}
      #   type fold = [C::charset_mode_t, C::case_fold_kind_t, C::case_fold_locale_t]
      #
      #   %a{fields: charset_mode case_fold}
      #   type case_folding = [C::charset_mode_t, C::case_fold_t]
      #
      #   # The contents X of a shortest match.
      #   %a{fields: entry backward}
      #   type shortest_match_contents = [usize, bool]

      # @rbs skip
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

      # Reads up to the next boundary of the grapheme clusters (`\X`).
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

      # At a boundary of the grapheme clusters (`\y`).
      GraphemeBoundary = Data.define(
        :mode #: u32
      ) do
        def kind = :grapheme_boundary
      end

      # Not at a boundary of the grapheme clusters (`\Y`).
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

      # @rbs skip
      BACK_REFS = [
        BackRef, BackRefBack, BackRefFold, BackRefFoldBack,
        BackRefLevel, BackRefLevelBack, BackRefLevelFold, BackRefLevelFoldBack
      ].freeze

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

      # The head of the repetition `repeat`, whose iterations begin at `body`,
      # and after which the matching goes on at `exit`.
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

      # The negative lookaround `look`, whose contents begin at `body`, and
      # after which the matching goes on at `after`.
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

      # The shortest match of `.*?X` of an absence operator (`.` reads any
      # character); the matching goes on at `after` when all its ways have
      # failed.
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
      # ranges of the absence operator whose shortest match is
      # `shortest_match` (`nil` for a repetition).
      LoopRegion = Data.define(
        :shortest_match #: usize?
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
        :region #: usize?
      )

      # The parent is `nil` for the pattern and the subroutines.
      Region = Struct.new(
        :kind, #: region_kind
        :parent, #: usize?
        :entry #: usize
      )

      attr_reader :blocks #: Array[Block]
      attr_reader :regions #: Array[Region]
      attr_reader :strs #: Array[String]
      attr_reader :fold_strs #: Array[Array[u32]]
      attr_reader :folds #: Array[fold]
      attr_reader :sets #: Array[Array[C::range]]
      # The lists of the numbers of groups of the back references.
      attr_reader :group_lists #: Array[Array[u32]]
      attr_reader :repeats #: Array[repetition]
      # Whether the contents of each repetition may set a group.
      attr_reader :repeat_sets_groups #: Array[bool]
      attr_reader :looks #: Array[look]
      attr_reader :shortest_match_contents #: Array[shortest_match_contents]
      attr_accessor :num_atomics #: usize
      attr_accessor :num_looks #: usize
      attr_accessor :num_shortest_matches #: usize
      attr_accessor :num_captures #: u32
      attr_accessor :current_region #: usize?

      # @rbs @str_index: Hash[String, usize]
      # @rbs @fold_str_index: Hash[Array[u32], usize]
      # @rbs @fold_index: Hash[fold, usize]
      # @rbs @set_index: Hash[Array[C::range], usize]
      # @rbs @group_list_index: Hash[Array[u32], usize]

      #: () -> void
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
        @shortest_match_contents = []
        @num_atomics = 0
        @num_looks = 0
        @num_shortest_matches = 0
        @num_captures = 0
        @current_region = nil
      end

      #: () -> usize
      def new_block
        @blocks << Block.new([], nil, nil)
        @blocks.size - 1
      end

      #: (usize block, op op) -> void
      def add_op(block, op) = @blocks[block].ops << op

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

      # The block where the matching from `block` goes on first: past the
      # blocks that only go to another. If they go round a loop, it is the
      # first block of the loop on the way from `block` (Floyd's cycle
      # detection, with no set of the blocks passed).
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

      #: (region_kind kind, usize? parent, usize entry) -> usize
      def new_region(kind, parent, entry)
        @regions << Region.new(kind, parent, entry)
        @regions.size - 1
      end

      #: (String bytes) -> usize
      def str(bytes)
        bytes = bytes.b.freeze
        @str_index[bytes] ||= (@strs << bytes).size - 1
      end

      #: (Array[u32] codes) -> usize
      def fold_str(codes)
        key = codes.dup.freeze
        @fold_str_index[key] ||= (@fold_strs << key).size - 1
      end

      #: (fold fold) -> usize
      def fold(fold)
        key = fold.dup.freeze
        @fold_index[key] ||= (@folds << key).size - 1
      end

      #: (usize fold) -> case_folding
      def case_fold_of(fold)
        charset_mode, kind, locale = @folds[fold]
        [charset_mode, { kind:, locale: }]
      end

      #: (Array[C::range] ranges) -> usize
      def set(ranges)
        key = ranges.dup.freeze
        @set_index[key] ||= (@sets << key).size - 1
      end

      #: (Array[u32] nums) -> usize
      def group_list(nums)
        key = nums.dup.freeze
        @group_list_index[key] ||= (@group_lists << key).size - 1
      end

      #: (u32 min, u32? max, bool checks_empty, bool sets_groups) -> usize
      def new_repeat(min, max, checks_empty, sets_groups)
        @repeats << [min, max, checks_empty]
        @repeat_sets_groups << sets_groups
        @repeats.size - 1
      end

      #: () -> usize
      def new_atomic
        @num_atomics += 1
        @num_atomics - 1
      end

      #: (bool positive, bool sets_groups, bool backward) -> usize
      def new_look(positive, sets_groups, backward)
        @looks << [positive, sets_groups, backward]
        @num_looks += 1
        @num_looks - 1
      end

      #: () -> usize
      def new_shortest_match
        @num_shortest_matches += 1
        @num_shortest_matches - 1
      end

      # For the tests and the debugging.
      #
      # @rbs skip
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

      # @rbs skip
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

      # @rbs skip
      def dump_values(part) = [part.kind, *part.to_h.values].join(' ')
    end
  end
end
