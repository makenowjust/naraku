# frozen_string_literal: true

module Naraku
  class Compiler
    # The memo locations of the IR: the blocks whose terminator pushes a
    # choice (a split of two branches or more, the head of a repetition),
    # with their dependencies (`ink_memo_dep_t`): the information that the
    # keys of a location, besides the location and the position, or their
    # records, depend on. The matching from a location depends on nothing
    # else, so that a matching that reaches a key again fails there, as it
    # did the first time.
    #
    # The keys depend on the repetitions whose ends the matching from the
    # location reaches: those around it (in its lookaround, if any), and the
    # one it is the head of.
    #
    # - The number of the iterations, if the repetition has a lower or an
    #   upper bound: below the upper bound (the matching is in an iteration,
    #   or at the head before one), or up to the lower one without an upper
    #   bound (more iterations are as many as it; at the head, there are
    #   always as many, and the keys do not depend on the number).
    #
    #   At a location whose records are only failures (out of the atomic
    #   groups and the lookarounds, without groups), the dependency on the
    #   number of one repetition with an upper bound, the one that saves the
    #   most keys, is on the number of the iterations left (`REMAINING`).
    #   Under the lower bound, each number stays a key. From the lower bound
    #   on, the matching from the location fails with fewer iterations left if
    #   it fails with more: the ways it may go with fewer are among those with
    #   more, as the repetition may end after each iteration from there. So
    #   these numbers are one key, whose record is the most iterations left
    #   with which the matching failed (in the bits of the upper bound minus
    #   the lower bound). At the head of the repetition, the number is never
    #   under the lower bound.
    # - If the repetition checks its iterations for emptiness: whether the
    #   current iteration began at the position (the check reads it), around
    #   the location. If the contents may set a group, the check also reads
    #   the groups when the iterations began: the location is not memoized
    #   while the iteration (or, at its head, the previous one) began at the
    #   position.
    # - The values of the groups that the back references and the conditions
    #   after the location read (where a group is entered, when it is not
    #   set: the value it gets at its end).
    #
    # In an atomic group or a lookaround, the matching from a location may go
    # to the end of the atomic group, or of the lookaround, and the record
    # tells which (`ink_memo_location_t`): the records also depend on the
    # atomic groups around the location, in its lookaround, if any (from the
    # outermost), and the location has the lookaround, and whether the record
    # also has the groups that the matching from the location set (in a
    # positive lookaround whose contents may set a group).
    #
    # A pattern with an absence operator (anywhere: in a lookaround, in a
    # subroutine, read forward or backward) has no memo locations. In the
    # other patterns, a location is not memoized (for now) in a positive
    # lookaround whose contents may make a call or in a subroutine (of a call
    # that recurses: the others are expanded, see `InlinedCalls`), where the
    # matching from it depends on more, nor in a pattern that reads the
    # groups at a depth of the calls (a back reference or a condition with a
    # level), nor if it depends on more than `MAX_GROUPS_OF_LOCATION` groups.
    class MemoLocations # :nodoc:
      # The kinds of the dependencies (`ink_memo_dep_kind_t`).
      COUNT = 0
      EMPTY = 1
      EMPTY_SKIP = 2
      ATOMIC = 3
      GROUP = 4
      REMAINING = 5

      # The regions in which no location is memoized.
      UNMEMOIZED = %i[subroutine].freeze

      # The most keys of a location for each position: a location with more
      # is not memoized.
      MAX_KEYS_OF_LOCATION = 1 << 20

      # The most groups that the keys of a location depend on
      # (`INK_MEMO_MAX_GROUPS`).
      MAX_GROUPS_OF_LOCATION = 16

      # The back references, by the kinds of their operations.
      BACK_REFS = %i[back_ref back_ref_back back_ref_fold back_ref_fold_back].freeze

      # The number of the keys of a location of the dependencies `deps` in the
      # lookaround `look` (or `nil`), with the repetitions `repeats` (of the
      # IR), for each position: the bits that the location takes in the memo
      # table for each value of its groups (`ink_memo_location_t`). Those are
      # the keys of the dependencies times the bits of a value (the atomic
      # groups, the location, and the end of the lookaround). A dependency on
      # the iterations left takes a bit for each number under the lower bound
      # that it keeps, and the bits of the most iterations left.
      def self.keys(deps, look, repeats)
        empty = deps.count { it[0] == EMPTY }
        values = deps.count { it[0] == ATOMIC } + 1 + (look ? 1 : 0)
        words = values.bit_length
        if (remaining = deps.find { it[0] == REMAINING })
          min, max, = repeats[remaining[1]]
          words = remaining[2] - 1 + (max - min).bit_length
        end
        deps.select { it[0] == COUNT }.reduce((empty + 1) * words) { |n, dep| n * dep[2] }
      end

      def initialize(ir)
        @ir = ir
      end

      # The dependencies of each memo location (`[kind, index, radix]`), its
      # lookaround (or `nil`), and whether its record has the groups set, by
      # its block: none in a pattern with an absence operator.
      def locations
        return {} if @ir.num_shortest_matches.positive? || reads_levels?

        reads = groups_read
        result = {}
        @ir.blocks.each_with_index do |block, i|
          term = block.term
          next unless choice?(term)

          head = term[0] == :repeat ? term[1] : nil
          location = location_of(block.region, head)
          next unless location

          groups = numbers_of(@ir.successors(term).map { reads[it] }.reduce(0, :|))
          next if groups.size > MAX_GROUPS_OF_LOCATION

          deps = location[0]
          count_left(deps, head) if location[1].nil? && groups.empty? && deps.none? { it[0] == ATOMIC }
          next unless MemoLocations.keys(deps, location[1], @ir.repeats) <= MAX_KEYS_OF_LOCATION

          deps.concat(groups.map { [GROUP, it, 0] })
          result[i] = location
        end
        result
      end

      # Whether a memo location of `locations` is in a lookbehind, where the
      # matching may reach it before the position where it began.
      def backward?(locations)
        locations.each_key.any? do |i|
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

      # The dependencies of a location in `region`, the head of the
      # repetition `head` (or `nil`), its lookaround and whether its record
      # has the groups set, or `nil` if it is not memoized.
      def location_of(region, head)
        deps = []
        atomics = []
        if head
          deps << count_dep(head, head: true)
          deps << [EMPTY_SKIP, head, 1] if @ir.repeats[head][2] && @ir.repeat_sets_groups[head]
        end
        while region
          r = @ir.regions[region]
          case r.kind
          when *UNMEMOIZED then return nil
          when :lookaround
            positive, sets_groups, calls = @ir.looks[r.data]
            return nil if positive && calls

            return [deps.compact + atomics, r.data, positive && sets_groups]
          when :atomic then atomics.unshift([ATOMIC, r.data, 0])
          when :repeat
            k = r.data
            deps << count_dep(k)
            deps << [@ir.repeat_sets_groups[k] ? EMPTY_SKIP : EMPTY, k, 1] if @ir.repeats[k][2]
          end
          region = r.parent
        end
        [deps.compact + atomics, nil, false]
      end

      # The numbers of the bits of `bits`.
      def numbers_of(bits)
        (0...bits.bit_length).select { bits[it] == 1 }
      end

      # Makes one dependency on the number of the iterations of a repetition
      # with an upper bound a dependency on the iterations left (`REMAINING`),
      # at a location whose records are only failures, the head of the
      # repetition `head` (or `nil`): the one that saves the most keys, if
      # any does. The dependency keeps the numbers under the lower bound
      # (`radix - 1` of them), but at the head, where there are none.
      def count_left(deps, head)
        best = nil
        deps.each_with_index do |dep, i|
          next unless dep[0] == COUNT

          min, max, = @ir.repeats[dep[1]]
          next unless max && max > min

          kept = dep[1] == head ? 0 : min
          keys = kept + (max - min).bit_length
          next unless keys < dep[2] && (best.nil? || dep[2] * best[2] > deps[best[0]][2] * keys)

          best = [i, kept, keys]
        end
        return unless best

        deps[best[0]] = [REMAINING, deps[best[0]][1], best[1] + 1]
      end

      # The dependency on the number of the iterations of the repetition `k`
      # (at its head if `head`), or `nil` if the keys do not depend on it. In
      # an iteration, or at the head before one, the number is below the
      # upper bound. Without an upper bound, the numbers from the lower bound
      # are one: at the head, the number is always one of them.
      def count_dep(k, head: false)
        min, max, = @ir.repeats[k]
        return [COUNT, k, [max, 1].max] if max
        return nil if min.zero? || head

        [COUNT, k, min + 1]
      end
    end
  end
end
