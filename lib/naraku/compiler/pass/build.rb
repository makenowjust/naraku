# frozen_string_literal: true

module Naraku
  class Compiler
    # Makes the IR of a tree (`Tree`) for an encoding: the settings of each
    # node applied, the names resolved, and the nodes that read one character
    # made sets of characters. It is translated to C (kikyo/README.md).
    #
    # The build takes the tasks on a stack (`@tasks`) in turn: a task builds
    # a node, or does a step before or after the nodes in it, so that the
    # depth of the tree takes no depth of calls. A task adds to the block
    # where the matching is (`@block`), and may move it: after the tasks of a
    # node, `@block` is the block where the matching goes on after the node.
    #
    # The nodes are read in the direction `@dir`: `:forward`, or `:backward`
    # in a lookbehind, where a node reads the string that ends at the current
    # position, and a concatenation reads its last part first.
    class Builder # :nodoc: # rubocop:disable Metrics/ClassLength
      # @rbs!
      #   # A subroutine of the calls: the number of the group (0 for the whole
      #   # pattern), and the direction.
      #   %a{fields: group dir}
      #   type subroutine = [u32, direction]
      #
      #   # An edge of a trie: the node it leaves, and what it reads.
      #   %a{fields: node unit}
      #   type trie_edge = [usize, String]

      # Builds the node at `node`.
      Build = Data.define(
        :node #: usize
      )

      # Reads a character of a set.
      ReadSet = Data.define(
        :ranges #: Array[code_range]
      )

      # Reads the bytes `bytes`.
      ReadStr = Data.define(
        :bytes #: String
      )

      # Reads the empty string (one of the sequences of a set).
      ReadNothing = Data.define

      # Under `i`, reads a character of the set `ranges`, then the case
      # folding `rest`, by the case folding of the node at `node`.
      ReadFolded = Data.define(
        :ranges, #: Array[code_range]
        :rest, #: Array[u32]
        :node #: usize
      )

      # Reads the bytes `bytes` to the node `trie` of a trie, then one of the
      # ways on from it (see `trie_ways`).
      ReadTrie = Data.define(
        :trie, #: usize
        :bytes, #: String
        :shorter_first #: bool
      )

      # Begins a branch of a choice: a new block, one of `entries`.
      BeginBranch = Data.define(
        :entries #: Array[usize]
      )

      # Ends the choice of the block `block` between the branches that begin
      # at `entries`, and goes on at `join`, where they end.
      EndChoice = Data.define(
        :block, #: usize
        :entries, #: Array[usize]
        :join #: usize
      )

      # Adds the operation `op`.
      AddOp = Data.define(
        :op #: IR::op
      )

      # Ends the block with the terminator `term`.
      Terminate = Data.define(
        :term #: IR::term
      )

      # Ends the block `block` with the terminator `term`.
      TerminateAt = Data.define(
        :block, #: usize
        :term #: IR::term
      )

      # Goes on at the block `block`.
      GoOn = Data.define(
        :block #: usize
      )

      # Leaves the region for its parent, `parent`.
      LeaveRegion = Data.define(
        :parent #: usize?
      )

      # Reads in the direction `dir` again (after the contents of a
      # lookaround).
      RestoreDir = Data.define(
        :dir #: direction
      )

      # The rest of a repetition at `node` from `min` to `max` (`nil` for no
      # upper bound), after the mandatory iterations read before it if
      # `unrolled`.
      RepeatRest = Data.define(
        :node, #: usize
        :min, #: u32
        :max, #: u32?
        :greedy, #: bool
        :unrolled #: bool
      )

      # An optional iteration of a repetition: a choice between it (with the
      # next ones) and `exit`.
      OptionalIteration = Data.define(
        :exit, #: usize
        :greedy #: bool
      )

      # The ranges of an absence operator, after the contents of its shortest
      # match `shortest_match`, from the block `after`.
      AfterAbsence = Data.define(
        :shortest_match, #: usize
        :after #: usize
      )

      # @rbs!
      #   # A task of the build.
      #   type task = Build | ReadSet | ReadStr | ReadNothing | ReadFolded | ReadTrie | BeginBranch | EndChoice | AddOp
      #             | Terminate | TerminateAt | GoOn | LeaveRegion | RestoreDir | RepeatRest | OptionalIteration
      #             | AfterAbsence

      # The most nodes of the contents of a repetition, times its lower bound,
      # whose mandatory iterations are read before its loop; times its upper
      # bound, whose optional iterations are choices one in another.
      UNROLL_LIMIT = 16 #: usize

      # The most nodes of a group in a subroutine that a call not expanded
      # calls, which the subroutine reads in place: a larger one is a call of
      # its own subroutine (see `build_call`). A call takes a frame on the
      # stack, which costs more than the matching of a small group, the more
      # for small groups one in another that begin at the same position; read
      # in place, each node of them is still in a bounded number of
      # subroutines.
      MAX_NESTED_GROUP_NODES = 16 #: usize

      # @rbs @tree: Tree
      # @rbs @enc: C::Encoding
      # @rbs @optimize: bool
      # @rbs @names: Names
      # @rbs @folds: CaseFolds
      # @rbs @char_sets: CharSets
      # @rbs @nullable: Nullable
      # @rbs @rewrites: TreeRewrites
      # @rbs @inlined: Array[bool]
      # @rbs @called: Array[bool]
      # @rbs @in_subroutine: bool
      # @rbs @class_set_singles: Array[Array[code_range]]
      # @rbs @class_set_sequences: Array[Array[Array[u32]]]
      # @rbs @ir: IR
      # @rbs @region: usize?
      # @rbs @dir: direction
      # @rbs @block: usize
      # @rbs @tasks: Array[task]
      # @rbs @subroutines: Array[subroutine]
      # @rbs @subroutine_entries: Array[usize]
      # @rbs @subroutine_indices: Hash[subroutine, usize]
      # @rbs @trie_units: Array[String]
      # @rbs @trie_children: Array[Array[usize]]
      # @rbs @trie_terminals: Array[bool]
      # @rbs @trie_indices: Hash[trie_edge, usize]

      # The build reads the passes of the tree before it (see
      # `Pipeline.build`): the nodes that may match the empty string
      # (`nullable`), the rewrites (`rewrites`, made with `char_sets`), and the
      # calls to expand (`inlined`, none without the optimizations). `names`,
      # `folds` and `char_sets` are those of `enc`.
      #
      #: (Tree tree, C::Encoding enc, bool optimize, Names names, CaseFolds folds, CharSets char_sets, Nullable nullable,
      #   TreeRewrites rewrites, Array[bool] inlined) -> void
      def initialize(tree, enc, optimize, names, folds, char_sets, nullable, rewrites, inlined)
        @tree = tree
        @enc = enc
        @optimize = optimize
        @names = names
        @folds = folds
        @char_sets = char_sets
        @nullable = nullable
        @rewrites = rewrites
        @inlined = inlined
        # The groups that the calls not expanded call (`find_called_groups`),
        # and whether the build is in a subroutine (see `build_call`).
        @called = Array.new(tree.groups.size, false)
        @in_subroutine = false
        # The sets under `(*class_sets)` by their nodes: their characters and
        # their sequences.
        @class_set_singles = Array.new(tree.nodes.size, [])
        @class_set_sequences = Array.new(tree.nodes.size, [])
        @ir = IR.new
        @region = nil
        @dir = :forward
        @block = 0
        @tasks = []
        # The subroutines of the calls, in the order they are found, and the
        # blocks where they begin.
        @subroutines = []
        @subroutine_entries = []
        @subroutine_indices = {}
        # The nodes of the tries of the sequences of the sets: what the edge
        # to each reads, its children, and whether a sequence ends at it.
        @trie_units = []
        @trie_children = []
        @trie_terminals = []
        @trie_indices = {}
      end

      # The IR of the pattern of `num_captures` groups, whose first call of a
      # recursion at the same position is `recursion` (`nil` for none; see
      # `RecursionAtSamePosition#find`).
      #
      #: (u32 num_captures, usize? recursion) -> IR
      def build_pattern(num_captures, recursion)
        check_keeps
        check_recursion(recursion)
        find_called_groups
        check_names
        collect_class_sets
        @ir.num_captures = num_captures
        entry = @ir.new_block
        enter_region(IR::PatternRegion.new, entry)
        @block = entry
        @tasks << Build.new(0)
        run
        @ir.terminate(@block, IR::Match.new)
        build_subroutines
        @ir
      end

      private

      # The group (or the whole pattern) that a call of the group `num`
      # reads.
      #
      #: (u32 num) -> usize
      def call_target(num) = num.zero? ? 0 : @tree.groups[num]

      # `\K` in a lookaround, or in a group that a call in a lookaround
      # reaches, is an error of the pattern, so that the beginning of a match
      # does not move after its end, or before where the search began. The
      # parser finds the ones written in a lookaround; the check also finds
      # them, so that it states the whole rule.
      #
      #: () -> void
      def check_keeps
        # The end of the outermost lookaround around the node.
        lookaround_end = 0 #: usize
        @tree.nodes.each_with_index do |node, i|
          if i < lookaround_end
            raise PatternError.new(C::ERR_KEEP_IN_LOOKAROUND, node.span_offset, node.span_length) if reaches_keep?(node)
          elsif node.type == C::NODE_TYPE_ASSERTION && lookaround?(node.assertion_type)
            lookaround_end = node.subtree_end
          end
        end
      end

      # Whether the node is `\K`, or a call of a group that reaches one.
      #
      #: (Tree::Node node) -> bool
      def reaches_keep?(node)
        return true if node.type == C::NODE_TYPE_KEEP

        node.type == C::NODE_TYPE_CALL && @tree.keep_reachable?(call_target(node.capture_num))
      end

      #: (C::assertion_type_t type) -> bool
      def lookaround?(type)
        case type
        when C::ASSERTION_TYPE_POSITIVE_LOOKAHEAD, C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD, C::ASSERTION_TYPE_POSITIVE_LOOKBEHIND,
             C::ASSERTION_TYPE_NEGATIVE_LOOKBEHIND
          true
        else false
        end
      end

      # A recursion at the same position is an error of the pattern, at its
      # first call `call` (see `RecursionAtSamePosition`).
      #
      #: (usize? call) -> void
      def check_recursion(call)
        return if call.nil?

        node = @tree.nodes[call]
        raise PatternError.new(C::ERR_RECURSION_AT_SAME_POSITION, node.span_offset, node.span_length)
      end

      # The groups that a call not expanded calls, which have subroutines:
      # none in a pattern that reads the groups at a level, where a group
      # nested in a subroutine is read in place (a call of its subroutine
      # would read it one depth deeper).
      #
      #: () -> void
      def find_called_groups
        return if @tree.reads_levels?

        @tree.nodes.each_with_index { |node, i| @called[node.capture_num] = true if node.type == C::NODE_TYPE_CALL && !@inlined[i] }
      end

      # The names of the properties and of the characters, and the ranges of
      # the classes, are looked up before the build, in the order of the
      # pattern (a lookbehind is built from its end), so that an error is
      # given at the first.
      #
      #: () -> void
      def check_names
        @tree.nodes.each_with_index do |node, i|
          case node.type
          when C::NODE_TYPE_CHAR_PROP
            expr = @tree.exprs[node.expr]
            @names.prop(expr.name, expr.name_offset, expr.name_length, node.charset_mode, node.class_sets,
                        node.string_escapes)
          when C::NODE_TYPE_CHAR_NAME
            expr = @tree.exprs[node.expr]
            @names.char_name(expr.name, expr.name_offset, expr.name_length, node.charset_mode, node.string_escapes)
          when C::NODE_TYPE_CHAR_CLASS then @char_sets.check_names(@tree, i, node.class_sets)
          end
        end
      end

      # The sets under `(*class_sets)`, made in the order of the pattern, and
      # the complements of the other classes checked (a complement of a set
      # that may have a sequence or a string is an error).
      #
      #: () -> void
      def collect_class_sets
        @tree.nodes.each_with_index do |node, i|
          if node.class_sets && (node.type == C::NODE_TYPE_CHAR_CLASS || node.type == C::NODE_TYPE_CHAR_PROP) # rubocop:disable Style/MultipleComparison
            set = ClassSet.of_node(@tree, i, @names, @char_sets, @folds)
            @class_set_singles[i] = set.singles
            @class_set_sequences[i] = set.sequences
          end
          @char_sets.check_complements(@tree, i) unless node.class_sets
        end
      end

      # Takes the tasks until none is left.
      #
      #: () -> void
      def run
        step(@tasks.pop) until @tasks.empty?
      end

      #: (task task) -> void
      def step(task)
        case task
        when Build then build(task.node)
        when ReadSet then read_set(task.ranges)
        when ReadStr then read_str(task.bytes)
        when ReadNothing
          # The empty string is read where the matching is.
        when ReadFolded
          read_set(task.ranges)
          read_fold_str(task.rest, task.node)
        when ReadTrie then read_trie(task.trie, task.bytes, task.shorter_first)
        when BeginBranch
          @block = @ir.new_block
          task.entries << @block
        when EndChoice
          @ir.terminate(task.block, IR::Split.new(task.entries))
          @block = task.join
        when AddOp then @ir.add_op(@block, task.op)
        when Terminate then @ir.terminate(@block, task.term)
        when TerminateAt then @ir.terminate(task.block, task.term)
        when GoOn then @block = task.block
        when LeaveRegion then leave_region(task.parent)
        when RestoreDir then @dir = task.dir
        when RepeatRest then repeat_rest(task.node, task.min, task.max, task.greedy, task.unrolled)
        when OptionalIteration
          body = @ir.new_block
          @ir.terminate(@block, IR::Split.new(task.greedy ? [body, task.exit] : [task.exit, body]))
          @block = body
        when AfterAbsence then absence_ranges(task.shortest_match, task.after)
        end
      end

      #: (usize i) -> void
      def build(i)
        node = @tree.nodes[i]
        case node.type
        when C::NODE_TYPE_LITERAL then build_literal(i, node.buf)
        when C::NODE_TYPE_CHAR_NAME then build_literal(i, char_name_bytes(i))
        when C::NODE_TYPE_CHAR_TYPE then read_set(@char_sets.of_node(@tree, i))
        when C::NODE_TYPE_CHAR_PROP, C::NODE_TYPE_CHAR_CLASS then build_char_set(i)
        when C::NODE_TYPE_DOT
          if node.allows_newline
            read_any(@block)
          else
            add_read(@block, IR::AnyButNewline.new, IR::AnyButNewlineBack.new)
          end
        when C::NODE_TYPE_GRAPHEME_CLUSTER
          mode = mode_of(i)
          add_read(@block, IR::GraphemeCluster.new(mode), IR::GraphemeClusterBack.new(mode))
        when C::NODE_TYPE_NEWLINE then build_newline
        when C::NODE_TYPE_ASSERTION then build_assertion(i)
        when C::NODE_TYPE_QUANTIFIER then build_quantifier(i)
        when C::NODE_TYPE_CAPTURE
          if nested_call?(i)
            call_subroutine(node.capture_num)
          else
            build_capture(i)
          end
        when C::NODE_TYPE_GROUP then build_child(i)
        when C::NODE_TYPE_ATOMIC
          begin_atomic
          build_child(i)
        when C::NODE_TYPE_BACK_REF then build_back_ref(i)
        when C::NODE_TYPE_CALL then build_call(i)
        when C::NODE_TYPE_ABSENCE then build_absence(i)
        when C::NODE_TYPE_KEEP then @ir.add_op(@block, IR::Keep.new)
        when C::NODE_TYPE_CONDITIONAL then build_conditional(i)
        when C::NODE_TYPE_CONCAT then build_concat(i)
        when C::NODE_TYPE_ALT then build_alt(i)
        else raise NotImplementedError, "node #{node.type}"
        end
      end

      # Builds the child of the node at `i`, if it has one.
      #
      #: (usize i) -> void
      def build_child(i)
        @tasks << Build.new(i + 1) if child?(i)
      end

      #: (usize i) -> bool
      def child?(i) = @tree.nodes[i].subtree_end > i + 1

      # The children of the node at `i`.
      #
      #: (usize i) -> Array[usize]
      def children_of(i)
        children = [] #: Array[usize]
        child = i + 1
        while child < @tree.nodes[i].subtree_end
          children << child
          child = @tree.nodes[child].subtree_end
        end
        children
      end

      # ----------------------------------------------------------------------
      # Characters
      # ----------------------------------------------------------------------

      # A literal reads its characters `buf` as they are, or, under `i`, the
      # characters whose case foldings, joined, are the case folding of the
      # literal. The codes of the case folding that only their characters
      # fold to are read as their bytes.
      #
      #: (usize i, String buf) -> void
      def build_literal(i, buf)
        node = @tree.nodes[i]
        unless node.ignore_case
          read_str(buf)
          return
        end

        folded = [] #: Array[u32]
        codes_of(buf).each { |code| @folds.fold(code, node.case_fold, node.charset_mode).each { folded << it } }
        others = @folds.folded_from_others(node.case_fold, node.charset_mode)
        # The runs of the codes that the others fold to, and of the other
        # codes.
        parts = [] #: Array[Array[u32]]
        folded.each do |code|
          if parts.empty? || sorted_include?(others, parts.last.first) != sorted_include?(others, code)
            parts << [code]
          else
            parts.last << code
          end
        end
        parts.size.times do |k|
          part = @dir == :forward ? parts[k] : parts[parts.size - 1 - k]
          if sorted_include?(others, part.first)
            read_fold_str(part, i)
          else
            read_str(encode_all(part))
          end
        end
      end

      # Whether the sorted codes `codes` have `code`.
      #
      #: (Array[u32] codes, u32 code) -> bool
      def sorted_include?(codes, code)
        k = codes.bsearch_index { it >= code } || codes.size
        k < codes.size && codes[k] == code
      end

      #: (String bytes) -> Array[u32]
      def codes_of(bytes)
        codes = [] #: Array[u32]
        pos = 0 #: usize
        while pos < bytes.bytesize
          char = C.scheme_next(scheme, bytes.byteslice(pos, bytes.bytesize - pos))
          codes << char[:code]
          pos += char[:len]
        end
        codes
      end

      #: (u32 code) -> String
      def encode(code)
        result, bytes = C.scheme_encode(scheme, code, C::SCHEME_MAX_CHAR_LEN)
        status = result[:status]
        raise "cannot encode #{code}: #{status}" unless status == C::ENCODE_OK

        bytes
      end

      # The bytes of the codes, one after another.
      #
      #: (Array[u32] codes) -> String
      def encode_all(codes)
        bytes = [] #: Array[u8]
        codes.each do |code|
          char = encode(code)
          char.bytesize.times { bytes << char.getbyte(it) }
        end
        bytes.pack('C*')
      end

      # The case folding of the node at `i`, for the instructions.
      #
      #: (usize i) -> usize
      def fold_of(i)
        node = @tree.nodes[i]
        @ir.fold([node.charset_mode, node.case_fold[:kind], node.case_fold[:locale]])
      end

      # The charset mode of the node at `i`.
      #
      #: (usize i) -> C::charset_mode_t
      def mode_of(i) = @tree.nodes[i].charset_mode

      # The scheme of the encoding.
      #
      #: () -> C::scheme_t
      def scheme = C.encoding_t(@enc)[:scheme]

      # Adds to the block `block` the operation that reads in the direction:
      # `forward`, or `backward` (in a lookbehind).
      #
      #: (usize block, IR::op forward, IR::op backward) -> void
      def add_read(block, forward, backward)
        @ir.add_op(block, @dir == :forward ? forward : backward)
      end

      # Reads the bytes `bytes`, a set of characters, any character, or the
      # case folding `codes` of the node at `i`, in the direction.
      #
      #: (String bytes) -> void
      def read_str(bytes)
        str = @ir.str(bytes)
        add_read(@block, IR::Str.new(str), IR::StrBack.new(str))
      end

      #: (Array[code_range] ranges) -> void
      def read_set(ranges)
        set = @ir.set(ranges)
        add_read(@block, IR::CharSet.new(set), IR::CharSetBack.new(set))
      end

      #: (usize block) -> void
      def read_any(block) = add_read(block, IR::Any.new, IR::AnyBack.new)

      #: (Array[u32] codes, usize i) -> void
      def read_fold_str(codes, i)
        fold_str = @ir.fold_str(codes)
        fold = fold_of(i)
        add_read(@block, IR::StrFold.new(fold_str, fold), IR::StrFoldBack.new(fold_str, fold))
      end

      # `\N{...}` out of a class: the bytes of its characters.
      #
      #: (usize i) -> String
      def char_name_bytes(i)
        node = @tree.nodes[i]
        expr = @tree.exprs[node.expr]
        _, codes = @names.char_name(expr.name, expr.name_offset, expr.name_length, node.charset_mode,
                                    node.string_escapes)
        encode_all(codes)
      end

      # A set without `(*class_sets)` reads one character, then the sequences
      # of characters it also reads, the shorter first (the empty string
      # first): under `i`, those of the case foldings, and the strings of a
      # class under `(*string_escapes)`. It is not atomic.
      #
      # A set under `(*class_sets)` reads a sequence of characters of the set,
      # the longer first, then a character, then the empty string. It is not
      # atomic.
      #
      #: (usize i) -> void
      def build_char_set(i)
        node = @tree.nodes[i]
        if node.class_sets
          read_sequences(i, @class_set_singles[i], @class_set_sequences[i], false)
        elsif node.ignore_case
          ranges, sequences = @char_sets.ignore_case(@tree, i)
          read_sequences(i, ranges, sequences, true)
        else
          ranges = @char_sets.of_node(@tree, i)
          read_sequences(i, ranges, @char_sets.strings(@tree, i), true)
        end
      end

      # Reads one of the characters `ranges`, or one of `sequences` (in their
      # order, the empty string among them): with `shorter_first`, the
      # character first, then the shorter sequences first, the empty string
      # first of them; otherwise the longer sequences first, then the
      # character, then the empty string. Without `i`, the sequences are read
      # as they are, by a trie; under `i`, by their case foldings.
      #
      #: (usize i, Array[code_range] ranges, Array[Array[u32]] sequences, bool shorter_first) -> void
      def read_sequences(i, ranges, sequences, shorter_first)
        if sequences.empty?
          read_set(ranges)
          return
        end

        nonempty = [] #: Array[Array[u32]]
        sequences.each { nonempty << it unless it.empty? }
        others = [] #: Array[task]
        if @tree.nodes[i].ignore_case
          nonempty.each { add_folded_ways(others, i, it) }
        else
          add_trie_ways(others, new_trie(nonempty), shorter_first)
        end
        ways = [] #: Array[task]
        others.each { ways << it } unless shorter_first
        ways << ReadSet.new(ranges) unless ranges.empty?
        ways << ReadNothing.new if nonempty.size < sequences.size
        others.each { ways << it } if shorter_first
        if ways.empty?
          read_set([])
        else
          push_ways(ways)
        end
      end

      # The ways to read two characters or more whose case foldings, joined,
      # are `folded`, under `i` of the node at `i`: by the first character
      # read (the last one, backward), whose case folding is a part of it,
      # and the rest.
      #
      #: (Array[task] ways, usize i, Array[u32] folded) -> void
      def add_folded_ways(ways, i, folded)
        node = @tree.nodes[i]
        n = 1 #: usize
        while n < folded.size
          first = @dir == :forward ? folded[0, n] : folded[folded.size - n, n]
          rest = @dir == :forward ? folded[n, folded.size - n] : folded[0, folded.size - n]
          chars = @folds.folding_to(first, node.case_fold, node.charset_mode)
          unless chars.empty?
            ranges = [] #: Array[code_range]
            chars.each { ranges << [it, it] } # rubocop:disable Style/MapIntoArray
            ways << ReadFolded.new(CodeRanges.normalize(ranges), rest, i)
          end
          n += 1
        end
      end

      # The sequences (arrays of codes) as a trie of what is read: their
      # bytes forward; their characters backward, from the last. Its root.
      #
      #: (Array[Array[u32]] sequences) -> usize
      def new_trie(sequences)
        root = add_trie_node('')
        sequences.each do |codes|
          node = root
          k = 0 #: usize
          while k < codes.size
            char = encode(@dir == :forward ? codes[k] : codes[codes.size - 1 - k])
            if @dir == :forward
              char.bytesize.times do |b|
                unit = [char.getbyte(b)] #: Array[u8]
                node = trie_child(node, unit.pack('C*'))
              end
            else
              node = trie_child(node, char)
            end
            k += 1
          end
          @trie_terminals[node] = true
        end
        root
      end

      # The child of the node `node` of a trie that reads `unit`, added if it
      # has none.
      #
      #: (usize node, String unit) -> usize
      def trie_child(node, unit)
        key = [node, unit] #: trie_edge
        @trie_indices[key] ||= add_trie_child(node, unit)
      end

      #: (usize node, String unit) -> usize
      def add_trie_child(node, unit)
        child = add_trie_node(unit)
        @trie_children[node] << child
        child
      end

      #: (String unit) -> usize
      def add_trie_node(unit)
        @trie_units << unit
        @trie_children << []
        @trie_terminals << false
        @trie_units.size - 1
      end

      # The ways on from the node `node` of a trie: each reads the units to
      # the next node where the trie branches or a sequence ends, then goes
      # on from it, and the sequence that ends there last (the longer first),
      # or first with `shorter_first`. The ways from a node read different
      # units, so at most one of them can match.
      #
      #: (Array[task] ways, usize node, bool shorter_first) -> void
      def add_trie_ways(ways, node, shorter_first)
        @trie_children[node].each do |first|
          path = [first] #: Array[usize]
          child = first
          while @trie_children[child].size == 1 && !@trie_terminals[child]
            child = @trie_children[child].first
            path << child
          end
          bytes = [] #: Array[u8]
          path.size.times do |k|
            unit = @trie_units[path[@dir == :forward ? k : path.size - 1 - k]]
            unit.bytesize.times { bytes << unit.getbyte(it) }
          end
          ways << ReadTrie.new(child, bytes.pack('C*'), shorter_first)
        end
      end

      #: (usize trie, String bytes, bool shorter_first) -> void
      def read_trie(trie, bytes, shorter_first)
        read_str(bytes)
        ways = [] #: Array[task]
        terminal = @trie_terminals[trie]
        ways << ReadNothing.new if terminal && shorter_first
        add_trie_ways(ways, trie, shorter_first)
        ways << ReadNothing.new if terminal && !shorter_first
        push_ways(ways)
      end

      # `\R`: CR LF, or one of the newlines; atomic (CR LF is not given back).
      #
      #: () -> void
      def build_newline
        crlf = encode_all([0x0D, 0x0A])
        codes = [0x0A, 0x0B, 0x0C, 0x0D] #: Array[u32]
        if C.scheme_info(scheme)[:flags].anybits?(C::SCHEME_FLAG_UNICODE_CODES)
          codes << 0x85
          codes << 0x2028
          codes << 0x2029
        end
        ranges = [] #: Array[code_range]
        codes.each { ranges << [it, it] } # rubocop:disable Style/MapIntoArray
        newlines = CodeRanges.normalize(ranges)
        begin_atomic
        push_ways([ReadStr.new(crlf), ReadSet.new(newlines)])
      end

      # ----------------------------------------------------------------------
      # Assertions
      # ----------------------------------------------------------------------

      #: (usize i) -> void
      def build_assertion(i)
        node = @tree.nodes[i]
        case node.assertion_type
        when C::ASSERTION_TYPE_BEGIN_OF_LINE then @ir.add_op(@block, IR::Assert.new(:begin_line))
        when C::ASSERTION_TYPE_END_OF_LINE then @ir.add_op(@block, IR::Assert.new(:end_line))
        when C::ASSERTION_TYPE_BEGIN_OF_STRING then @ir.add_op(@block, IR::Assert.new(:begin_string))
        when C::ASSERTION_TYPE_END_OF_STRING_STRICT then @ir.add_op(@block, IR::Assert.new(:end_string))
        when C::ASSERTION_TYPE_END_OF_STRING_LOOSE then @ir.add_op(@block, IR::Assert.new(:end_string_loose))
        when C::ASSERTION_TYPE_BEGIN_OF_MATCHING then @ir.add_op(@block, IR::Assert.new(:begin_matching))
        when C::ASSERTION_TYPE_WORD_BOUNDARY, C::ASSERTION_TYPE_NON_WORD_BOUNDARY
          word = @ir.set(@char_sets.word(node.charset_mode, node.is_ascii_only))
          op = node.assertion_type == C::ASSERTION_TYPE_WORD_BOUNDARY ? IR::WordBoundary.new(word) : IR::NotWordBoundary.new(word) #: IR::op
          @ir.add_op(@block, op)
        when C::ASSERTION_TYPE_GRAPHEME_BOUNDARY then @ir.add_op(@block, IR::GraphemeBoundary.new(mode_of(i)))
        when C::ASSERTION_TYPE_NON_GRAPHEME_BOUNDARY then @ir.add_op(@block, IR::NotGraphemeBoundary.new(mode_of(i)))
        when C::ASSERTION_TYPE_POSITIVE_LOOKAHEAD then build_lookaround(i, :forward, true)
        when C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD then build_lookaround(i, :forward, false)
        when C::ASSERTION_TYPE_POSITIVE_LOOKBEHIND then build_lookaround(i, :backward, true)
        when C::ASSERTION_TYPE_NEGATIVE_LOOKBEHIND then build_lookaround(i, :backward, false)
        end
      end

      # A lookaround is atomic: it takes the first way its contents match. A
      # positive one keeps the captures made in it, and goes back to the
      # position; after a negative one, nothing is changed.
      #
      #: (usize i, direction dir, bool positive) -> void
      def build_lookaround(i, dir, positive)
        if @optimize
          table = @rewrites.byte_peek(i)
          unless table.nil?
            @ir.add_op(@block, IR::Peek.new(@ir.str(table)))
            return
          end
        end

        index = @ir.new_look(positive, child?(i) && @tree.sets_groups?(i + 1), dir == :backward)
        if positive
          @ir.add_op(@block, IR::LookBegin.new(index))
          parent = enter_region(IR::LookaroundRegion.new(index), @block)
          @tasks << AddOp.new(IR::LookEnd.new(index))
          @tasks << LeaveRegion.new(parent)
        else
          body = @ir.new_block
          after = @ir.new_block
          @ir.terminate(@block, IR::NegLook.new(index, body, after))
          parent = enter_region(IR::LookaroundRegion.new(index), @block)
          @block = body
          @tasks << GoOn.new(after)
          @tasks << LeaveRegion.new(parent)
          @tasks << Terminate.new(IR::NegLookEnd.new(index))
        end
        @tasks << RestoreDir.new(@dir)
        @dir = dir
        build_child(i)
      end

      # ----------------------------------------------------------------------
      # Structures
      # ----------------------------------------------------------------------

      #: (usize i) -> void
      def build_concat(i)
        children = children_of(i)
        children.size.times do |k|
          @tasks << Build.new(children[@dir == :forward ? children.size - 1 - k : k])
        end
      end

      # With the optimizations, the branches next to each other that read one
      # character each are one branch that reads a character of their sets:
      # those that read the character end at the same position, and set no
      # group, so the later ones fail where the first one failed. The union
      # is of the ranges of all the branches at once: one by one, each would
      # copy those before it.
      #
      #: (usize i) -> void
      def build_alt(i)
        children = children_of(i)
        ways = [] #: Array[task]
        k = 0 #: usize
        while k < children.size
          set = @optimize ? @rewrites.one_char_set(children[k]) : nil #: Array[code_range]?
          run_end = k + 1
          union = [] #: Array[code_range]
          unless set.nil?
            set.each { union << it }
            while run_end < children.size
              next_set = @rewrites.one_char_set(children[run_end])
              break if next_set.nil?

              next_set.each { union << it }
              run_end += 1
            end
          end
          ways << (run_end == k + 1 ? Build.new(children[k]) : ReadSet.new(CodeRanges.normalize(union)))
          k = run_end
        end
        push_ways(ways)
      end

      # The ways (tasks) in the order of the priority: one, or the branches of
      # a choice, joined after them.
      #
      #: (Array[task] ways) -> void
      def push_ways(ways)
        if ways.size == 1
          @tasks << ways.first
          return
        end

        join = @ir.new_block
        entries = [] #: Array[usize]
        @tasks << EndChoice.new(@block, entries, join)
        ways.size.times do |k|
          @tasks << Terminate.new(IR::Goto.new(join))
          @tasks << ways[ways.size - 1 - k]
          @tasks << BeginBranch.new(entries)
        end
      end

      # Begins an atomic group at the block, which the tasks pushed after it
      # build the contents of.
      #
      #: () -> void
      def begin_atomic
        index = @ir.new_atomic
        @ir.add_op(@block, IR::AtomicBegin.new(index))
        parent = enter_region(IR::AtomicRegion.new(index), @block)
        @tasks << AddOp.new(IR::AtomicEnd.new(index))
        @tasks << LeaveRegion.new(parent)
      end

      # `(?~X)` reads the ranges from the position (to the position, read
      # backward) that contain no match of X, from the longest. A range
      # contains one if X, read from a position in it, ends in it: the ranges
      # that contain none end before the nearest end of a match of X from the
      # position or after it, the end of the shortest match of `.*?X` (`.`
      # reads any character) over all the ways it may match. The shortest
      # match fails at each end of `.*?X` after it records the end (so the
      # captures made in X do not stay), and the matching goes on after it
      # with the ranges: a greedy loop of a character that stays before the
      # nearest end (none if it is the position).
      #
      #: (usize i) -> void
      def build_absence(i)
        index = @ir.new_shortest_match
        head = @ir.new_block
        after = @ir.new_block
        @ir.terminate(@block, IR::ShortestMatch.new(index, head, after))
        parent = enter_region(IR::ShortestMatchRegion.new(index), @block)
        x = @ir.new_block
        step = @ir.new_block
        @ir.shortest_match_contents << [x, @dir == :backward]
        @ir.add_op(head, IR::ShortestMatchFrom.new(index))
        @ir.terminate(head, IR::Split.new([x, step]))
        read_any(step)
        @ir.terminate(step, IR::Goto.new(head))
        @block = x
        @tasks << AfterAbsence.new(index, after)
        @tasks << LeaveRegion.new(parent)
        @tasks << Terminate.new(IR::ShortestMatchEnd.new(index))
        build_child(i)
      end

      # The greedy loop of a character of the ranges of an absence operator
      # from the block `block`, each of whose iterations ends before the end
      # of the shortest match `shortest_match` (the data of the region of the
      # loop).
      #
      #: (usize shortest_match, usize block) -> void
      def absence_ranges(shortest_match, block)
        @ir.add_op(block, IR::BeforeShortestMatch.new(shortest_match))
        head = @ir.new_block
        @ir.terminate(block, IR::Goto.new(head))
        body = @ir.new_block
        exit_block = @ir.new_block
        parent = enter_region(IR::LoopRegion.new(shortest_match), head)
        read_any(body)
        @ir.add_op(body, IR::BeforeShortestMatch.new(shortest_match))
        @ir.terminate(body, IR::Goto.new(head))
        leave_region(parent)
        @ir.terminate(head, IR::Split.new([body, exit_block]))
        @block = exit_block
      end

      #: (usize i) -> void
      def build_capture(i)
        num = @tree.nodes[i].capture_num
        if num.positive?
          @ir.add_op(@block, IR::CaptureBegin.new(num))
          parent = enter_region(IR::CaptureRegion.new(num), @block)
          @tasks << AddOp.new(@dir == :forward ? IR::CaptureEnd.new(num) : IR::CaptureEndBack.new(num))
          @tasks << LeaveRegion.new(parent)
        end
        build_child(i)
      end

      # ----------------------------------------------------------------------
      # References
      # ----------------------------------------------------------------------

      # A back reference reads the string of a group it refers to: of the
      # groups of the name, the first that is set and whose string it can
      # read, from the largest number. It does not come back to try the
      # others when what follows fails.
      #
      # With a level, the groups are those set at the depth of the calls of
      # the level from the current one.
      #
      #: (usize i) -> void
      def build_back_ref(i)
        node = @tree.nodes[i]
        groups = @ir.group_list(descending(node.capture_nums))
        if node.has_depth
          level = level_of(i)
          if node.ignore_case
            fold = fold_of(i)
            add_read(@block, IR::BackRefLevelFold.new(groups, fold, level), IR::BackRefLevelFoldBack.new(groups, fold, level))
          else
            add_read(@block, IR::BackRefLevel.new(groups, level), IR::BackRefLevelBack.new(groups, level))
          end
        elsif node.ignore_case
          fold = fold_of(i)
          add_read(@block, IR::BackRefFold.new(groups, fold), IR::BackRefFoldBack.new(groups, fold))
        else
          add_read(@block, IR::BackRef.new(groups), IR::BackRefBack.new(groups))
        end
      end

      # The numbers from the largest.
      #
      #: (Array[u32] nums) -> Array[u32]
      def descending(nums)
        sorted = nums.sort
        result = [] #: Array[u32]
        sorted.size.times { result << sorted[sorted.size - 1 - it] }
        result
      end

      # The level of the reference at `i`, as an operand (in two's
      # complement).
      #
      #: (usize i) -> u32
      def level_of(i)
        depth = @tree.nodes[i].depth
        depth.negative? ? depth + 0x1_0000_0000 : depth
      end

      # `(?(cond)yes|no)`: `yes` if a group of the reference is set (at the
      # depth of the level, if any).
      #
      #: (usize i) -> void
      def build_conditional(i)
        node = @tree.nodes[i]
        yes = @ir.new_block
        check = @block
        descending(node.capture_nums).each do |num|
          following = @ir.new_block
          test = node.has_depth ? IR::IfSetLevel.new(num, level_of(i), yes, following) : IR::IfSet.new(num, yes, following) #: IR::term
          @ir.terminate(check, test)
          check = following
        end
        join = @ir.new_block
        branches = children_of(i)
        @block = yes
        @tasks << GoOn.new(join)
        @tasks << Terminate.new(IR::Goto.new(join))
        @tasks << Build.new(branches[1]) if branches.size > 1
        @tasks << GoOn.new(check)
        @tasks << Terminate.new(IR::Goto.new(join))
        @tasks << Build.new(branches.first) unless branches.empty?
      end

      # A call reads the group (or the whole pattern for `\g<0>`) one depth
      # deeper, in the direction: in place if it is expanded (see
      # `InlinedCalls`), otherwise by the subroutine of the group in the
      # direction, built once.
      #
      # A subroutine reads a group in it that a call not expanded calls by a
      # call of the subroutine of that group, not in place, unless the group
      # has at most `MAX_NESTED_GROUP_NODES` nodes: the nodes of a larger
      # group are not in the subroutines of the groups around it again, so
      # that the subroutines grow with the pattern, and not with the sizes of
      # the groups one in another (a node is in the subroutines of at most
      # `MAX_NESTED_GROUP_NODES + 1` of the groups around it, in a
      # direction). The matching is the same one depth deeper, but in a
      # pattern that reads the groups at a level (see `find_called_groups`).
      # Out of the subroutines, the groups are read in place, also in the
      # calls expanded there: the matching at the top level calls only the
      # subroutines of the calls not expanded.
      #
      #: (usize i) -> void
      def build_call(i)
        num = @tree.nodes[i].capture_num
        if @inlined[i]
          build_capture(@tree.groups[num])
          return
        end

        call_subroutine(num)
      end

      # Whether the group at `i` is read by a call of its subroutine (see
      # `build_call`).
      #
      #: (usize i) -> bool
      def nested_call?(i)
        num = @tree.nodes[i].capture_num
        @in_subroutine && num.positive? && @called[num] && subtree_size(i) > MAX_NESTED_GROUP_NODES
      end

      # Calls the subroutine of the group `num` in the direction.
      #
      #: (u32 num) -> void
      def call_subroutine(num)
        key = [num, @dir] #: subroutine
        index = @subroutine_indices[key] ||= add_subroutine(key)
        after = @ir.new_block
        @ir.terminate(@block, IR::Call.new(@subroutine_entries[index], after))
        @block = after
      end

      #: (subroutine key) -> usize
      def add_subroutine(key)
        @subroutines << key
        @subroutine_entries << @ir.new_block
        @subroutines.size - 1
      end

      # The subroutines of the calls, those that their calls need included:
      # each reads its group (or the whole pattern), but the larger groups in
      # it that the calls not expanded call, which it calls (see
      # `build_call`), adding their subroutines.
      #
      #: () -> void
      def build_subroutines
        @in_subroutine = true
        k = 0 #: usize
        while k < @subroutines.size
          num, dir = @subroutines[k]
          entry = @subroutine_entries[k]
          leave_region(nil)
          enter_region(IR::SubroutineRegion.new(num, dir == :backward), entry)
          @dir = dir
          @block = entry
          @tasks << Terminate.new(IR::Return.new)
          # Its group in place (the whole pattern may be one).
          root = call_target(num)
          if @tree.nodes[root].type == C::NODE_TYPE_CAPTURE
            build_capture(root)
          else
            @tasks << Build.new(root)
          end
          run
          @dir = :forward
          leave_region(nil)
          k += 1
        end
        @in_subroutine = false
      end

      # ----------------------------------------------------------------------
      # Repetitions
      # ----------------------------------------------------------------------

      # A greedy or a reluctant repetition, or a possessive one (atomic, as
      # the greedy one). With the optimizations, a repetition of a repetition
      # may be one (see `TreeRewrites#reduce_nested`), and the mandatory
      # iterations of small contents that cannot match the empty string are
      # read before the loop, so that a position where the first one fails
      # takes nothing more.
      #
      #: (usize i) -> void
      def build_quantifier(i)
        index = i
        min = @tree.nodes[i].lower_bound
        index, min = @rewrites.reduce_nested(i) if @optimize
        node = @tree.nodes[index]
        max = node.upper_bound
        greedy = node.quantifier_type != C::QUANTIFIER_TYPE_RELUCTANT
        begin_atomic if node.quantifier_type == C::QUANTIFIER_TYPE_POSSESSIVE
        child = index + 1
        if @optimize && !@nullable.nullable?(child) && min.positive? && min * subtree_size(child) <= UNROLL_LIMIT
          @tasks << RepeatRest.new(index, 0, max.nil? ? nil : max - min, greedy, true)
          min.times { @tasks << Build.new(child) }
        else
          repeat_rest(index, min, max, greedy, false)
        end
      end

      # The repetition at `node` from `min` to `max` (see `RepeatRest`).
      #
      #: (usize node, u32 min, u32? max, bool greedy, bool unrolled) -> void
      def repeat_rest(node, min, max, greedy, unrolled)
        return if unrolled && !max.nil? && max.zero?

        # An iteration that cannot match the empty string cannot end where it
        # began: the repetition does not check its iterations for emptiness.
        child = node + 1
        checks_empty = @nullable.nullable?(child)
        # Without an upper bound, the rest is a loop that counts nothing. The
        # optional iterations of small contents up to an upper bound are
        # choices one in another: `x{0,2}` is `(?:x(?:x)?)?`. One optional
        # iteration is so whether its contents may match the empty string or
        # not, as it ends the repetition either way.
        if @optimize && !checks_empty && min.zero? && max.nil?
          uncounted_loop(child, greedy)
        elsif @optimize && min.zero? && !max.nil? && (max == 1 || (!checks_empty && max * subtree_size(child) <= UNROLL_LIMIT))
          optionals(child, greedy, max)
        else
          counted_repeat(child, min, max, greedy, checks_empty)
        end
      end

      # The number of the nodes of the tree at `i`.
      #
      #: (usize i) -> usize
      def subtree_size(i) = @tree.nodes[i].subtree_end - i

      #: (usize child, u32 min, u32? max, bool greedy, bool checks_empty) -> void
      def counted_repeat(child, min, max, greedy, checks_empty)
        index = @ir.new_repeat(min, max, checks_empty, @tree.sets_groups?(child))
        # A repetition from 0 without an upper bound that does not check its
        # iterations has nothing to begin.
        @ir.add_op(@block, IR::RepeatInit.new(index)) if checks_empty || !min.zero? || !max.nil?
        head = @ir.new_block
        @ir.terminate(@block, IR::Goto.new(head))
        body = @ir.new_block
        exit_block = @ir.new_block
        parent = enter_region(IR::RepeatRegion.new(index), head)
        @block = body
        @tasks << GoOn.new(exit_block)
        @tasks << TerminateAt.new(head, IR::Repeat.new(index, greedy, body, exit_block))
        @tasks << LeaveRegion.new(parent)
        @tasks << Terminate.new(IR::RepeatEnd.new(index, head, exit_block))
        @tasks << Build.new(child)
      end

      # A repetition from 0 without an upper bound whose contents cannot match
      # the empty string: the head is a choice between an iteration, which
      # goes back to it, and the exit (the exit first if it is reluctant).
      #
      #: (usize child, bool greedy) -> void
      def uncounted_loop(child, greedy)
        head = @ir.new_block
        @ir.terminate(@block, IR::Goto.new(head))
        body = @ir.new_block
        exit_block = @ir.new_block
        parent = enter_region(IR::LoopRegion.new(nil), head)
        @block = body
        @tasks << GoOn.new(exit_block)
        @tasks << TerminateAt.new(head, IR::Split.new(greedy ? [body, exit_block] : [exit_block, body]))
        @tasks << LeaveRegion.new(parent)
        @tasks << Terminate.new(IR::Goto.new(head))
        @tasks << Build.new(child)
      end

      # Up to `max` optional iterations: each is a choice between it (with
      # the next ones) and the exit.
      #
      #: (usize child, bool greedy, u32 max) -> void
      def optionals(child, greedy, max)
        exit_block = @ir.new_block
        @tasks << GoOn.new(exit_block)
        @tasks << Terminate.new(IR::Goto.new(exit_block))
        max.times do
          @tasks << Build.new(child)
          @tasks << OptionalIteration.new(exit_block, greedy)
        end
      end

      # Enters a region of the kind `kind` that begins at the block `entry`,
      # and returns the region it is in.
      #
      #: (IR::region_kind kind, usize entry) -> usize?
      def enter_region(kind, entry)
        parent = @region
        region = @ir.new_region(kind, parent, entry)
        @region = region
        @ir.current_region = region
        parent
      end

      #: (usize? parent) -> void
      def leave_region(parent)
        @region = parent
        @ir.current_region = parent
      end
    end
  end
end
