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
    # Operations (arrays, the kind first):
    #
    # - `[:str, str]`: reads the bytes of the string `str`;
    # - `[:set, set]`: reads a character of the set `set`;
    # - `[:any]`, `[:any_but_newline]`: reads a character (other than the
    #   newline);
    # - `[:grapheme_cluster, mode]`: reads up to the next boundary of the
    #   grapheme clusters by the charset of `mode` (`\X`);
    # - `[:str_fold, fold_str, fold]`: reads the characters whose case
    #   foldings by `fold`, joined, are the codes of `fold_str`;
    # - `[:str_back, str]`, `[:set_back, set]`, `[:any_back]`,
    #   `[:any_but_newline_back]`, `[:str_fold_back, fold_str, fold]`,
    #   `[:grapheme_cluster_back, mode]`: the same, read backward (in a
    #   lookbehind);
    # - `[:assert, kind]`: `kind` of `ASSERTIONS`;
    # - `[:peek, table]`: at a byte whose entry of the string `table` (of
    #   `INK_PEEK_SIZE` bytes) has the bit 0 (see `PEEK`);
    # - `[:word_boundary, set]`, `[:not_word_boundary, set]`;
    # - `[:grapheme_boundary, mode]`, `[:not_grapheme_boundary, mode]`;
    # - `[:capture_begin, group]`, `[:capture_end, group]`,
    #   `[:capture_end_back, group]` (a group read backward);
    # - `[:back_ref, groups]`, `[:back_ref_back, groups]`: reads the string of
    #   the first group of the list `groups` that is set and whose string is
    #   there (backward);
    # - `[:back_ref_fold, groups, fold]`, `[:back_ref_fold_back, groups,
    #   fold]`: the same, by the case foldings by `fold`;
    # - `[:back_ref_level, groups, level]`, `[:back_ref_level_back, groups,
    #   level]`, `[:back_ref_level_fold, groups, fold, level]`,
    #   `[:back_ref_level_fold_back, groups, fold, level]`: the same, with
    #   the groups set at the depth of the calls `level` from the current one
    #   (in two's complement);
    # - `[:keep]`: moves the beginning of the match to the position (`\K`);
    # - `[:repeat_init, repeat]`;
    # - `[:atomic_begin, atomic]`, `[:atomic_end, atomic]`;
    # - `[:look_begin, look]`, `[:look_end, look]`: a positive lookaround;
    # - `[:shortest_match_from, shortest_match]`: X of the shortest match is
    #   read from the position (see `SHORTEST_MATCH_FROM`);
    # - `[:before_shortest_match, shortest_match]`: where the position is
    #   nearer than the end that the shortest match found (see
    #   `BEFORE_SHORTEST_MATCH`).
    #
    # Terminators:
    #
    # - `[:goto, block]`;
    # - `[:split, [block, ...]]`: the blocks in the order of the priority;
    # - `[:repeat, repeat, greedy, body, exit]`: the head of a repetition (see
    #   `REPEAT_GREEDY` and `REPEAT_LAZY` of tools/lib/engine_insns.rb);
    # - `[:repeat_end, repeat, head, exit]`: the end of an iteration;
    # - `[:neg_look, look, body, after]`: a negative lookaround, whose
    #   contents begin at `body`, and after which the matching goes on at
    #   `after` (see `NEG_LOOK_BEGIN`);
    # - `[:neg_look_end, look]`: the end of the contents of a negative
    #   lookaround (it fails);
    # - `[:if_set, group, then, else]`: to `then` if the group is set,
    #   otherwise to `else`;
    # - `[:if_set_level, group, level, then, else]`: the same, with the group
    #   set at the depth `level` from the current one;
    # - `[:shortest_match, shortest_match, body, after]`: the shortest match
    #   of `.*?X` of an absence operator (`.` reads any character), which
    #   begins at `body`; the matching goes on at `after` when all its ways
    #   have failed (see `SHORTEST_MATCH_BEGIN`);
    # - `[:shortest_match_end, shortest_match]`: the end of `.*?X`: records
    #   the end, and fails;
    # - `[:call, target, after]`: calls the subroutine that begins at
    #   `target`, and goes on at `after` when it returns;
    # - `[:return]`: the end of a subroutine;
    # - `[:match]`, `[:fail]`.
    #
    # Regions: the nesting of the structures of the pattern (`kind`, the
    # region that encloses it, and the blocks where it begins and where it
    # goes on after it), for the analyses. The terminator of a block is in
    # the region of the block (`region`): the region where it was set.
    class IR # :nodoc:
      ASSERTIONS = %i[begin_line end_line begin_string end_string end_string_loose begin_matching].freeze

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
        case term[0]
        when :goto then [term[1]]
        when :split then term[1]
        when :repeat then [term[3], term[4]]
        # The exit, or the block where the matching goes on when the group is
        # not set, first.
        when :repeat_end, :if_set then [term[3], term[2]]
        # The same.
        when :if_set_level then [term[4], term[3]]
        when :neg_look, :shortest_match then [term[2], term[3]]
        # The block after the call, then the subroutine.
        when :call then [term[2], term[1]]
        else []
        end
      end

      # The block where the matching from `block` goes on first: past the
      # blocks that only go to another.
      def through(block)
        seen = {}
        while @blocks[block].ops.empty? && @blocks[block].term[0] == :goto && !seen[block]
          seen[block] = true
          block = @blocks[block].term[1]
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
          ops = block.ops.map { it.join(' ') }
          "B#{i}: #{[*ops, block.term&.then { dump_term(it) }].compact.join('; ')}"
        end.join("\n")
      end

      private

      def dump_term(term)
        case term[0]
        when :goto then "goto B#{term[1]}"
        when :split then "split #{term[1].map { "B#{it}" }.join(', ')}"
        when :repeat then "repeat #{term[1]} #{term[2] ? 'greedy' : 'lazy'} body B#{term[3]} exit B#{term[4]}"
        when :repeat_end then "repeat_end #{term[1]} head B#{term[2]} exit B#{term[3]}"
        when :neg_look then "neg_look #{term[1]} body B#{term[2]} after B#{term[3]}"
        when :shortest_match then "shortest_match #{term[1]} body B#{term[2]} after B#{term[3]}"
        when :if_set then "if_set #{term[1]} then B#{term[2]} else B#{term[3]}"
        else term.join(' ')
        end
      end
    end
  end
end
