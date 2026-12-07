# frozen_string_literal: true

module Naraku
  class Compiler
    # Makes the IR of a tree for an encoding.
    #
    # The build takes the tasks on a stack (`@tasks`) in turn, so that the
    # depth of the tree takes no depth of calls. After the tasks of a node,
    # `@block` is the block where the matching goes on after the node.
    #
    # In a lookbehind, `@dir` is `:backward`: a node reads the string that
    # ends at the current position, and a concatenation reads its last part
    # first.
    class Builder # :nodoc: # rubocop:disable Metrics/ClassLength
      # @rbs!
      #   %a{fields: group dir}
      #   type subroutine = [u32, direction]
      #
      #   %a{fields: node unit}
      #   type trie_edge = [usize, String]

      Build = Data.define(
        :node #: usize
      )

      ReadSet = Data.define(
        :ranges #: Array[C::range]
      )

      ReadStr = Data.define(
        :bytes #: String
      )

      # Reads the empty string (one of the sequences of a set).
      ReadNothing = Data.define

      # Under `i`, reads a character of the set `ranges`, then the case
      # folding `rest`, by the case folding of the node at `node`.
      ReadFolded = Data.define(
        :ranges, #: Array[C::range]
        :rest, #: Array[u32]
        :node #: usize
      )

      # Reads the bytes `bytes` to the node `trie` of a trie, then one of the
      # ways on from it.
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

      AddOp = Data.define(
        :op #: IR::op
      )

      Terminate = Data.define(
        :term #: IR::term
      )

      TerminateAt = Data.define(
        :block, #: usize
        :term #: IR::term
      )

      GoOn = Data.define(
        :block #: usize
      )

      LeaveRegion = Data.define(
        :parent #: usize?
      )

      RestoreDir = Data.define(
        :dir #: direction
      )

      # The rest of a repetition, after the mandatory iterations read before
      # it if `unrolled`.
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
      #   type task = Build | ReadSet | ReadStr | ReadNothing | ReadFolded | ReadTrie | BeginBranch | EndChoice | AddOp
      #             | Terminate | TerminateAt | GoOn | LeaveRegion | RestoreDir | RepeatRest | OptionalIteration
      #             | AfterAbsence

      # The most nodes of the contents of a repetition, times its lower bound,
      # whose mandatory iterations are read before its loop; times its upper
      # bound, whose optional iterations are choices one in another.
      UNROLL_LIMIT = 16 #: usize

      # The most nodes of a group in a subroutine that a call not expanded
      # calls, which the subroutine reads in place; a larger one is a call of
      # its own subroutine. A call takes a frame on the stack, which costs more
      # than the matching of a small group.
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
      # @rbs @class_set_singles: Array[Array[C::range]]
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
        @called = Array.new(tree.groups.size, false)
        @in_subroutine = false
        @class_set_singles = Array.new(tree.nodes.size, [])
        @class_set_sequences = Array.new(tree.nodes.size, [])
        @ir = IR.new
        @region = nil
        @dir = :forward
        @block = 0
        @tasks = []
        @subroutines = []
        @subroutine_entries = []
        @subroutine_indices = {}
        # The nodes of the tries of the sequences of the sets.
        @trie_units = []
        @trie_children = []
        @trie_terminals = []
        @trie_indices = {}
      end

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

      #: (u32 num) -> usize
      def call_target(num) = num.zero? ? 0 : @tree.groups[num]

      # `\K` in a lookaround, or in a group that a call in a lookaround
      # reaches, is an error of the pattern, so that the beginning of a match
      # does not move after its end, or before where the search began.
      #
      #: () -> void
      def check_keeps
        lookaround_end = 0 #: usize
        @tree.nodes.each_with_index do |node, i|
          if i < lookaround_end
            raise PatternError.new(C::ERR_KEEP_IN_LOOKAROUND, node.span_offset, node.span_length) if reaches_keep?(node)
          elsif node.type == C::NODE_TYPE_ASSERTION && lookaround?(node.assertion_type)
            lookaround_end = node.subtree_end
          end
        end
      end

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

      #: (usize? call) -> void
      def check_recursion(call)
        return if call.nil?

        node = @tree.nodes[call]
        raise PatternError.new(C::ERR_RECURSION_AT_SAME_POSITION, node.span_offset, node.span_length)
      end

      # None in a pattern that reads the groups at a level, where a group
      # nested in a subroutine is read in place, as a call of its subroutine
      # would read it one depth deeper.
      #
      #: () -> void
      def find_called_groups
        return if @tree.reads_levels?

        @tree.nodes.each_with_index { |node, i| @called[node.capture_num] = true if node.type == C::NODE_TYPE_CALL && !@inlined[i] }
      end

      # The names and the ranges are checked before the build, in the order of
      # the pattern (a lookbehind is built from its end), so that an error is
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

      #: () -> void
      def run
        step(@tasks.pop) until @tasks.empty?
        @tasks.clear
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

      #: (usize i) -> void
      def build_child(i)
        @tasks << Build.new(i + 1) if child?(i)
      end

      #: (usize i) -> bool
      def child?(i) = @tree.nodes[i].subtree_end > i + 1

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

      # Under `i`, a literal reads the characters whose case foldings, joined,
      # are its case folding. The codes that only their characters fold to are
      # read as their bytes.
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
        parts = [] #: Array[Array[u32]]
        folded.each do |code|
          if parts.empty? || folded_from_others?(parts.last.first, node) != folded_from_others?(code, node)
            parts << [code]
          else
            parts.last << code
          end
        end
        parts.size.times do |k|
          part = @dir == :forward ? parts[k] : parts[parts.size - 1 - k]
          if folded_from_others?(part.first, node)
            read_fold_str(part, i)
          else
            read_str(encode_all(part))
          end
        end
      end

      #: (u32 code, Tree::Node node) -> bool
      def folded_from_others?(code, node) = @folds.folded_from_others?(code, node.case_fold, node.charset_mode)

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

      #: (Array[u32] codes) -> String
      def encode_all(codes)
        bytes = [] #: Array[u8]
        codes.each do |code|
          char = encode(code)
          char.bytesize.times { bytes << char.getbyte(it) }
        end
        bytes.pack('C*')
      end

      #: (usize i) -> usize
      def fold_of(i)
        node = @tree.nodes[i]
        @ir.fold([node.charset_mode, node.case_fold[:kind], node.case_fold[:locale]])
      end

      #: (usize i) -> C::charset_mode_t
      def mode_of(i) = @tree.nodes[i].charset_mode

      #: () -> C::scheme_t
      def scheme = C.encoding_t(@enc)[:scheme]

      #: (usize block, IR::op forward, IR::op backward) -> void
      def add_read(block, forward, backward)
        @ir.add_op(block, @dir == :forward ? forward : backward)
      end

      #: (String bytes) -> void
      def read_str(bytes)
        str = @ir.str(bytes)
        add_read(@block, IR::Str.new(str), IR::StrBack.new(str))
      end

      #: (Array[C::range] ranges) -> void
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
      # first). A set under `(*class_sets)` reads a sequence of characters of
      # the set, the longer first, then a character, then the empty string.
      # Neither is atomic.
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

      # Without `i`, the sequences are read as they are, by a trie; under `i`,
      # by their case foldings.
      #
      #: (usize i, Array[C::range] ranges, Array[Array[u32]] sequences, bool shorter_first) -> void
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
      # are `folded`: by the first character read, whose case folding is a
      # part of it, and the rest.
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
            ranges = [] #: Array[C::range]
            chars.each { ranges << (it..it) } # rubocop:disable Style/MapIntoArray
            ways << ReadFolded.new(CodeRanges.normalize(ranges), rest, i)
          end
          n += 1
        end
      end

      # The sequences as a trie of what is read: their bytes forward; their
      # characters backward, from the last.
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

      # Each way reads the units to the next node where the trie branches or a
      # sequence ends. The ways from a node read different units, so at most
      # one of them can match.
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

      # `\R` is atomic: CR LF is not given back.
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
        ranges = [] #: Array[C::range]
        codes.each { ranges << (it..it) } # rubocop:disable Style/MapIntoArray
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

      # A lookaround is atomic. A positive one keeps the captures made in it.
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
      # they end at the same position, and set no group, so the later ones fail
      # where the first one failed.
      #
      #: (usize i) -> void
      def build_alt(i)
        children = children_of(i)
        ways = [] #: Array[task]
        k = 0 #: usize
        while k < children.size
          set = @optimize ? @rewrites.one_char_set(children[k]) : nil #: Array[C::range]?
          run_end = k + 1
          union = [] #: Array[C::range]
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

      #: () -> void
      def begin_atomic
        index = @ir.new_atomic
        @ir.add_op(@block, IR::AtomicBegin.new(index))
        parent = enter_region(IR::AtomicRegion.new(index), @block)
        @tasks << AddOp.new(IR::AtomicEnd.new(index))
        @tasks << LeaveRegion.new(parent)
      end

      # `(?~X)` reads the ranges from the position that contain no match of X,
      # from the longest: those that end before the nearest end of a match of
      # X, the end of the shortest match of `.*?X` (`.` reads any character).
      # The shortest match fails at each end after it records it, so the
      # captures made in X do not stay.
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

      # The greedy loop of a character of the ranges of an absence operator,
      # each of whose iterations ends before the end of the shortest match.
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

      # A back reference reads, of the groups of the name, the first that is
      # set and whose string it can read, from the largest number. It does not
      # come back to try the others when what follows fails.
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

      #: (Array[u32] nums) -> Array[u32]
      def descending(nums)
        sorted = nums.sort
        result = [] #: Array[u32]
        sorted.size.times { result << sorted[sorted.size - 1 - it] }
        result
      end

      # In two's complement.
      #
      #: (usize i) -> u32
      def level_of(i)
        depth = @tree.nodes[i].depth
        depth.negative? ? depth + 0x1_0000_0000 : depth
      end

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

      # A call reads the group one depth deeper: in place if it is expanded,
      # otherwise by the subroutine of the group in the direction, built once.
      #
      # A subroutine reads a group in it that a call not expanded calls by a
      # call of the subroutine of that group, unless the group has at most
      # `MAX_NESTED_GROUP_NODES` nodes, so that the subroutines grow with the
      # pattern, and not with the sizes of the groups one in another.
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

      #: (usize i) -> bool
      def nested_call?(i)
        num = @tree.nodes[i].capture_num
        @in_subroutine && num.positive? && @called[num] && subtree_size(i) > MAX_NESTED_GROUP_NODES
      end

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

      # The subroutines of the calls, with those that they call.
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

      # With the optimizations, the mandatory iterations of small contents
      # that cannot match the empty string are read before the loop, so that a
      # position where the first one fails takes nothing more.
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

      #: (usize node, u32 min, u32? max, bool greedy, bool unrolled) -> void
      def repeat_rest(node, min, max, greedy, unrolled)
        return if unrolled && !max.nil? && max.zero?

        # An iteration that cannot match the empty string cannot end where it
        # began: the repetition does not check its iterations for emptiness.
        child = node + 1
        checks_empty = @nullable.nullable?(child)
        # The optional iterations of small contents up to an upper bound are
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
      # the empty string.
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

      # Returns the region it was in.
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
