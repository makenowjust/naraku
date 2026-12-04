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
      NEWLINE_CODES = [0x0A, 0x0B, 0x0C, 0x0D].freeze
      UNICODE_NEWLINE_CODES = [0x85, 0x2028, 0x2029].freeze

      # The lookarounds: the direction of their contents, and whether they are
      # positive.
      LOOKAROUNDS = {
        positive_lookahead: [:forward, true], negative_lookahead: [:forward, false],
        positive_lookbehind: [:backward, true], negative_lookbehind: [:backward, false]
      }.freeze

      # The instructions of the assertions that read no set.
      ASSERTION_OPS = {
        begin_of_line: :begin_line, end_of_line: :end_line, begin_of_string: :begin_string,
        end_of_string_strict: :end_string, end_of_string_loose: :end_string_loose,
        begin_of_matching: :begin_matching
      }.freeze

      def initialize(enc, errors)
        @enc = enc
        @errors = errors
        @names = Names.new(enc, errors)
        @folds = CaseFolds.new(enc)
        @char_sets = CharSets.new(enc, @names, @folds, errors)
        @ir = IR.new
        @region = nil
        @dir = :forward
      end

      def build_pattern(tree, num_captures)
        @ir.num_captures = num_captures
        entry = @ir.new_block
        @region = @ir.new_region(:pattern, nil, entry)
        last = build(tree, entry)
        @ir.terminate(last, [:match])
        @ir
      end

      private

      def build(node, block)
        return block if node.nil?

        case node[:type]
        when :literal then build_literal(node, block)
        when :char_name then build_literal(literal_of(node), block)
        when :char_type then read_set(block, @char_sets.of_node(node))
        when :char_prop, :char_class then build_char_set(node, block)
        when :dot then read(block, node[:allows_newline] ? :any : :any_but_newline)
        when :newline then build_newline(block)
        when :assertion then build_assertion(node, block)
        when :quantifier then build_quantifier(node, block)
        when :capture then build_capture(node, block)
        when :group then build(node[:child], block)
        when :atomic then atomic(block) { build(node[:child], it) }
        when :back_ref then build_back_ref(node, block)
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
            read(block, :str_fold, @ir.fold_str(part), fold_of(node))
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
      def fold_of(node) = @ir.fold([Encoding::MODES.fetch(node[:charset_mode]), *node[:case_fold].to_ext])

      # Reads the bytes `bytes`, a set of characters, or one of the other
      # characters (`kind`: `:any`, `:any_but_newline`), in the direction.
      def read_str(block, bytes) = read(block, :str, @ir.str(bytes))
      def read_set(block, ranges) = read(block, :set, @ir.set(ranges))

      def read(block, kind, *operands)
        @ir.add_op(block, [@dir == :forward ? kind : :"#{kind}_back", *operands])
        block
      end

      # `\N{...}` out of a class: a literal of its characters.
      def literal_of(node)
        _, codes = @names.char_name(node, node[:charset_mode], node[:string_escapes])
        node.merge(type: :literal, buf: codes.map { @enc.encode(it) }.join.b)
      end

      def build_char_set(node, block)
        raise NotImplementedError, 'sets under (*class_sets)' if node[:class_sets]
        return read_set(block, @char_sets.of_node(node)) unless node[:is_ignore_case]

        ranges, sequences = @char_sets.ignore_case(node)
        return read_set(block, ranges) if sequences.empty?

        branches = [->(b) { read_set(b, ranges) }]
        sequences.each { branches.concat(sequence_branches(node, it)) }
        alt(block, branches)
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
            read(b, :str_fold, @ir.fold_str(rest), fold_of(node))
          }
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
          @ir.add_op(block, [:assert, kind])
        elsif %i[word_boundary non_word_boundary].include?(type)
          word = @ir.set(@char_sets.word(node[:charset_mode], node[:is_ascii_only]))
          @ir.add_op(block, [type == :word_boundary ? :word_boundary : :not_word_boundary, word])
        else
          raise NotImplementedError, "assertion #{type}"
        end
        block
      end

      # A lookaround is atomic: it takes the first way its contents match. A
      # positive one keeps the captures made in it, and goes back to the
      # position; after a negative one, nothing is changed.
      def build_lookaround(node, block, dir, positive)
        index = @ir.new_look
        if positive
          @ir.add_op(block, [:look_begin, index])
          last = within(:lookaround, block, index) { reading(dir) { build(node[:child], block) } }
          @ir.add_op(last, [:look_end, index])
          return last
        end

        body = @ir.new_block
        after = @ir.new_block
        @ir.terminate(block, [:neg_look, index, body, after])
        within(:lookaround, block, index) do
          last = reading(dir) { build(node[:child], body) }
          @ir.terminate(last, [:neg_look_end, index])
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

      def build_alt(children, block)
        alt(block, children.map { |child| ->(b) { build(child, b) } })
      end

      # The branches (each a lambda that builds from its block and returns
      # where it goes on) in the order of the priority, joined after them.
      def alt(block, branches)
        join = @ir.new_block
        entries = branches.map do |branch|
          entry = @ir.new_block
          @ir.terminate(branch.call(entry), [:goto, join])
          entry
        end
        @ir.terminate(block, [:split, entries])
        join
      end

      def atomic(block)
        index = @ir.new_atomic
        @ir.add_op(block, [:atomic_begin, index])
        last = within(:atomic, block, index) { yield block }
        @ir.add_op(last, [:atomic_end, index])
        last
      end

      def build_capture(node, block)
        num = node[:capture_num]
        return build(node[:child], block) unless num.positive?

        @ir.add_op(block, [:capture_begin, num])
        last = within(:capture, block, num) { build(node[:child], block) }
        @ir.add_op(last, [@dir == :forward ? :capture_end : :capture_end_back, num])
        last
      end

      # ----------------------------------------------------------------------
      # References
      # ----------------------------------------------------------------------

      # A back reference reads the string of the group it refers to: of the
      # groups of the name, the one of the largest number that is set. It
      # fails if none is set.
      def build_back_ref(node, block)
        raise NotImplementedError, 'back references with a level' if node[:has_depth]

        branches = node[:resolved_capture_nums].sort.reverse.map do |num|
          lambda { |b|
            if node[:is_ignore_case]
              read(b, :back_ref_fold, num, fold_of(node))
            else
              read(b, :back_ref, num)
            end
          }
        end
        if_set_chain(block, node[:resolved_capture_nums].sort.reverse, branches, ->(b) { fail_block(b) })
      end

      # `(?(cond)yes|no)`: `yes` if a group of the reference is set.
      def build_conditional(node, block)
        raise NotImplementedError, 'conditions with a level' if node[:has_depth]

        nums = node[:resolved_capture_nums].sort.reverse
        yes = ->(b) { build(node[:yes_child], b) }
        if_set_chain(block, nums, [yes] * nums.size, ->(b) { build(node[:no_child], b) })
      end

      # To the first of `branches` whose group of `nums` is set, or to
      # `otherwise`; each builds from its block and returns where it goes on.
      def if_set_chain(block, nums, branches, otherwise)
        join = @ir.new_block
        check = block
        nums.zip(branches).each do |num, branch|
          entry = @ir.new_block
          following = @ir.new_block
          @ir.terminate(check, [:if_set, num, entry, following])
          @ir.terminate(branch.call(entry), [:goto, join])
          check = following
        end
        @ir.terminate(otherwise.call(check), [:goto, join])
        join
      end

      # A block that fails: returns a block that no way reaches.
      def fail_block(block)
        @ir.terminate(block, [:fail])
        @ir.new_block
      end

      # ----------------------------------------------------------------------
      # Repetitions
      # ----------------------------------------------------------------------

      # A greedy or a reluctant repetition, or a possessive one (atomic, as
      # the greedy one).
      def build_quantifier(node, block)
        return atomic(block) { repeat(node, it, true) } if node[:quantifier_type] == :possessive

        repeat(node, block, node[:quantifier_type] == :greedy)
      end

      def repeat(node, block, greedy)
        min = node[:min]
        max = node[:max]
        index = @ir.new_repeat(min, max)
        # A repetition from 0 without an upper bound does not count its
        # iterations.
        @ir.add_op(block, [:repeat_init, index]) unless min.zero? && max.nil?
        head = @ir.new_block
        @ir.terminate(block, [:goto, head])
        body = @ir.new_block
        exit = @ir.new_block
        within(:repeat, head, index) do
          last = build(node[:child], body)
          @ir.terminate(last, [:repeat_end, index, head, exit])
        end
        @ir.terminate(head, [:repeat, index, greedy, body, exit])
        exit
      end

      def within(kind, entry, data)
        parent = @region
        @region = @ir.new_region(kind, parent, entry, data)
        yield
      ensure
        @region = parent
      end
    end
  end
end
