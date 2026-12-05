# frozen_string_literal: true

module Naraku
  class Compiler
    # Makes the IR of a tree of the parser (`Naraku::Parser#parse`) for an
    # encoding: the settings of each node applied, the names resolved, and
    # the nodes that read one character made sets of characters.
    #
    # `build(node, block)` adds the node to the block where the matching is,
    # and returns the block where it goes on after the node.
    #
    # The nodes are read in the direction `@dir`: `:forward`, or `:backward`
    # in a lookbehind, where a node reads the string that ends at the current
    # position, and a concatenation reads its last part first.
    class Builder
      include TreeRewrites

      NEWLINE_CODES = [0x0A, 0x0B, 0x0C, 0x0D].freeze
      UNICODE_NEWLINE_CODES = [0x85, 0x2028, 0x2029].freeze

      # The lookarounds: the direction of their contents, and whether they are
      # positive.
      LOOKAROUNDS = {
        positive_lookahead: [:forward, true], negative_lookahead: [:forward, false],
        positive_lookbehind: [:backward, true], negative_lookbehind: [:backward, false]
      }.freeze

      # The most nodes of the contents of a repetition, times its lower bound,
      # whose mandatory iterations are read before its loop; times its upper
      # bound, whose optional iterations are choices one in another.
      UNROLL_LIMIT = 16

      # The nodes that are sets under `(*class_sets)`.
      CLASS_SET_NODES = %i[char_class char_prop].freeze

      # The instructions of the assertions that read no set.
      ASSERTION_OPS = {
        begin_of_line: :begin_line, end_of_line: :end_line, begin_of_string: :begin_string,
        end_of_string_strict: :end_string, end_of_string_loose: :end_string_loose,
        begin_of_matching: :begin_matching
      }.freeze

      def initialize(enc, errors, optimize: true)
        @enc = enc
        @errors = errors
        @optimize = optimize
        @names = Names.new(enc)
        @folds = CaseFolds.new(enc)
        @char_sets = CharSets.new(enc, @names, @folds, errors)
        @ir = IR.new
        @region = nil
        @dir = :forward
        # The subroutines of the calls, by the number of the group (0 for the
        # whole pattern) and the direction: the blocks where they begin, and
        # those not built yet.
        @subroutines = {}
        @unbuilt = []
      end

      def build_pattern(tree, num_captures)
        @root = tree
        @captures = {}
        collect_captures(tree)
        @tree, @node_indices = Tree.of(tree)
        @nullable = Nullable.new(@tree)
        check_keeps(tree)
        check_recursions
        @inlined = @optimize ? InlinedCalls.new(@tree).find : Array.new(@tree.nodes.size, false)
        check_names(tree)
        @class_sets = {}.compare_by_identity
        collect_class_sets(tree)
        @ir.num_captures = num_captures
        entry = @ir.new_block
        @region = @ir.current_region = @ir.new_region(IR::PatternRegion.new, nil, entry)
        last = build(tree, entry)
        @ir.terminate(last, IR::Match.new)
        build_subroutines
        @ir
      rescue PatternError => e
        # An error of the pattern that a part translated to C raises.
        @errors.raise_at(e.code, e.offset, e.length)
      end

      private

      def collect_captures(node)
        return if node.nil?

        @captures[node[:capture_num]] = node if node[:type] == :capture
        %i[child yes_child no_child].each { collect_captures(node[it]) }
        node[:children]&.each { collect_captures(it) }
      end

      # The group (or the whole pattern) that a call reads.
      def call_target(node)
        num = node[:resolved_capture_num]
        num.zero? ? @root : @captures.fetch(num)
      end

      # `\K` in a lookaround, or in a group that a call in a lookaround
      # reaches, is an error of the pattern, so that the beginning of a match
      # does not move after its end, or before where the search began. The
      # parser finds the ones written in a lookaround; the check also finds
      # them, so that it states the whole rule.
      def check_keeps(node, in_lookaround: false)
        return if node.nil?

        case node[:type]
        when :keep
          raise_at(ErrorCode::KEEP_IN_LOOKAROUND, node) if in_lookaround
        when :call
          raise_at(ErrorCode::KEEP_IN_LOOKAROUND, node) if in_lookaround && keep_reachable?(call_target(node), {}.compare_by_identity)
        when :assertion
          in_lookaround ||= LOOKAROUNDS.key?(node[:assertion_type])
        end
        %i[child yes_child no_child].each { check_keeps(node[it], in_lookaround:) }
        node[:children]&.each { check_keeps(it, in_lookaround:) }
      end

      # Whether `\K` is in `node`, or in a group that a call in it reaches.
      def keep_reachable?(node, visited)
        return false if node.nil? || visited.key?(node)

        visited[node] = true
        return true if node[:type] == :keep
        return true if node[:type] == :call && keep_reachable?(call_target(node), visited)

        %i[child yes_child no_child].any? { keep_reachable?(node[it], visited) } ||
          (node[:children] || []).any? { keep_reachable?(it, visited) }
      end

      # A recursion at the same position is an error of the pattern, at its
      # first call (see `RecursionAtSamePosition`).
      def check_recursions
        call = RecursionAtSamePosition.new(@root, @captures, method(:nullable?)).find
        raise_at(ErrorCode::RECURSION_AT_SAME_POSITION, call) if call
      end

      # Whether a node of the tree may match the empty string.
      def nullable?(node) = @nullable.nullable?(@node_indices.fetch(node))

      def raise_at(code, node) = @errors.raise_at(code, node[:span_offset], node[:span_length])

      # The names of the properties and of the characters, and the ranges of
      # the classes, are looked up before the build, in the order of the
      # pattern (a lookbehind is built from its end), so that an error is
      # given at the first.
      def check_names(node)
        return if node.nil?

        mode = node[:charset_mode]
        case node[:type]
        when :char_prop
          @names.prop(node[:name], node[:name_offset], node[:name_length], mode, node[:class_sets], node[:string_escapes])
        when :char_name
          @names.char_name(node[:name], node[:name_offset], node[:name_length], mode, node[:string_escapes])
        when :char_class then check_item_names(node[:expr], mode, node[:class_sets], node[:string_escapes])
        end
        %i[child yes_child no_child].each { check_names(node[it]) }
        node[:children]&.each { check_names(it) }
      end

      def check_item_names(expr, mode, class_sets, string_escapes)
        case expr[:type]
        when :char_prop then @names.prop(expr[:name], expr[:name_offset], expr[:name_length], mode, class_sets, string_escapes)
        when :char_name then @names.char_name(expr[:name], expr[:name_offset], expr[:name_length], mode, string_escapes)
        when :range then @char_sets.range(expr, mode, string_escapes)
        when :complement then check_item_names(expr[:child], mode, class_sets, string_escapes)
        when :string, :union, :intersection, :difference, :symmetric_difference
          expr[:children].each { check_item_names(it, mode, class_sets, string_escapes) }
        end
      end

      # The sets under `(*class_sets)`, made in the order of the pattern, and
      # the complements of the other classes checked (a complement of a set
      # that may have a sequence or a string is an error).
      def collect_class_sets(node)
        return if node.nil?

        @class_sets[node] = class_set(node) if node[:class_sets] && CLASS_SET_NODES.include?(node[:type])
        @char_sets.check_complements(node) unless node[:class_sets]
        %i[child yes_child no_child].each { collect_class_sets(node[it]) }
        node[:children]&.each { collect_class_sets(it) }
      end

      def class_set(node) = ClassSet.of_node(node, @enc, @names, @char_sets, @folds, @errors)

      def build(node, block)
        return block if node.nil?

        case node[:type]
        when :literal then build_literal(node, block)
        when :char_name then build_literal(literal_of(node), block)
        when :char_type then read_set(block, @char_sets.of_node(node))
        when :char_prop, :char_class then build_char_set(node, block)
        when :dot then node[:allows_newline] ? read_any(block) : read(block, IR::AnyButNewline, IR::AnyButNewlineBack)
        when :grapheme_cluster then read(block, IR::GraphemeCluster, IR::GraphemeClusterBack, mode: mode_of(node))
        when :newline then build_newline(block)
        when :assertion then build_assertion(node, block)
        when :quantifier then build_quantifier(node, block)
        when :capture then build_capture(node, block)
        when :group then build(node[:child], block)
        when :atomic then atomic(block) { build(node[:child], it) }
        when :back_ref then build_back_ref(node, block)
        when :call then build_call(node, block)
        when :absence then build_absence(node, block)
        when :keep
          @ir.add_op(block, IR::Keep.new)
          block
        when :conditional then build_conditional(node, block)
        when :concat then build_concat(node[:children], block)
        when :alt then build_alt(node[:children], block)
        else raise NotImplementedError, "node #{node[:type]}"
        end
      end

      # ----------------------------------------------------------------------
      # Characters
      # ----------------------------------------------------------------------

      # A literal reads its characters as they are, or, under `i`, the
      # characters whose case foldings, joined, are the case folding of the
      # literal. The codes of the case folding that only their characters
      # fold to are read as their bytes.
      def build_literal(node, block)
        return read_str(block, node[:buf]) unless node[:is_ignore_case]

        mode = node[:charset_mode]
        case_fold = node[:case_fold]
        folded = codes_of(node[:buf]).flat_map { @folds.fold(it, case_fold, mode) }
        others = @folds.folded_from_others(case_fold, mode)
        parts = folded.chunk_while { |a, b| others.include?(a) == others.include?(b) }.to_a
        parts.reverse! if @dir == :backward
        parts.each do |part|
          if others.include?(part[0])
            read(block, IR::StrFold, IR::StrFoldBack, fold_str: @ir.fold_str(part), fold: fold_of(node))
          else
            read_str(block, part.map { @enc.encode(it) }.join)
          end
        end
        block
      end

      def codes_of(bytes)
        codes = []
        pos = 0
        while pos < bytes.bytesize
          _, len, code = @enc.next_char(bytes.byteslice(pos, bytes.bytesize - pos))
          codes << code
          pos += len
        end
        codes
      end

      # The case folding of the node, for the instructions.
      def fold_of(node) = @ir.fold([mode_of(node), *node[:case_fold].to_ext])

      # The charset mode of the node, as the value of the C API.
      def mode_of(node) = Encoding::MODES.fetch(node[:charset_mode])

      # Reads the bytes `bytes`, a set of characters, or any character, in
      # the direction.
      def read_str(block, bytes) = read(block, IR::Str, IR::StrBack, str: @ir.str(bytes))
      def read_set(block, ranges) = read(block, IR::CharSet, IR::CharSetBack, set: @ir.set(ranges))
      def read_any(block) = read(block, IR::Any, IR::AnyBack)

      # Adds the operation of the fields `fields` that reads in the direction:
      # of the class `forward`, or of `backward` (in a lookbehind).
      def read(block, forward, backward, **fields)
        @ir.add_op(block, (@dir == :forward ? forward : backward).new(**fields))
        block
      end

      # `\N{...}` out of a class: a literal of its characters.
      def literal_of(node)
        _, codes = @names.char_name(node[:name], node[:name_offset], node[:name_length], node[:charset_mode],
                                    node[:string_escapes])
        node.merge(type: :literal, buf: codes.map { @enc.encode(it) }.join.b)
      end

      # A set without `(*class_sets)` reads one character, then the sequences
      # of characters it also reads, the shorter first (the empty string
      # first): under `i`, those of the case foldings, and the strings of a
      # class under `(*string_escapes)`. It is not atomic.
      def build_char_set(node, block)
        return build_class_set(node, block) if node[:class_sets]

        ranges, sequences =
          node[:is_ignore_case] ? @char_sets.ignore_case(node) : [@char_sets.of_node(node), @char_sets.strings(node)]
        return read_set(block, ranges) if sequences.empty?

        read_sequences(node, block, ranges, sequences, shorter_first: true)
      end

      # The ways to read two characters or more whose case foldings, joined,
      # are `folded`: by the first character read (the last one, backward),
      # whose case folding is a part of it, and the rest.
      def sequence_branches(node, folded)
        mode = node[:charset_mode]
        case_fold = node[:case_fold]
        (1...folded.size).filter_map do |n|
          first, rest = @dir == :forward ? [folded[0, n], folded[n..]] : [folded[-n..], folded[0, folded.size - n]]
          chars = @folds.folding_to(first, case_fold, mode)
          next if chars.empty?

          lambda { |b|
            read_set(b, CodeRanges.normalize(chars.map { [it, it] }))
            read(b, IR::StrFold, IR::StrFoldBack, fold_str: @ir.fold_str(rest), fold: fold_of(node))
          }
        end
      end

      # A set under `(*class_sets)` reads a sequence of characters of the set,
      # the longer first, then a character, then the empty string. It is not
      # atomic.
      def build_class_set(node, block)
        set = @class_sets.fetch(node)
        return read_set(block, set.singles) if set.sequences.empty?

        read_sequences(node, block, set.singles, set.sequences, shorter_first: false)
      end

      # Reads one of the characters `ranges`, or one of `sequences` (in their
      # order, the empty string among them): with `shorter_first`, the
      # character first, then the shorter sequences first, the empty string
      # first of them; otherwise the longer sequences first, then the
      # character, then the empty string. Without `i`, the sequences are read
      # as they are, by a trie; under `i`, by their case foldings.
      def read_sequences(node, block, ranges, sequences, shorter_first:)
        nonempty = sequences.reject(&:empty?)
        others = node[:is_ignore_case] ? nonempty.flat_map { sequence_branches(node, it) } : trie_branches(trie(nonempty), shorter_first:)
        set = ranges.empty? ? [] : [->(b) { read_set(b, ranges) }]
        empty = nonempty.size < sequences.size ? [->(b) { b }] : []
        branches = shorter_first ? set + empty + others : others + set + empty
        return read_set(block, CodeRanges::EMPTY) if branches.empty?

        branches.size == 1 ? branches[0].call(block) : alt(block, branches)
      end

      # The sequences (arrays of codes) as a trie of what is read: their
      # bytes forward; their characters backward, from the last.
      def trie(sequences)
        root = { children: {}, terminal: false }
        sequences.each do |codes|
          chars = codes.map { @enc.encode(it).b }
          units = @dir == :forward ? chars.join.bytes : chars.reverse
          node = units.reduce(root) { |n, unit| n[:children][unit] ||= { children: {}, terminal: false } }
          node[:terminal] = true
        end
        root
      end

      # The ways on from a node of a trie: each reads the units to the next
      # node where the trie branches or a sequence ends, then goes on from it,
      # and the sequence that ends there last (the longer first), or first
      # with `shorter_first`. The ways from a node read different units, so
      # at most one of them can match.
      def trie_branches(node, shorter_first: false)
        node[:children].map do |unit, child|
          path = [unit]
          while child[:children].size == 1 && !child[:terminal]
            unit, child = child[:children].first
            path << unit
          end
          bytes = @dir == :forward ? path.pack('C*') : path.reverse.join
          lambda do |b|
            read_str(b, bytes)
            rest = trie_branches(child, shorter_first:)
            rest.insert(shorter_first ? 0 : rest.size, ->(x) { x }) if child[:terminal]
            rest.size == 1 ? rest[0].call(b) : alt(b, rest)
          end
        end
      end

      # `\R`: CR LF, or one of the newlines; atomic (CR LF is not given back).
      def build_newline(block)
        crlf = @enc.encode(0x0D) + @enc.encode(0x0A)
        codes = NEWLINE_CODES + (@enc.unicode? ? UNICODE_NEWLINE_CODES : [])
        newlines = CodeRanges.normalize(codes.map { [it, it] })
        atomic(block) do |b|
          alt(b, [->(x) { read_str(x, crlf) }, ->(x) { read_set(x, newlines) }])
        end
      end

      # ----------------------------------------------------------------------
      # Assertions
      # ----------------------------------------------------------------------

      def build_assertion(node, block)
        type = node[:assertion_type]
        if (dir, positive = LOOKAROUNDS[type])
          build_lookaround(node, block, dir, positive)
        else
          build_position_assertion(node, block, type)
        end
      end

      def build_position_assertion(node, block, type)
        if (kind = ASSERTION_OPS[type])
          @ir.add_op(block, IR::Assert.new(assertion: kind))
        elsif %i[word_boundary non_word_boundary].include?(type)
          word = @ir.set(@char_sets.word(node[:charset_mode], node[:is_ascii_only]))
          @ir.add_op(block, (type == :word_boundary ? IR::WordBoundary : IR::NotWordBoundary).new(set: word))
        elsif %i[grapheme_boundary non_grapheme_boundary].include?(type)
          op = type == :grapheme_boundary ? IR::GraphemeBoundary : IR::NotGraphemeBoundary
          @ir.add_op(block, op.new(mode: mode_of(node)))
        else
          raise NotImplementedError, "assertion #{type}"
        end
        block
      end

      # A lookaround is atomic: it takes the first way its contents match. A
      # positive one keeps the captures made in it, and goes back to the
      # position; after a negative one, nothing is changed.
      def build_lookaround(node, block, dir, positive)
        if (table = byte_peek(node[:child], dir, positive))
          @ir.add_op(block, IR::Peek.new(table: @ir.str(table)))
          return block
        end

        index = @ir.new_look(positive, sets_groups?(node[:child]), dir == :backward)
        if positive
          @ir.add_op(block, IR::LookBegin.new(look: index))
          last = within(IR::LookaroundRegion.new(look: index), block) { reading(dir) { build(node[:child], block) } }
          @ir.add_op(last, IR::LookEnd.new(look: index))
          return last
        end

        body = @ir.new_block
        after = @ir.new_block
        @ir.terminate(block, IR::NegLook.new(look: index, body:, after:))
        within(IR::LookaroundRegion.new(look: index), block) do
          last = reading(dir) { build(node[:child], body) }
          @ir.terminate(last, IR::NegLookEnd.new(look: index))
        end
        after
      end

      def reading(dir)
        outer = @dir
        @dir = dir
        yield
      ensure
        @dir = outer
      end

      # ----------------------------------------------------------------------
      # Structures
      # ----------------------------------------------------------------------

      def build_concat(children, block)
        children = children.reverse if @dir == :backward
        children.reduce(block) { |b, child| build(child, b) }
      end

      # With the optimizations, the branches next to each other that read one
      # character each are one branch that reads a character of their sets:
      # those that read the character end at the same position, and set no
      # group, so the later ones fail where the first one failed.
      def build_alt(children, block)
        runs = @optimize ? children.chunk_while { |a, b| one_char_set(a) && one_char_set(b) } : children.map { [it] }
        branches = runs.map do |run|
          next ->(b) { build(run[0], b) } if run.size == 1

          ranges = run.map { one_char_set(it) }.reduce { |acc, r| CodeRanges.union(acc, r) }
          ->(b) { read_set(b, ranges) }
        end
        branches.size == 1 ? branches[0].call(block) : alt(block, branches)
      end

      # The branches (each a lambda that builds from its block and returns
      # where it goes on) in the order of the priority, joined after them.
      def alt(block, branches)
        join = @ir.new_block
        entries = branches.map do |branch|
          entry = @ir.new_block
          @ir.terminate(branch.call(entry), IR::Goto.new(block: join))
          entry
        end
        @ir.terminate(block, IR::Split.new(blocks: entries))
        join
      end

      def atomic(block)
        index = @ir.new_atomic
        @ir.add_op(block, IR::AtomicBegin.new(atomic: index))
        last = within(IR::AtomicRegion.new(atomic: index), block) { yield block }
        @ir.add_op(last, IR::AtomicEnd.new(atomic: index))
        last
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
      def build_absence(node, block)
        index = @ir.new_shortest_match
        head = @ir.new_block
        after = @ir.new_block
        @ir.terminate(block, IR::ShortestMatch.new(shortest_match: index, body: head, after:))
        within(IR::ShortestMatchRegion.new(shortest_match: index), block) do
          x = @ir.new_block
          step = @ir.new_block
          @ir.shortest_match_contents[index] = [x, @dir == :backward]
          @ir.add_op(head, IR::ShortestMatchFrom.new(shortest_match: index))
          @ir.terminate(head, IR::Split.new(blocks: [x, step]))
          @ir.terminate(read_any(step), IR::Goto.new(block: head))
          @ir.terminate(build(node[:child], x), IR::ShortestMatchEnd.new(shortest_match: index))
        end
        @ir.add_op(after, IR::BeforeShortestMatch.new(shortest_match: index))
        absence_ranges(after, index)
      end

      # The greedy loop of a character of the ranges of an absence operator,
      # each of whose iterations ends before the end of the shortest match
      # `shortest_match` (the data of the region of the loop).
      def absence_ranges(block, shortest_match)
        head = @ir.new_block
        @ir.terminate(block, IR::Goto.new(block: head))
        body = @ir.new_block
        exit = @ir.new_block
        within(IR::LoopRegion.new(shortest_match:), head) do
          read_any(body)
          @ir.add_op(body, IR::BeforeShortestMatch.new(shortest_match:))
          @ir.terminate(body, IR::Goto.new(block: head))
        end
        @ir.terminate(head, IR::Split.new(blocks: [body, exit]))
        exit
      end

      def build_capture(node, block)
        num = node[:capture_num]
        return build(node[:child], block) unless num.positive?

        @ir.add_op(block, IR::CaptureBegin.new(group: num))
        last = within(IR::CaptureRegion.new(group: num), block) { build(node[:child], block) }
        @ir.add_op(last, (@dir == :forward ? IR::CaptureEnd : IR::CaptureEndBack).new(group: num))
        last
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
      def build_back_ref(node, block)
        groups = @ir.group_list(node[:resolved_capture_nums].sort.reverse)
        if node[:has_depth]
          level = level_of(node)
          if node[:is_ignore_case]
            read(block, IR::BackRefLevelFold, IR::BackRefLevelFoldBack, groups:, fold: fold_of(node), level:)
          else
            read(block, IR::BackRefLevel, IR::BackRefLevelBack, groups:, level:)
          end
        elsif node[:is_ignore_case]
          read(block, IR::BackRefFold, IR::BackRefFoldBack, groups:, fold: fold_of(node))
        else
          read(block, IR::BackRef, IR::BackRefBack, groups:)
        end
      end

      # The level of a reference, as an operand (in two's complement).
      def level_of(node) = node[:depth] & 0xFFFF_FFFF

      # `(?(cond)yes|no)`: `yes` if a group of the reference is set (at the
      # depth of the level, if any).
      def build_conditional(node, block)
        yes = @ir.new_block
        check = block
        node[:resolved_capture_nums].sort.reverse_each do |num|
          following = @ir.new_block
          fields = { group: num, yes:, no: following }
          test = node[:has_depth] ? IR::IfSetLevel.new(**fields, level: level_of(node)) : IR::IfSet.new(**fields)
          @ir.terminate(check, test)
          check = following
        end
        join = @ir.new_block
        @ir.terminate(build(node[:yes_child], yes), IR::Goto.new(block: join))
        @ir.terminate(build(node[:no_child], check), IR::Goto.new(block: join))
        join
      end

      # A call reads the group (or the whole pattern for `\g<0>`) one depth
      # deeper, in the direction: in place if it is expanded (see
      # `InlinedCalls`), otherwise by the subroutine of the group in the
      # direction, built once.
      def build_call(node, block)
        return build_capture(@captures.fetch(node[:resolved_capture_num]), block) if @inlined[@node_indices.fetch(node)]

        key = [node[:resolved_capture_num], @dir]
        target = @subroutines[key] ||= begin
          @unbuilt << key
          @ir.new_block
        end
        after = @ir.new_block
        @ir.terminate(block, IR::Call.new(target:, after:))
        after
      end

      # The subroutines of the calls, those that their calls need included.
      def build_subroutines
        until @unbuilt.empty?
          key = @unbuilt.shift
          num, dir = key
          entry = @subroutines.fetch(key)
          @region = @ir.current_region = nil
          within(IR::SubroutineRegion.new(group: num, backward: dir == :backward), entry) do
            last = reading(dir) { num.zero? ? build(@root, entry) : build_capture(@captures.fetch(num), entry) }
            @ir.terminate(last, IR::Return.new)
          end
        end
      end

      # ----------------------------------------------------------------------
      # Repetitions
      # ----------------------------------------------------------------------

      # A greedy or a reluctant repetition, or a possessive one (atomic, as
      # the greedy one).
      def build_quantifier(node, block)
        node = reduce_nested(node) if @optimize
        return atomic(block) { repeat(node, it, true) } if node[:quantifier_type] == :possessive

        repeat(node, block, node[:quantifier_type] == :greedy)
      end

      def repeat(node, block, greedy)
        min = node[:min]
        max = node[:max]
        # An iteration that cannot match the empty string cannot end where it
        # began: the repetition does not check its iterations for emptiness.
        checks_empty = nullable?(node[:child])
        size = tree_size(node[:child])
        if @optimize && !checks_empty
          # Then the mandatory iterations of small contents are read before
          # the loop, so that a position where the first one fails takes
          # nothing more.
          if min.positive? && min * size <= UNROLL_LIMIT
            min.times { block = build(node[:child], block) }
            max -= min if max
            min = 0
            return block if max&.zero?
          end
          # Without an upper bound, the rest is a loop that counts nothing.
          return uncounted_loop(node, block, greedy) if min.zero? && max.nil?
        end
        # The optional iterations of small contents up to an upper bound are
        # choices one in another: `x{0,2}` is `(?:x(?:x)?)?`. One optional
        # iteration is so whether its contents may match the empty string or
        # not, as it ends the repetition either way.
        return optionals(node, block, greedy, max) if @optimize && min.zero? && (max == 1 || (!checks_empty && max && max * size <= UNROLL_LIMIT))

        index = @ir.new_repeat(min, max, checks_empty, sets_groups?(node[:child]))
        # A repetition from 0 without an upper bound that does not check its
        # iterations has nothing to begin.
        @ir.add_op(block, IR::RepeatInit.new(repeat: index)) if checks_empty || !min.zero? || !max.nil?
        head = @ir.new_block
        @ir.terminate(block, IR::Goto.new(block: head))
        body = @ir.new_block
        exit = @ir.new_block
        within(IR::RepeatRegion.new(repeat: index), head) do
          last = build(node[:child], body)
          @ir.terminate(last, IR::RepeatEnd.new(repeat: index, head:, exit:))
        end
        @ir.terminate(head, IR::Repeat.new(repeat: index, greedy:, body:, exit:))
        exit
      end

      # A repetition from 0 without an upper bound whose contents cannot match
      # the empty string: the head is a choice between an iteration, which
      # goes back to it, and the exit (the exit first if it is reluctant).
      def uncounted_loop(node, block, greedy)
        head = @ir.new_block
        @ir.terminate(block, IR::Goto.new(block: head))
        body = @ir.new_block
        exit = @ir.new_block
        within(IR::LoopRegion.new(shortest_match: nil), head) do
          last = build(node[:child], body)
          @ir.terminate(last, IR::Goto.new(block: head))
        end
        @ir.terminate(head, IR::Split.new(blocks: greedy ? [body, exit] : [exit, body]))
        exit
      end

      # Up to `max` optional iterations: each is a choice between it (with
      # the next ones) and the exit.
      def optionals(node, block, greedy, max)
        exit = @ir.new_block
        max.times do
          body = @ir.new_block
          @ir.terminate(block, IR::Split.new(blocks: greedy ? [body, exit] : [exit, body]))
          block = build(node[:child], body)
        end
        @ir.terminate(block, IR::Goto.new(block: exit))
        exit
      end

      # Whether the matching of a tree may set a group: it has a group, or a
      # call.
      def sets_groups?(node)
        return false if node.nil?
        return true if node[:type] == :call || (node[:type] == :capture && node[:capture_num].positive?)

        %i[child yes_child no_child].any? { sets_groups?(node[it]) } || (node[:children] || []).any? { sets_groups?(it) }
      end

      # The number of the nodes of a tree.
      def tree_size(node)
        return 0 if node.nil?

        size = 1
        %i[child yes_child no_child].each { size += tree_size(node[it]) }
        node[:children]&.each { size += tree_size(it) }
        size
      end

      def within(kind, entry)
        parent = @region
        @region = @ir.current_region = @ir.new_region(kind, parent, entry)
        yield
      ensure
        @region = @ir.current_region = parent
      end
    end
  end
end
