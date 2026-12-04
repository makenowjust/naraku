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
    # reaches: those around it, and the one it is the head of.
    #
    # - The number of the iterations, if the repetition has a lower or an
    #   upper bound: up to the upper bound, or up to the lower one without an
    #   upper bound (more iterations are as many as it).
    # - If the repetition checks its iterations for emptiness: whether the
    #   current iteration began at the position (the check reads it), around
    #   the point. If the contents may set a group, the check also reads the
    #   groups when the iterations began: the point is not memoized while the
    #   iteration (or, at its head, the previous one) began at the position.
    #
    # A point is not memoized (for now) in an atomic group, a lookaround, the
    # X of an absence operator or a subroutine of a call, where the matching
    # from it depends on more, nor in a pattern whose matching reads the
    # groups (a back reference, a condition).
    class MemoPoints
      # The kinds of the parts (`ink_memo_kind_t`).
      COUNT = 0
      EMPTY = 1
      EMPTY_SKIP = 2

      # The regions in which no point is memoized.
      UNMEMOIZED = %i[atomic lookaround absence subroutine].freeze

      # The most keys of a point for each position: a point with more is not
      # memoized.
      MAX_KEYS_OF_POINT = 1 << 20

      # The number of the keys of a point of the parts `parts`, for each
      # position.
      def self.keys(parts)
        empty = parts.count { it[0] == EMPTY }
        parts.select { it[0] == COUNT }.reduce(empty + 1) { |n, part| n * part[2] }
      end

      def initialize(ir)
        @ir = ir
      end

      # The parts of the key of each memo point (`[kind, repeat, radix]`), by
      # its block.
      def points
        return {} if reads_groups?

        result = {}
        @ir.blocks.each_with_index do |block, i|
          term = block.term
          next unless choice?(term)

          parts = parts_of(block.region, term[0] == :repeat ? term[1] : nil)
          result[i] = parts if parts && MemoPoints.keys(parts) <= MAX_KEYS_OF_POINT
        end
        result
      end

      private

      def choice?(term) = (term[0] == :split && term[1].size >= 2) || term[0] == :repeat

      # Whether the matching reads the groups: a back reference, or a
      # condition.
      def reads_groups?
        @ir.blocks.any? do |block|
          block.ops.any? { it[0].start_with?('back_ref') } || %i[if_set if_set_level].include?(block.term[0])
        end
      end

      # The parts of the key of a point in `region`, the head of the
      # repetition `head` (or `nil`), or `nil` if it is not memoized.
      def parts_of(region, head)
        parts = []
        if head
          parts << count_part(head)
          parts << [EMPTY_SKIP, head, 1] if @ir.repeats[head][2] && @ir.repeat_sets_groups[head]
        end
        while region
          r = @ir.regions[region]
          return nil if UNMEMOIZED.include?(r.kind)

          if r.kind == :repeat
            k = r.data
            parts << count_part(k)
            parts << [@ir.repeat_sets_groups[k] ? EMPTY_SKIP : EMPTY, k, 1] if @ir.repeats[k][2]
          end
          region = r.parent
        end
        parts.compact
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
