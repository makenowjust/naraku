# frozen_string_literal: true

module Naraku
  class Compiler
    # The checks of the pattern and its fast compile in one walk of the nodes
    # (the single-walk compile). The walk makes nothing: it writes the
    # instructions, the strings and the ranges of the sets in the arrays of
    # the program, of the most items that `bounds` finds, and stops with `nil`
    # at a node or an error that it does not take, which `Pipeline.check` and
    # the fast compile of `Pipeline.lower_tree` take.
    # @nodoc
    module SingleWalk # rubocop:disable Metrics/ModuleLength
      ASCII = (1 << 128) - 1 #: FirstBytes::byte_set
      # The bytes from 0x80, which begin the characters from 0x80 and the
      # invalid bytes; in a set of codes, all the codes from 0x80.
      HIGH = ((1 << 256) - 1) ^ ((1 << 128) - 1) #: FirstBytes::byte_set

      # The end of the chain of the jumps of an alternation.
      NO_JUMP = 0xFFFF_FFFF #: u32

      # The bytes that a match may begin with, and whether it may be empty.
      Facts = Data.define(
        :first, #: FirstBytes::byte_set
        :nullable #: bool
      )

      # How much of the arrays of `Parts` the walk has written.
      Counts = Data.define(
        :units, #: usize
        :strs, #: usize
        :bytes, #: usize
        :sets, #: usize
        # In codes, 2 of each range.
        :ranges, #: usize
        :peeks, #: usize
        :warnings, #: usize
        :groups, #: usize
        :waiting, #: usize
        :places #: usize
      )

      # A node that the walk is in: an alternation has the push of its branch,
      # the chain of its jumps and whether a branch is done; a quantifier the
      # instruction that its exit is fixed in, the head of its loop or its
      # peek, and where its body begins.
      Frame = Struct.new(
        :node, #: usize
        :a, #: u32
        :b, #: u32
        :c, #: u32
        :first_bytes, #: FirstBytes::byte_set
        :nullable, #: bool
        # The peeks before the node, and before its last child.
        :peeks, #: usize
        :child_peeks #: usize
      )

      # A union or a complement of a class that the walk is in.
      ClassFrame = Struct.new(
        :expr, #: usize
        :set #: FirstBytes::byte_set
      )

      # The way of a `SPLIT_PEEK` or a `LOOP_SET` by the first bytes, and the
      # first bytes of what follows its exit, which the nodes after it add to
      # while they may be empty.
      Peek = Struct.new(
        :way_bytes, #: FirstBytes::byte_set
        # Written at the end of the walk, from its group.
        :exit_bytes, #: FirstBytes::byte_set
        :group, #: usize
        # The string of its table, whose bytes are written after the walk.
        :str #: usize
      )

      # The first bytes that follow the peeks of the group, besides those of
      # the group `up` that it is joined to, which is after it in `groups`
      # or is itself.
      Group = Struct.new(
        :up, #: usize
        :bits #: FirstBytes::byte_set
      )

      # A group of the peeks that wait, and the first of them; in the order of
      # the peeks.
      Waiting = Struct.new(
        :peek, #: usize
        :group #: usize
      )

      # A duplicate of a union, ordered by its expression in the class.
      Warning = Struct.new(
        :expr, #: usize
        :span_offset, #: usize
        :span_length #: usize
      )

      # The arrays of the walk: those of the program, as it has them, and those of the work.
      Parts = Data.define(
        :insns, #: Array[Runtime::insn_t]
        # By their offsets in `bytes`.
        :strs, #: Array[Runtime::str_t]
        :bytes, #: Array[u8]
        # The first and the last code of each range of the sets.
        :ranges, #: Array[u32]
        # Where the ranges of each set end in `ranges`.
        :set_ends, #: Array[usize]
        :peeks, #: Array[Peek]
        :warnings, #: Array[Warning]
        :frames, #: Array[Frame]
        :class_frames, #: Array[ClassFrame]
        :groups, #: Array[Group]
        :waiting #: Array[Waiting]
      )

      # The most items that the walk writes in each array of `Parts`, and
      # whether the walk may take the nodes, which only the walk refuses for a
      # loop whose body may be empty or a set of no codes.
      Bounds = Data.define(
        :kinds, #: bool
        :units, #: usize
        :strs, #: usize
        :bytes, #: usize
        :sets, #: usize
        :ranges, #: usize
        :peeks, #: usize
        :warnings, #: usize
        :frames, #: usize
        :class_frames, #: usize
        # A group of each peek and of each join, which joins 2 or more.
        :groups #: usize
      )

      Walked = Data.define(
        :counts, #: Counts
        :facts #: Facts
      )

      module_function

      # By the kinds of the nodes, the most that the walk writes: of a literal,
      # a string of its bytes and a `STR`; of a class or a type, a set and a
      # `SET`; of a dot or an anchor, an instruction; of a capture, its 2
      # instructions; of a quantifier, a string of a table, a peek and a set
      # of 2 ranges, and of its instructions 2 (a `SPLIT_PEEK`, a `SET` and a
      # `LOOP_SET`, or a `PUSH` and a `JUMP`) if it is bounded and otherwise 4
      # (a `MEMO`, a `PUSH` and 2 `JUMP`s); of an alternation, a `PUSH` and a
      # `JUMP` for each child except the last; of a group or a concatenation,
      # nothing; a frame of each group, capture, concatenation, alternation
      # and quantifier; and the `MATCH`. Of the classes: a range of each code
      # and complement, 5 of a type, a warning of each child of a union, and
      # a frame of each union and complement.
      #
      # @kikyo no_arena
      #: (Array[Runtime::flat_node_t] nodes, Array[Runtime::flat_class_expr_t] exprs) -> Bounds
      def bounds(nodes, exprs)
        units = 1 #: usize
        strs = 0 #: usize
        bytes = 0 #: usize
        sets = 0 #: usize
        ranges = 0 #: usize
        peeks = 0 #: usize
        frames = 0 #: usize
        kinds = true
        nodes.each_with_index do |node, i|
          kinds = false if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)
          case node[:type]
          when C::NODE_TYPE_LITERAL
            units += 1
            strs += 1
            bytes += node[:buf].bytesize
          when C::NODE_TYPE_CHAR_CLASS, C::NODE_TYPE_CHAR_TYPE
            units += 1
            sets += 1
            kinds = false unless class_taken?(exprs, node)
          when C::NODE_TYPE_CAPTURE then units += 2
          when C::NODE_TYPE_QUANTIFIER
            kinds = false unless quantifier_taken?(nodes, i)
            units += node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_HAS_UPPER_BOUND) ? 2 : 4
            strs += 1
            bytes += Runtime::PEEK_SIZE
            sets += 1
            ranges += 4
            peeks += 1
          when C::NODE_TYPE_ALT
            c = i + 1
            while c < node[:subtree_end]
              c = nodes[c][:subtree_end]
              units += 2 if c < node[:subtree_end]
            end
          when C::NODE_TYPE_DOT then units += 1
          when C::NODE_TYPE_ASSERTION
            units += 1
            kinds = false if anchor_of(node, i).nil?
          else kinds = false unless node[:type] == C::NODE_TYPE_GROUP || node[:type] == C::NODE_TYPE_CONCAT # rubocop:disable Style/MultipleComparison
          end
          case node[:type]
          when C::NODE_TYPE_CAPTURE, C::NODE_TYPE_GROUP, C::NODE_TYPE_CONCAT, C::NODE_TYPE_ALT, C::NODE_TYPE_QUANTIFIER then frames += 1
          end
        end
        warnings = 0 #: usize
        class_frames = 0 #: usize
        exprs.each_with_index do |expr, e|
          type = expr[:type]
          ranges += 2 if type == C::CLASS_EXPR_CODE || type == C::CLASS_EXPR_COMPLEMENT # rubocop:disable Style/MultipleComparison
          ranges += 10 if type == C::CLASS_EXPR_CHAR_TYPE
          next unless type == C::CLASS_EXPR_UNION || type == C::CLASS_EXPR_COMPLEMENT # rubocop:disable Style/MultipleComparison

          class_frames += 1
          next unless type == C::CLASS_EXPR_UNION

          c = e + 1
          while c < expr[:subtree_end]
            warnings += 1
            c = exprs[c][:subtree_end]
          end
        end
        Bounds.new(kinds, units, strs, bytes, sets, ranges, peeks, warnings, frames, class_frames, 2 * peeks)
      end

      # @kikyo no_arena
      #: (Array[Runtime::flat_node_t] nodes, usize i) -> bool
      def quantifier_taken?(nodes, i)
        node = nodes[i]
        return false if node[:quantifier_type] == C::QUANTIFIER_TYPE_POSSESSIVE || node[:subtree_end] == i + 1 || node[:lower_bound] > 1
        return node[:upper_bound] == 1 if node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_HAS_UPPER_BOUND)

        # An optional child makes the body nullable, which close_quantifier rejects.
        child = nodes[lone_child(nodes, i + 1)]
        child[:type] != C::NODE_TYPE_QUANTIFIER || child[:lower_bound].positive?
      end

      # @kikyo no_arena
      #: (Array[Runtime::flat_class_expr_t] exprs, Runtime::flat_node_t node) -> bool
      def class_taken?(exprs, node)
        e = node[:expr]
        return !named_set(exprs[e]).nil? if node[:type] == C::NODE_TYPE_CHAR_TYPE

        k = e
        while k < exprs[e][:subtree_end]
          type = exprs[k][:type]
          if type == C::CLASS_EXPR_UNION || type == C::CLASS_EXPR_COMPLEMENT # rubocop:disable Style/MultipleComparison
            k += 1
          else
            return false if class_item(exprs, k).nil?

            k = exprs[k][:subtree_end]
          end
        end
        true
      end

      # Of nodes that `bounds` finds the walk may take.
      #
      # @kikyo no_arena
      #: (Array[Runtime::flat_node_t] nodes, Array[Runtime::flat_class_expr_t] exprs, Parts parts) -> Walked?
      def walk(nodes, exprs, parts)
        frames = parts.frames
        counts = Counts.new(0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        depth = 0 #: usize
        i = 0 #: usize
        while true # rubocop:disable Style/InfiniteLoop
          while depth.positive? && i == nodes[frames[depth - 1].node][:subtree_end]
            depth -= 1
            closed = close(nodes, parts, counts, depth)
            return nil if closed.nil?

            counts = closed.counts
            return finish(parts, counts, closed.facts) if depth.zero?

            counts = child_done(nodes, parts, counts, depth - 1, i, closed.facts)
          end
          counts = before_child(nodes, parts, counts, depth - 1, i) if depth.positive?
          node = nodes[i]
          opens = false
          leaf = nil #: Walked?
          case node[:type]
          when C::NODE_TYPE_CAPTURE, C::NODE_TYPE_GROUP, C::NODE_TYPE_CONCAT, C::NODE_TYPE_ALT
            counts = open_node(parts, counts, depth, i, node)
            opens = true
          when C::NODE_TYPE_QUANTIFIER
            if loop_of_set?(nodes, i)
              leaf = char_loop(nodes, exprs, parts, counts, i)
            else
              counts = open_quantifier(parts, counts, depth, i, node)
              opens = true
            end
          else leaf = leaf_of(nodes, exprs, parts, counts, i)
          end
          if opens
            depth += 1
            i += 1
            next
          end
          return nil if leaf.nil?

          counts = leaf.counts
          i = node[:subtree_end]
          return finish(parts, counts, leaf.facts) if depth.zero?

          counts = child_done(nodes, parts, counts, depth - 1, i, leaf.facts)
        end
        nil
      end

      # The match ends the program, and the exits that wait for what follows
      # them may be at the end of the match.
      #
      # @kikyo no_arena
      #: (Parts parts, Counts counts, Facts facts) -> Walked
      def finish(parts, counts, facts)
        counts = follow(parts, counts, 0, counts.peeks, Facts.new(FirstBytes::ANYTHING, true))
        groups = parts.groups
        g = counts.groups
        while g.positive?
          g -= 1
          up = groups[g].up
          groups[g].bits = groups[g].bits | groups[up].bits if up != g
        end
        k = 0 #: usize
        while k < counts.peeks
          parts.peeks[k].exit_bytes = groups[parts.peeks[k].group].bits
          k += 1
        end
        Walked.new(emit(parts, counts, Runtime::OP_MATCH, 0, 0, 0), facts)
      end

      # @kikyo no_arena
      #: (Parts parts, Counts counts, Runtime::opcode_t op, u32 a, u32 b, u32 c) -> Counts
      def emit(parts, counts, op, a, b, c)
        Bytecode.put_insn(parts.insns, counts.units, op, a, b, c)
        places = counts.places
        case op
        when Runtime::OP_MEMO, Runtime::OP_LOOP_SET then places += 1
        end
        Counts.new(counts.units + Runtime.insn_units(op), counts.strs, counts.bytes, counts.sets, counts.ranges, counts.peeks,
                   counts.warnings, counts.groups, counts.waiting, places)
      end

      # The target of the instruction at the unit `at` is the next unit.
      #
      # @kikyo no_arena
      #: (Parts parts, Counts counts, usize at) -> void
      def fix_here(parts, counts, at)
        split = Bytecode.code_at(parts.insns, at) == Runtime::OP_SPLIT_PEEK
        Bytecode.put_operand(parts.insns, at, split ? 1 : 0, counts.units)
      end

      # @kikyo no_arena
      #: (Parts parts, Counts counts, usize d, usize i, Facts facts, u32 a, u32 b, u32 c) -> void
      def enter(parts, counts, d, i, facts, a, b, c)
        parts.frames[d].node = i
        parts.frames[d].a = a
        parts.frames[d].b = b
        parts.frames[d].c = c
        parts.frames[d].first_bytes = facts.first
        parts.frames[d].nullable = facts.nullable
        parts.frames[d].peeks = counts.peeks
        parts.frames[d].child_peeks = counts.peeks
      end

      # @kikyo no_arena
      #: (Parts parts, Counts counts, usize d, usize i, Runtime::flat_node_t node) -> Counts
      def open_node(parts, counts, d, i, node)
        case node[:type]
        when C::NODE_TYPE_CAPTURE
          after = emit(parts, counts, Runtime::OP_CAPTURE_BEGIN, node[:capture_num], 0, 0)
          enter(parts, after, d, i, Facts.new(0, true), 0, 0, 0)
          after
        when C::NODE_TYPE_ALT
          enter(parts, counts, d, i, Facts.new(0, false), 0, NO_JUMP, 0)
          counts
        else
          enter(parts, counts, d, i, Facts.new(0, true), 0, 0, 0)
          counts
        end
      end

      # @kikyo no_arena
      #: (Parts parts, Counts counts, usize d, usize i, Runtime::flat_node_t node) -> Counts
      def open_quantifier(parts, counts, d, i, node)
        min = node[:lower_bound]
        bounded = node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_HAS_UPPER_BOUND)
        greedy = node[:quantifier_type] == C::QUANTIFIER_TYPE_GREEDY
        empty = Facts.new(0, true)
        if bounded && min == 1
          enter(parts, counts, d, i, empty, 0, 0, 0)
          return counts
        end
        if bounded && greedy
          after = emit(parts, add_peek(parts, counts, 0), Runtime::OP_SPLIT_PEEK, counts.strs, 0, 0)
          enter(parts, after, d, i, empty, counts.units, counts.peeks, 0)
          return after
        end
        if bounded
          after = emit(parts, counts, Runtime::OP_PUSH, 0, 0, 0)
          exit = counts.units
          unless greedy
            exit = after.units
            after = emit(parts, after, Runtime::OP_JUMP, 0, 0, 0)
            fix_here(parts, after, counts.units)
          end
          enter(parts, after, d, i, empty, exit, 0, 0)
          return after
        end
        after = counts
        exit = NO_JUMP
        if min.zero?
          after = emit(parts, after, Runtime::OP_MEMO, Runtime::NO_MEMO, 0, 0)
          exit = after.units
          after = emit(parts, after, Runtime::OP_PUSH, 0, 0, 0)
          unless greedy
            push = exit
            exit = after.units
            after = emit(parts, after, Runtime::OP_JUMP, 0, 0, 0)
            fix_here(parts, after, push)
          end
        end
        enter(parts, after, d, i, empty, exit, counts.units, after.units)
        after
      end

      # @kikyo no_arena
      #: (Array[Runtime::flat_node_t] nodes, Parts parts, Counts counts, usize d, usize i) -> Counts
      def before_child(nodes, parts, counts, d, i)
        parts.frames[d].child_peeks = counts.peeks
        node = nodes[parts.frames[d].node]
        return counts unless node[:type] == C::NODE_TYPE_ALT && nodes[i][:subtree_end] != node[:subtree_end]

        parts.frames[d].a = counts.units
        emit(parts, counts, Runtime::OP_PUSH, 0, 0, 0)
      end

      # @kikyo no_arena
      #: (Array[Runtime::flat_node_t] nodes, Parts parts, Counts counts, usize d, usize i, Facts facts) -> Counts
      def child_done(nodes, parts, counts, d, i, facts)
        node = nodes[parts.frames[d].node]
        case node[:type]
        when C::NODE_TYPE_ALT
          if parts.frames[d].c.zero?
            parts.frames[d].first_bytes = facts.first
            parts.frames[d].nullable = facts.nullable
          else
            parts.frames[d].first_bytes = parts.frames[d].first_bytes | facts.first
            parts.frames[d].nullable = parts.frames[d].nullable || facts.nullable
          end
          parts.frames[d].c = 1
          return counts if i == node[:subtree_end]

          jump = counts.units
          after = emit(parts, counts, Runtime::OP_JUMP, parts.frames[d].b, 0, 0)
          parts.frames[d].b = jump
          fix_here(parts, after, parts.frames[d].a)
          after
        when C::NODE_TYPE_QUANTIFIER
          parts.frames[d].first_bytes = facts.first
          parts.frames[d].nullable = facts.nullable
          counts
        else
          counts = follow(parts, counts, parts.frames[d].peeks, parts.frames[d].child_peeks, facts)
          return counts unless parts.frames[d].nullable

          parts.frames[d].first_bytes = parts.frames[d].first_bytes | facts.first
          parts.frames[d].nullable = facts.nullable
          counts
        end
      end

      # @kikyo no_arena
      #: (Array[Runtime::flat_node_t] nodes, Parts parts, Counts counts, usize d) -> Walked?
      def close(nodes, parts, counts, d)
        node = nodes[parts.frames[d].node]
        facts = Facts.new(parts.frames[d].first_bytes, parts.frames[d].nullable)
        case node[:type]
        when C::NODE_TYPE_CAPTURE then Walked.new(emit(parts, counts, Runtime::OP_CAPTURE_END, node[:capture_num], 0, 0), facts)
        when C::NODE_TYPE_ALT
          return Walked.new(counts, Facts.new(0, true)) if parts.frames[d].c.zero?

          jump = parts.frames[d].b
          while jump != NO_JUMP
            next_jump = Bytecode.operand(parts.insns, jump, 0)
            Bytecode.put_operand(parts.insns, jump, 0, counts.units)
            jump = next_jump
          end
          Walked.new(counts, facts)
        when C::NODE_TYPE_QUANTIFIER then close_quantifier(parts, counts, d, node, facts)
        else Walked.new(counts, facts)
        end
      end

      # @kikyo no_arena
      #: (Parts parts, Counts counts, usize d, Runtime::flat_node_t node, Facts body) -> Walked?
      def close_quantifier(parts, counts, d, node, body)
        min = node[:lower_bound]
        bounded = node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_HAS_UPPER_BOUND)
        greedy = node[:quantifier_type] == C::QUANTIFIER_TYPE_GREEDY
        optional = Facts.new(body.first, true)
        return Walked.new(counts, body) if bounded && min == 1

        if bounded && greedy
          parts.peeks[parts.frames[d].b].way_bytes = body.nullable ? FirstBytes::ANYTHING : body.first
          fix_here(parts, counts, parts.frames[d].a)
          return Walked.new(counts, optional)
        end
        if bounded
          fix_here(parts, counts, parts.frames[d].a)
          return Walked.new(counts, optional)
        end
        return nil if body.nullable

        counts = follow(parts, counts, parts.frames[d].peeks, counts.peeks, optional)
        if min.zero?
          after = emit(parts, counts, Runtime::OP_JUMP, parts.frames[d].b, 0, 0)
          fix_here(parts, after, parts.frames[d].a)
          return Walked.new(after, optional)
        end
        after = emit(parts, counts, Runtime::OP_MEMO, Runtime::NO_MEMO, 0, 0)
        return Walked.new(emit(parts, after, Runtime::OP_PUSH, parts.frames[d].c, 0, 0), body) unless greedy

        exit = after.units
        after = emit(parts, emit(parts, after, Runtime::OP_PUSH, 0, 0, 0), Runtime::OP_JUMP, parts.frames[d].c, 0, 0)
        fix_here(parts, after, exit)
        Walked.new(after, body)
      end

      # @kikyo no_arena
      #: (Array[Runtime::flat_node_t] nodes, Array[Runtime::flat_class_expr_t] exprs, Parts parts, Counts counts, usize i) -> Walked?
      def leaf_of(nodes, exprs, parts, counts, i)
        node = nodes[i]
        case node[:type]
        when C::NODE_TYPE_LITERAL
          buf = node[:buf]
          return Walked.new(counts, Facts.new(0, true)) if buf.bytesize.zero?

          k = 0 #: usize
          while k < buf.bytesize
            parts.bytes[counts.bytes + k] = buf.getbyte(k)
            k += 1
          end
          parts.strs[counts.strs] = { offset: counts.bytes, len: buf.bytesize }
          added = Counts.new(counts.units, counts.strs + 1, counts.bytes + buf.bytesize, counts.sets, counts.ranges, counts.peeks,
                             counts.warnings, counts.groups, counts.waiting, counts.places)
          Walked.new(emit(parts, added, Runtime::OP_STR, counts.strs, 0, 0), Facts.new(byte_bits(buf.getbyte(0)), false))
        when C::NODE_TYPE_CHAR_TYPE, C::NODE_TYPE_CHAR_CLASS
          classed = char_set(nodes, exprs, parts, counts, i)
          return nil if classed.nil? || classed.facts.first.nobits?(FirstBytes::ALL_BYTES)

          counts = classed.counts
          added = put_set(parts, counts, classed.facts.first)
          Walked.new(emit(parts, added, Runtime::OP_SET, counts.sets, 0, 0),
                     Facts.new(first_bytes_of_set(classed.facts.first), false))
        when C::NODE_TYPE_DOT
          newline = node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_ALLOWS_NEWLINE)
          op = newline ? Runtime::OP_ANY : Runtime::OP_ANY_BUT_NEWLINE #: Runtime::opcode_t
          Walked.new(emit(parts, counts, op, 0, 0, 0), Facts.new(FirstBytes::ALL_BYTES, false))
        when C::NODE_TYPE_ASSERTION
          anchor = anchor_of(node, i)
          return nil if anchor.nil?

          Walked.new(emit(parts, counts, anchor, 0, 0, 0), Facts.new(0, true))
        end
      end

      # @kikyo no_arena
      #: (Runtime::flat_node_t node, usize i) -> Runtime::opcode_t?
      def anchor_of(node, i)
        return nil if node[:subtree_end] != i + 1

        case node[:assertion_type]
        when C::ASSERTION_TYPE_BEGIN_OF_LINE then Runtime::OP_BEGIN_LINE
        when C::ASSERTION_TYPE_END_OF_LINE then Runtime::OP_END_LINE
        when C::ASSERTION_TYPE_BEGIN_OF_STRING then Runtime::OP_BEGIN_STRING
        when C::ASSERTION_TYPE_END_OF_STRING_STRICT then Runtime::OP_END_STRING
        when C::ASSERTION_TYPE_END_OF_STRING_LOOSE then Runtime::OP_END_STRING_LOOSE
        end
      end

      # The first bytes of a character of the byte `byte` first.
      #
      # @kikyo no_arena
      #: (u8 byte) -> FirstBytes::byte_set
      def byte_bits(byte) = byte < 0x80 ? 1 << byte : HIGH

      # An invalid byte is read as the code 0, so a set of it may begin at any
      # byte from 0x80.
      #
      # @kikyo no_arena
      #: (FirstBytes::byte_set set) -> FirstBytes::byte_set
      def first_bytes_of_set(set) = set.anybits?(1) ? set | HIGH : set

      # Whether the quantifier `i` is a greedy `*` or `+` of a node that reads
      # a character, also in groups of only it, as a `LOOP_SET`.
      #
      # @kikyo no_arena
      #: (Array[Runtime::flat_node_t] nodes, usize i) -> bool
      def loop_of_set?(nodes, i)
        node = nodes[i]
        if node[:quantifier_type] != C::QUANTIFIER_TYPE_GREEDY || node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_HAS_UPPER_BOUND) ||
           node[:lower_bound] > 1 || node[:subtree_end] == i + 1
          return false
        end

        child = nodes[lone_child(nodes, i + 1)]
        return false if child[:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)

        case child[:type]
        when C::NODE_TYPE_LITERAL
          buf = child[:buf]
          buf.bytesize == 1 && buf.getbyte(0) < 0x80
        when C::NODE_TYPE_CHAR_TYPE, C::NODE_TYPE_CHAR_CLASS, C::NODE_TYPE_DOT then true
        else false
        end
      end

      # @kikyo no_arena
      #: (Array[Runtime::flat_node_t] nodes, usize i) -> usize
      def lone_child(nodes, i)
        c = i
        while nodes[c][:type] == C::NODE_TYPE_GROUP && nodes[c][:subtree_end] > c + 1 && nodes[c + 1][:subtree_end] == nodes[c][:subtree_end] &&
              !nodes[c][:flags].anybits?(Runtime::FLAT_NODE_FLAG_IGNORE_CASE)
          c += 1
        end
        c
      end

      # The exit of the loop waits for what follows it.
      #
      # @kikyo no_arena
      #: (Array[Runtime::flat_node_t] nodes, Array[Runtime::flat_class_expr_t] exprs, Parts parts, Counts counts, usize i) -> Walked?
      def char_loop(nodes, exprs, parts, counts, i)
        c = lone_child(nodes, i + 1)
        child = nodes[c]
        set = 0 #: FirstBytes::byte_set
        case child[:type]
        when C::NODE_TYPE_LITERAL then set = 1 << child[:buf].getbyte(0)
        when C::NODE_TYPE_DOT
          set = child[:flags].anybits?(Runtime::FLAT_NODE_FLAG_ALLOWS_NEWLINE) ? FirstBytes::ALL_BYTES : FirstBytes::ALL_BYTES ^ (1 << Runtime::NEWLINE)
        else
          classed = char_set(nodes, exprs, parts, counts, c)
          return nil if classed.nil?

          counts = classed.counts
          set = classed.facts.first
        end
        return nil if set.nobits?(FirstBytes::ALL_BYTES)

        first = first_bytes_of_set(set)
        after = add_peek(parts, put_set(parts, counts, set), first)
        after = emit(parts, after, Runtime::OP_SET, counts.sets, 0, 0) if nodes[i][:lower_bound] == 1
        Walked.new(emit(parts, after, Runtime::OP_LOOP_SET, counts.sets, counts.strs, Runtime::NO_MEMO),
                   Facts.new(first, nodes[i][:lower_bound].zero?))
      end

      # The set of the codes of the class or the type `i`, those below 0x80 as
      # their bytes and all those from 0x80 as `HIGH`, as the first of the
      # facts; a set of other codes is out of the single-walk compile. The
      # warnings of the unions are in the order of the expressions.
      #
      # @kikyo no_arena
      #: (Array[Runtime::flat_node_t] nodes, Array[Runtime::flat_class_expr_t] exprs, Parts parts, Counts counts, usize i) -> Walked?
      def char_set(nodes, exprs, parts, counts, i)
        node = nodes[i]
        e = node[:expr]
        if node[:type] == C::NODE_TYPE_CHAR_TYPE
          named = named_set(exprs[e])
          return nil if named.nil?

          return Walked.new(counts, Facts.new(named, false))
        end

        frames = parts.class_frames
        warnings = counts.warnings
        depth = 0 #: usize
        k = e
        while true # rubocop:disable Style/InfiniteLoop
          while depth.positive? && k == exprs[frames[depth - 1].expr][:subtree_end]
            depth -= 1
            done = frames[depth].expr
            set = frames[depth].set
            set ^= FirstBytes::ALL_BYTES if exprs[done][:type] == C::CLASS_EXPR_COMPLEMENT
            if depth.zero?
              sort_warnings(parts.warnings, counts.warnings, warnings)
              after = Counts.new(counts.units, counts.strs, counts.bytes, counts.sets, counts.ranges, counts.peeks, warnings,
                                 counts.groups, counts.waiting, counts.places)
              return Walked.new(after, Facts.new(set, false))
            end

            warnings = class_child_done(exprs, parts, warnings, depth - 1, done, set)
          end
          expr = exprs[k]
          case expr[:type]
          when C::CLASS_EXPR_UNION, C::CLASS_EXPR_COMPLEMENT
            frames[depth].expr = k
            frames[depth].set = 0
            depth += 1
            k += 1
          else
            item = class_item(exprs, k)
            return nil if item.nil?

            set = item
            done = k
            k = expr[:subtree_end]
            return Walked.new(counts, Facts.new(set, false)) if depth.zero?

            warnings = class_child_done(exprs, parts, warnings, depth - 1, done, set)
          end
        end
        nil
      end

      # @kikyo no_arena
      #: (Array[Runtime::flat_class_expr_t] exprs, Parts parts, usize warnings, usize d, usize child, FirstBytes::byte_set set) -> usize
      def class_child_done(exprs, parts, warnings, d, child, set)
        frame = parts.class_frames[d]
        found = exprs[frame.expr][:type] == C::CLASS_EXPR_UNION && frame.set.anybits?(set)
        parts.class_frames[d].set = frame.set | set
        return warnings unless found

        expr = exprs[child]
        parts.warnings[warnings].expr = child
        parts.warnings[warnings].span_offset = expr[:span_offset]
        parts.warnings[warnings].span_length = expr[:span_length]
        warnings + 1
      end

      # The warnings from `first` to `last`, by their expressions.
      #
      # @kikyo no_arena
      #: (Array[Warning] warnings, usize first, usize last) -> void
      def sort_warnings(warnings, first, last)
        k = first + 1
        while k < last
          j = k
          while j > first && warnings[j - 1].expr > warnings[j].expr
            expr = warnings[j].expr
            offset = warnings[j].span_offset
            length = warnings[j].span_length
            warnings[j].expr = warnings[j - 1].expr
            warnings[j].span_offset = warnings[j - 1].span_offset
            warnings[j].span_length = warnings[j - 1].span_length
            warnings[j - 1].expr = expr
            warnings[j - 1].span_offset = offset
            warnings[j - 1].span_length = length
            j -= 1
          end
          k += 1
        end
      end

      # A range out of order is an error of `Pipeline.check`, which may give
      # another error first.
      #
      # @kikyo no_arena
      #: (Array[Runtime::flat_class_expr_t] exprs, usize e) -> FirstBytes::byte_set?
      def class_item(exprs, e)
        expr = exprs[e]
        case expr[:type]
        when C::CLASS_EXPR_CODE
          return 1 << expr[:code] if expr[:code] < 0x80
        when C::CLASS_EXPR_RANGE
          first = exprs[e + 1]
          last = exprs[first[:subtree_end]]
          if first[:type] == C::CLASS_EXPR_CODE && last[:type] == C::CLASS_EXPR_CODE && first[:code] <= last[:code] && last[:code] < 0x80
            return code_range(first[:code], last[:code])
          end
        when C::CLASS_EXPR_CHAR_TYPE then return named_set(expr)
        end
        nil
      end

      # `\d \s \w \h` of ASCII.
      #
      # @kikyo no_arena
      #: (Runtime::flat_class_expr_t expr) -> FirstBytes::byte_set?
      def named_set(expr)
        return nil unless expr[:flags].anybits?(Runtime::FLAT_CLASS_EXPR_FLAG_IS_ASCII_ONLY)

        digits = code_range(0x30, 0x39)
        set = 0 #: FirstBytes::byte_set
        case expr[:char_type]
        when C::CHAR_TYPE_DIGIT then set = digits
        when C::CHAR_TYPE_SPACE then set = code_range(0x09, 0x0D) | (1 << 0x20)
        when C::CHAR_TYPE_WORD then set = digits | code_range(0x41, 0x5A) | (1 << 0x5F) | code_range(0x61, 0x7A)
        when C::CHAR_TYPE_HEX_DIGIT then set = digits | code_range(0x41, 0x46) | code_range(0x61, 0x66)
        else return nil
        end
        expr[:flags].anybits?(Runtime::FLAT_CLASS_EXPR_FLAG_IS_POSITIVE) ? set : set ^ FirstBytes::ALL_BYTES
      end

      # Of codes below 0x80.
      #
      # @kikyo no_arena
      #: (u32 first, u32 last) -> FirstBytes::byte_set
      def code_range(first, last)
        below = 128 - first #: usize
        upto = 127 - last #: usize
        (ASCII >> upto) ^ (ASCII >> below)
      end

      # What `facts` are of follows the waiting exits of the peeks from `first`
      # to `last`, which it ends unless it may be empty. The later calls take
      # all or none of the peeks from `first` to `last`, and all or none of
      # those from `last`, which it joins each into a group.
      #
      # @kikyo no_arena
      #: (Parts parts, Counts counts, usize first, usize last, Facts facts) -> Counts
      def follow(parts, counts, first, last, facts)
        return counts if counts.waiting.zero?

        waiting = parts.waiting
        hi = counts.waiting
        hi -= 1 while hi.positive? && waiting[hi - 1].peek >= last
        joined = join(parts, counts, hi)
        above = joined.waiting > hi
        above_peek = above ? waiting[hi].peek : 0
        above_group = above ? waiting[hi].group : 0
        lo = hi
        lo -= 1 while lo.positive? && waiting[lo - 1].peek >= first
        joined = join(parts, with_waiting(joined, hi), lo)
        top = lo
        if hi > lo
          g = waiting[lo].group
          parts.groups[g].bits = parts.groups[g].bits | facts.first
          top = lo + 1 if facts.nullable
        end
        if above
          waiting[top].peek = above_peek
          waiting[top].group = above_group
          top += 1
        end
        with_waiting(joined, top)
      end

      # The groups that wait from `lo` joined into one at `lo`.
      #
      # @kikyo no_arena
      #: (Parts parts, Counts counts, usize lo) -> Counts
      def join(parts, counts, lo)
        return counts if lo + 2 > counts.waiting

        g = counts.groups
        parts.groups[g].up = g
        parts.groups[g].bits = 0
        k = lo
        while k < counts.waiting
          parts.groups[parts.waiting[k].group].up = g
          k += 1
        end
        parts.waiting[lo].group = g
        Counts.new(counts.units, counts.strs, counts.bytes, counts.sets, counts.ranges, counts.peeks, counts.warnings, g + 1,
                   lo + 1, counts.places)
      end

      # @kikyo no_arena
      #: (Counts counts, usize waiting) -> Counts
      def with_waiting(counts, waiting)
        Counts.new(counts.units, counts.strs, counts.bytes, counts.sets, counts.ranges, counts.peeks, counts.warnings,
                   counts.groups, waiting, counts.places)
      end

      # A peek of the first bytes `way`, which waits for the nodes after it,
      # and the string of its table.
      #
      # @kikyo no_arena
      #: (Parts parts, Counts counts, FirstBytes::byte_set way) -> Counts
      def add_peek(parts, counts, way)
        parts.peeks[counts.peeks].way_bytes = way
        parts.peeks[counts.peeks].group = counts.groups
        parts.peeks[counts.peeks].str = counts.strs
        parts.groups[counts.groups].up = counts.groups
        parts.groups[counts.groups].bits = 0
        parts.waiting[counts.waiting].peek = counts.peeks
        parts.waiting[counts.waiting].group = counts.groups
        parts.strs[counts.strs] = { offset: counts.bytes, len: Runtime::PEEK_SIZE }
        Counts.new(counts.units, counts.strs + 1, counts.bytes + Runtime::PEEK_SIZE, counts.sets, counts.ranges,
                   counts.peeks + 1, counts.warnings, counts.groups + 1, counts.waiting + 1, counts.places)
      end

      # The set of the codes `set`, which is not empty, as its ranges in the
      # order of the codes, written from the last by the highest bits.
      #
      # @kikyo no_arena
      #: (Parts parts, Counts counts, FirstBytes::byte_set set) -> Counts
      def put_set(parts, counts, set)
        low = set & ASCII
        high = set.anybits?(HIGH)
        joined = high && low.anybits?(1 << 0x7F)
        runs = (low & ((low >> 1) ^ ASCII)).to_s(2).count('1')
        runs += 1 if high && !joined
        last = counts.ranges + (2 * runs)
        at = last
        if high && !joined
          at -= 2
          parts.ranges[at] = 0x80
          parts.ranges[at + 1] = CodeRanges::MAX_CODE
        end
        rest = low
        until rest.zero?
          top = rest.bit_length - 1
          first = ((rest ^ ASCII) & (ASCII >> (0x80 - top))).bit_length
          at -= 2
          parts.ranges[at] = first
          parts.ranges[at + 1] = joined ? CodeRanges::MAX_CODE : top
          joined = false
          rest &= ASCII >> (0x80 - first)
        end
        parts.set_ends[counts.sets] = last
        Counts.new(counts.units, counts.strs, counts.bytes, counts.sets + 1, last, counts.peeks, counts.warnings, counts.groups,
                   counts.waiting, counts.places)
      end
    end
  end
end
