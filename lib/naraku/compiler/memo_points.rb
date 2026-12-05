# frozen_string_literal: true

module Naraku
  class Compiler
    # The memo points of the IR: the blocks whose terminator pushes a choice
    # (a split of two branches or more, the head of a repetition), with the
    # parts of their keys besides the point and the position
    # (`ink_memo_ctx_t`). The matching from a point depends on nothing else,
    # so that a matching that reaches a key again fails there, as it did the
    # first time.
    #
    # The parts are of the repetitions whose ends the matching from the point
    # reaches: those around it (in its lookaround, if any), and the one it is
    # the head of.
    #
    # - The number of the iterations, if the repetition has a lower or an
    #   upper bound: up to the upper bound, or up to the lower one without an
    #   upper bound (more iterations are as many as it).
    # - If the repetition checks its iterations for emptiness: whether the
    #   current iteration began at the position (the check reads it), around
    #   the point. If the contents may set a group, the check also reads the
    #   groups when the iterations began: the point is not memoized while the
    #   iteration (or, at its head, the previous one) began at the position.
    # - The values of the groups that the back references and the conditions
    #   after the point read (where a group is entered, when it is not set:
    #   the value it gets at its end).
    #
    # In an atomic group or a lookaround, the matching from a point may go to
    # the end of the atomic group, or of the lookaround, and the record tells
    # which (`ink_memo_point_t`): the parts also have the atomic groups around
    # the point, in its lookaround, if any (from the outermost), and the
    # point has the lookaround, and whether the record also has the groups
    # that the matching from the point set (in a positive lookaround whose
    # contents may set a group).
    #
    # A pattern with an absence operator (anywhere: in a lookaround, in a
    # subroutine, read forward or backward) has no memo points. In the other
    # patterns, a point is not memoized (for now) in a positive lookaround
    # whose contents may make a call or in a subroutine (of a call that
    # recurses: the others are expanded, see `InlinedCalls`), where the
    # matching from it depends on more, nor in a pattern that reads the
    # groups at a depth of the calls (a back reference or a condition with a
    # level), nor if it reads more than `MAX_GROUPS_OF_POINT` groups.
    class MemoPoints
      # The kinds of the parts (`ink_memo_kind_t`).
      COUNT = 0
      EMPTY = 1
      EMPTY_SKIP = 2
      ATOMIC = 3
      GROUP = 4

      # The regions in which no point is memoized.
      UNMEMOIZED = %i[subroutine].freeze

      # The most keys of a point for each position: a point with more is not
      # memoized.
      MAX_KEYS_OF_POINT = 1 << 20

      # The most groups whose values a key has (`INK_MEMO_MAX_GROUPS`).
      MAX_GROUPS_OF_POINT = 16

      # The back references, by the kinds of their operations.
      BACK_REFS = %i[back_ref back_ref_back back_ref_fold back_ref_fold_back].freeze

      # The number of the keys of a point of the parts `parts` in the
      # lookaround `look` (or `nil`), for each position: those of the parts,
      # times the bits of the values (the atomic groups, the point, and the
      # end of the lookaround), for each value of its groups.
      def self.keys(parts, look)
        empty = parts.count { it[0] == EMPTY }
        values = parts.count { it[0] == ATOMIC } + 1 + (look ? 1 : 0)
        parts.select { it[0] == COUNT }.reduce((empty + 1) * values.bit_length) { |n, part| n * part[2] }
      end

      def initialize(ir)
        @ir = ir
      end

      # The parts of the key of each memo point (`[kind, index, radix]`), its
      # lookaround (or `nil`), and whether its record has the groups set, by
      # its block: none in a pattern with an absence operator.
      def points
        return {} if @ir.num_absences.positive? || reads_levels?

        reads = groups_read
        result = {}
        @ir.blocks.each_with_index do |block, i|
          term = block.term
          next unless choice?(term)

          point = point_of(block.region, term[0] == :repeat ? term[1] : nil)
          next unless point && MemoPoints.keys(point[0], point[1]) <= MAX_KEYS_OF_POINT

          groups = numbers_of(@ir.successors(term).map { reads[it] }.reduce(0, :|))
          next if groups.size > MAX_GROUPS_OF_POINT

          point[0].concat(groups.map { [GROUP, it, 0] })
          result[i] = point
        end
        result
      end

      # Whether a memo point of `points` is in a lookbehind, where the
      # matching may reach it before the position where it began.
      def backward?(points)
        points.each_key.any? do |i|
          region = @ir.blocks[i].region
          found = false
          while region && !found
            r = @ir.regions[region]
            found = r.kind == :lookaround && @ir.looks[r.data][3]
            region = r.parent
          end
          found
        end
      end

      private

      def choice?(term) = (term[0] == :split && term[1].size >= 2) || term[0] == :repeat

      # Whether the matching reads the groups at a depth of the calls: a back
      # reference or a condition with a level.
      def reads_levels?
        @ir.blocks.any? do |block|
          block.ops.any? { it[0].start_with?('back_ref_level') } || block.term[0] == :if_set_level
        end
      end

      # The groups that the matching from each block may read, as the bits of
      # an integer: those of the back references and the conditions of the
      # blocks it may go to (the least fixed point).
      def groups_read
        own = @ir.blocks.map do |block|
          bits = block.ops.reduce(0) do |acc, op|
            BACK_REFS.include?(op[0]) ? @ir.group_lists[op[1]].reduce(acc) { |a, n| a | (1 << n) } : acc
          end
          block.term[0] == :if_set ? bits | (1 << block.term[1]) : bits
        end
        reads = own.dup
        loop do
          changed = false
          @ir.blocks.each_with_index.reverse_each do |block, i|
            bits = @ir.successors(block.term).reduce(own[i]) { |acc, s| acc | reads[s] }
            next if bits == reads[i]

            reads[i] = bits
            changed = true
          end
          break unless changed
        end
        reads
      end

      # The parts of the key of a point in `region`, the head of the
      # repetition `head` (or `nil`), its lookaround and whether its record
      # has the groups set, or `nil` if it is not memoized.
      def point_of(region, head)
        parts = []
        atomics = []
        if head
          parts << count_part(head)
          parts << [EMPTY_SKIP, head, 1] if @ir.repeats[head][2] && @ir.repeat_sets_groups[head]
        end
        while region
          r = @ir.regions[region]
          case r.kind
          when *UNMEMOIZED then return nil
          when :lookaround
            positive, sets_groups, calls = @ir.looks[r.data]
            return nil if positive && calls

            return [parts.compact + atomics, r.data, positive && sets_groups]
          when :atomic then atomics.unshift([ATOMIC, r.data, 0])
          when :repeat
            k = r.data
            parts << count_part(k)
            parts << [@ir.repeat_sets_groups[k] ? EMPTY_SKIP : EMPTY, k, 1] if @ir.repeats[k][2]
          end
          region = r.parent
        end
        [parts.compact + atomics, nil, false]
      end

      # The numbers of the bits of `bits`.
      def numbers_of(bits)
        (0...bits.bit_length).select { bits[it] == 1 }
      end

      # The part of the number of the iterations of the repetition `k`, or
      # `nil` without bounds.
      def count_part(k)
        min, max, = @ir.repeats[k]
        return nil if min.zero? && max.nil?

        [COUNT, k, (max || min) + 1]
      end
    end
  end
end
