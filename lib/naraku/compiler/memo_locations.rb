# frozen_string_literal: true

module Naraku
  class Compiler
    # The memo locations of the IR: the places where the ways of the
    # matching meet, with their dependencies (`ink_memo_dep_t`): the
    # information that the keys of a location, besides the location and the
    # position, or their records, depend on. The matching from a location
    # depends on nothing else, so that a matching that reaches a key again
    # fails there, as it did the first time.
    #
    # A location is at the beginning of a block that the matching may reach
    # in more than one way (a merge): the join of an alternation or of a
    # condition, the head of a loop (entered, and gone back to after each
    # iteration), the block after a call (where each return goes). Two ways
    # of the matching that reach a block at the same position meet there,
    # with the same key if their dependencies have the same values. Any
    # other block has one way in: the matching from a key goes through it at
    # most once before it reaches the next locations, and every loop passes
    # through its head. So a matching that does not go on from a key it
    # reached before takes a time bounded by the keys of the positions times
    # the blocks.
    #
    # The exit of a counted repetition is a merge if the end of an iteration
    # goes to it (an iteration that ends where it began ends a repetition
    # that checks its iterations for emptiness), or if the head goes to it
    # with more than one number of the iterations (up to an upper bound above
    # the lower one), which the keys after it do not depend on. Otherwise the
    # head goes to it from each of its own keys once: without an upper bound,
    # those do not depend on the number. The number taken as `radix - 1` from
    # there grows at the end of an iteration, which goes to the head, a
    # merge. The head is a location between the lower and the upper bound
    # (the instruction of the head visits the memo table then): below the
    # lower bound, the matching reaches it from the end of the iteration
    # before (or from the beginning) alone, with one more iteration each
    # time, and at the upper bound it goes to the exit. So the head of a
    # repetition whose bounds are the same is not a location.
    #
    # A merge from which the matching cannot fail (its operations never
    # fail, and it goes to the match without a choice) is not a location:
    # the matching reaches it once. A merge that only goes to another block
    # has its location at the beginning of the block where the matching goes
    # on (`IR#through`), with nothing in between.
    #
    # The matching may also reach a block that is not a merge with the same
    # key from two keys of the location before it: after a read, no
    # iteration around it began at the position, whether one did before it or
    # not (`EMPTY`), and the reads of a grapheme cluster (`\X`) from two
    # positions in it end at the same one, as those of a back reference may
    # (with which `linear_time?` is false). Such a block is not a location:
    # the matching reaches each key of the location before it once, and from
    # each, goes through the block at most once, so it reaches the block at
    # most as many times as that location has keys.
    #
    # The dependencies of a location are those where its block begins (it
    # may begin in an atomic group or a lookaround that its operations
    # leave). The keys depend on the repetitions whose ends the matching from
    # the location reaches: those around it (in its lookaround, if any), and
    # the one it is the head of.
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
    # - The values of the groups that the back references after the location
    #   read (where a group is entered, when it is not set: the value it gets
    #   at its end).
    # - Whether each group that the conditions (without a level) after the
    #   location test is set (`GROUP_SET`), if the keys do not depend on its
    #   value: a condition reads only that, and a group is set at a condition
    #   as it was at the location unless the matching from the location
    #   entered it, which then tells whether it is. A bit for each group, not
    #   one for the groups of a name that a condition tests together: in one
    #   of them, entered (not set), the condition tests whether the others
    #   are, which a bit of all of them does not tell.
    #
    # The keys also depend on the groups that the checks of the empty
    # iterations after the location may compare: those that an iteration may
    # set, of each repetition that checks its iterations for emptiness and may
    # set a group, whose end the matching from the location may reach (around
    # the location or after it). An iteration that ends where it began goes on
    # to the next one if it changed a group from its value when the iterations
    # at the position, one after another, began; and the first of them may
    # begin after the location with the values of the groups at the location:
    # the first iteration of a repetition after it, or the next iteration of
    # one around it.
    #
    # - A group set only out of the lookarounds and the subroutines, where the
    #   matching moves forward in the frame of the depth 0, ends at the
    #   position or before it if it is set, and begins there or before it if
    #   it is entered (its value at its end), while an empty iteration after
    #   the location sets it to the empty range where the iteration is, at
    #   the position or after it. So the values are the same only where the
    #   iteration is at the position, and the group is empty there: the keys
    #   depend on whether it is (`GROUP_EMPTY`).
    # - The keys depend on the value of another group (set in a lookaround,
    #   which may have set it ahead of the position, or in a subroutine), as
    #   on that of a group that a back reference reads.
    #
    # The value of a group that the matching has entered at the depth of the
    # calls of the location, and not left, is that of the group not set (where
    # it was entered), unless a call in the group set it at a deeper depth
    # (the group is in a subroutine): then its value is the one that the call
    # gave it, and the matching from the location reads that, and at the end
    # of the group, where it was entered at the depth of the location, which
    # the value does not tell. So the keys of a location in a group in a
    # subroutine (entered at the depth of the location, whose end the
    # matching from the location may reach, in its lookaround, if any) whose
    # value they depend on also depend on where it was entered
    # (`GROUP_ENTERED`). The registers of the deeper depths are set by the
    # calls from the location before they are read: a call enters each group
    # that it leaves, and begins each repetition, atomic group and lookaround
    # that it ends.
    #
    # In an atomic group or a lookaround, the matching from a location may go
    # to the end of the atomic group, or of the lookaround, and the record
    # tells which (`ink_memo_location_t`): the records also depend on the
    # atomic groups around the location, in its lookaround, if any (from the
    # outermost), and the location has the lookaround, and whether the record
    # also has the groups that the matching from the location set (in a
    # positive lookaround whose contents may set a group): their ranges at the
    # end of the lookaround, but for a group set last at its end at the depth
    # of the location, entered there before the location, where it was
    # entered at the location instead of its start (its end, backward), even
    # if a call set the group in between (see `ink_memo_settle`). The other
    # registers that the matching from the location sets, at its depth in the
    # lookaround and deeper, are set again before the matching after the
    # lookaround reads them.
    #
    # No location is memoized in the shortest match of an absence operator
    # `(?~X)` (in X, or in the loop that reads X from each position in turn,
    # also in a lookaround or another structure there): the matching there
    # records the nearest end of a match of X in the registers of the shortest
    # match, which are not in the trail, and cuts the choices of the shortest
    # match where X matches the empty string. The matching from a location
    # before the shortest match goes through it all, and fails back to the
    # ranges with the registers as at its beginning, but those of the shortest
    # match: the nearest end, which depends on the position and the groups
    # that X reads (as those of a back reference, the keys of the location
    # depend on their values), and the others, which it sets before they are
    # read. The ranges are a loop of a character whose iterations stay nearer
    # than the nearest end (by the distances from where the shortest match
    # began, on the side of the matching: nearer is before it, or after it
    # backward), the only register of the shortest match that the matching
    # from the head of the loop reads before it begins the shortest match
    # again: the keys of the head also depend on the nearest end
    # (`NEAREST_END`, a value of the key, as those of a group). Where the
    # matching finds the nearest end does not change it, nor these keys.
    #
    # A location is not memoized in a subroutine (of a call that recurses: the
    # others are expanded, see `InlinedCalls`) out of the lookarounds in it:
    # the matching from it returns to the caller, whose frame and place the
    # keys do not tell. In a lookaround in a subroutine, the matching from a
    # location ends at the end of the lookaround, before the subroutine
    # returns, and reads the registers of the frame of the call as the
    # matching at the top level reads its own: the location is memoized there,
    # as in a lookaround whose contents make calls. A location is not memoized
    # in a pattern that reads the groups at a depth of the calls (a back
    # reference or a condition with a level), which the keys do not tell; nor
    # if its keys depend on the values of more than `MAX_GROUPS_OF_LOCATION`
    # groups (where a group was entered counts as one more, and so does the
    # nearest end of a shortest match).
    class MemoLocations # :nodoc:
      # The kinds of the dependencies (`ink_memo_dep_kind_t`).
      COUNT = 0
      EMPTY = 1
      EMPTY_SKIP = 2
      ATOMIC = 3
      GROUP = 4
      REMAINING = 5
      GROUP_EMPTY = 6
      GROUP_SET = 7
      GROUP_ENTERED = 8
      NEAREST_END = 9

      # The kinds of the dependencies that make the keys of a location `radix`
      # times as many: the number of the iterations, and the bits (`radix` 2).
      RADIX_KINDS = [COUNT, GROUP_EMPTY, GROUP_SET].freeze

      # The operations that set a group.
      CAPTURES = [IR::CaptureBegin, IR::CaptureEnd, IR::CaptureEndBack].freeze

      # The regions in which no location is memoized, but those in the
      # lookarounds in them.
      UNMEMOIZED = [IR::SubroutineRegion].freeze

      # The most keys of a location for each position: a location with more
      # is not memoized.
      MAX_KEYS_OF_LOCATION = 1 << 20

      # The most groups that the keys of a location depend on by their values
      # (`INK_MEMO_MAX_GROUPS`), with one more for each where a group was
      # entered, and for the nearest end of a shortest match.
      MAX_GROUPS_OF_LOCATION = 16

      # The back references without a level, by the classes of their
      # operations.
      BACK_REFS = [IR::BackRef, IR::BackRefBack, IR::BackRefFold, IR::BackRefFoldBack].freeze

      # The back references with a level.
      LEVEL_BACK_REFS = [IR::BackRefLevel, IR::BackRefLevelBack, IR::BackRefLevelFold, IR::BackRefLevelFoldBack].freeze

      # The operations that never fail.
      SURE_OPS = [
        IR::CaptureBegin, IR::CaptureEnd, IR::CaptureEndBack, IR::Keep, IR::AtomicBegin, IR::AtomicEnd,
        IR::RepeatInit, IR::LookBegin, IR::LookEnd
      ].freeze

      # The number of the keys of a location of the dependencies `deps` in the
      # lookaround `look` (or `nil`), with the repetitions `repeats` (of the
      # IR), for each position: the bits that the location takes in the memo
      # table for each value of its groups (`ink_memo_location_t`). Those are
      # the keys of the dependencies (each value of a number of the iterations
      # and of a bit, and each number of the repetitions whose iteration began
      # at the position) times the bits of a value (the atomic groups, the
      # location, and the end of the lookaround). A dependency on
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
        deps.select { RADIX_KINDS.include?(it[0]) }.reduce((empty + 1) * words) { |n, dep| n * dep[2] }
      end

      def initialize(ir)
        @ir = ir
        # The regions of the atomic groups and of the lookarounds, by their
        # indices.
        @atomic_regions = {}
        @look_regions = {}
        # The heads of the loops of the ranges of the absence operators, and
        # their shortest matches.
        @range_heads = {}
        ir.regions.each_with_index do |region, i|
          case (kind = region.kind)
          when IR::AtomicRegion then @atomic_regions[kind.atomic] = i
          when IR::LookaroundRegion then @look_regions[kind.look] = i
          when IR::LoopRegion then @range_heads[region.entry] = kind.shortest_match if kind.shortest_match
          end
        end
      end

      # The blocks at whose beginnings the memo locations are, as the keys of
      # a hash, whether they are memoized or not: the merges, but those from
      # which the matching cannot fail and the heads of the repetitions whose
      # bounds are the same, each at the block where the matching from it
      # goes on first.
      def places
        @places ||= begin
          incoming = Array.new(@ir.blocks.size, 0)
          @ir.blocks.each { |block| ways_out(block.term).each { incoming[it] += 1 } }
          sure = {}
          @ir.blocks.each_index.with_object({}) do |i, places|
            next unless incoming[i] >= 2 && !sure_to_match?(i, sure) && !fixed_head?(@ir.blocks[i].term)

            places[@ir.through(i)] = true
          end
        end
      end

      # The dependencies of each memo location (`[kind, index, radix]`), its
      # lookaround (or `nil`), and whether its record has the groups set, by
      # its block (of `places`).
      def locations
        return {} if reads_levels?

        reads = groups_read
        tested = groups_tested
        compared = groups_compared
        forward = groups_set_forward
        called = groups_set_in_subroutines
        places.each_key.with_object({}) do |i, result|
          next if in_shortest_match?(i)

          term = @ir.blocks[i].term
          head = term.is_a?(IR::Repeat) ? term.repeat : nil
          location = location_of(start_region(i), head)
          next unless location

          values = reads[i] | (compared[i] & ~forward)
          groups = numbers_of(values)
          entered = numbers_of(values & called & groups_open(i))
          nearest = @range_heads.key?(i) ? [[NEAREST_END, @range_heads[i], 0]] : []
          next if groups.size + entered.size + nearest.size > MAX_GROUPS_OF_LOCATION

          deps = location[0]
          deps.concat(numbers_of(compared[i] & forward & ~values).map { [GROUP_EMPTY, it, 2] })
          deps.concat(numbers_of(tested[i] & ~values).map { [GROUP_SET, it, 2] })
          by_values = !groups.empty? || !nearest.empty?
          count_left(deps, head) if location[1].nil? && !by_values && deps.none? { it[0] == ATOMIC }
          next unless MemoLocations.keys(deps, location[1], @ir.repeats) <= MAX_KEYS_OF_LOCATION

          deps.concat(groups.map { [GROUP, it, 0] })
          deps.concat(entered.map { [GROUP_ENTERED, it, 0] })
          deps.concat(nearest)
          result[i] = location
        end
      end

      # Whether a memo location of `locations` is in a lookbehind, where the
      # matching may reach it before the position where it began.
      def backward?(locations)
        locations.each_key.any? do |i|
          region = start_region(i)
          found = false
          while region && !found
            r = @ir.regions[region]
            found = r.kind.is_a?(IR::LookaroundRegion) && @ir.looks[r.kind.look][2]
            region = r.parent
          end
          found
        end
      end

      private

      # The blocks that the matching goes to from a terminator, each once for
      # each way it may take there that the keys of the block do not tell
      # apart: the block after a call also from the return, the exit of a
      # repetition twice from its head if it has an upper bound above its
      # lower one (the head goes to it with each number between them), and
      # from the end of an iteration only if the repetition checks its
      # iterations for emptiness.
      def ways_out(term)
        case term
        when IR::Repeat
          min, max, = @ir.repeats[term.repeat]
          max && max > min ? [term.body, term.exit, term.exit] : [term.body, term.exit]
        when IR::RepeatEnd then @ir.repeats[term.repeat][2] ? [term.head, term.exit] : [term.head]
        when IR::Call then [*@ir.successors(term), term.after]
        else @ir.successors(term)
        end
      end

      # Whether a terminator is the head of a repetition whose bounds are the
      # same, which never visits the memo table.
      def fixed_head?(term)
        term.is_a?(IR::Repeat) && @ir.repeats[term.repeat][0] == @ir.repeats[term.repeat][1]
      end

      # Whether the matching from the block `i` cannot fail: its operations
      # never fail, and it goes to the match without a choice (`sure` holds
      # the blocks known).
      def sure_to_match?(i, sure)
        return sure[i] if sure.key?(i)

        # A loop of the blocks that only go to another does not match.
        sure[i] = false
        block = @ir.blocks[i]
        term = block.term
        sure[i] = block.ops.all? { SURE_OPS.include?(it.class) } &&
                  (term.is_a?(IR::Match) || (term.is_a?(IR::Goto) && sure_to_match?(term.block, sure)))
      end

      # Whether the block `i` is in the shortest match of an absence operator
      # (in X, or the loop that reads X from each position in turn), around it
      # or in a lookaround or another structure in it.
      def in_shortest_match?(i)
        region = start_region(i)
        region = @ir.regions[region].parent while region && !@ir.regions[region].kind.is_a?(IR::ShortestMatchRegion)
        !region.nil?
      end

      # The region where the block `i` begins: that of its terminator, before
      # the operations that leave or enter an atomic group or a positive
      # lookaround (a group adds no dependencies, and its region is not
      # followed).
      def start_region(i)
        block = @ir.blocks[i]
        block.ops.reverse_each.reduce(block.region) do |region, op|
          case op
          when IR::AtomicEnd then @atomic_regions.fetch(op.atomic)
          when IR::LookEnd then @look_regions.fetch(op.look)
          when IR::AtomicBegin then @ir.regions[@atomic_regions.fetch(op.atomic)].parent
          when IR::LookBegin then @ir.regions[@look_regions.fetch(op.look)].parent
          else region
          end
        end
      end

      # Whether the matching reads the groups at a depth of the calls: a back
      # reference or a condition with a level.
      def reads_levels?
        @ir.blocks.any? do |block|
          block.ops.any? { LEVEL_BACK_REFS.include?(it.class) } || block.term.is_a?(IR::IfSetLevel)
        end
      end

      # The groups whose values the matching from each block may read, as the
      # bits of an integer: those of the back references of the blocks it may
      # go to.
      def groups_read
        reach(@ir.blocks.map do |block|
          block.ops.reduce(0) do |acc, op|
            BACK_REFS.include?(op.class) ? @ir.group_lists[op.groups].reduce(acc) { |a, n| a | (1 << n) } : acc
          end
        end)
      end

      # The groups that the matching from each block may test whether they are
      # set, as the bits of an integer: those of the conditions (without a
      # level) of the blocks it may go to.
      def groups_tested
        reach(@ir.blocks.map { it.term.is_a?(IR::IfSet) ? 1 << it.term.group : 0 })
      end

      # The groups that the checks of the empty iterations after each block may
      # compare, as the bits of an integer: those that an iteration may set, of
      # each repetition that checks its iterations for emptiness and may set a
      # group, whose end the matching from the block may reach.
      def groups_compared
        sets = {}
        @ir.blocks.each do |block|
          term = block.term
          next unless term.is_a?(IR::Repeat) && checks_with_groups?(term.repeat)

          sets[term.repeat] = groups_set_from(term.body, term.repeat)
        end
        reach(@ir.blocks.map { it.term.is_a?(IR::RepeatEnd) ? sets.fetch(it.term.repeat, 0) : 0 })
      end

      # Whether the check of an empty iteration of the repetition `k` may
      # compare groups: it checks its iterations for emptiness, may set a
      # group, and has an upper bound above the lower one (with the same
      # bounds, each iteration ends under the lower bound, unchecked).
      def checks_with_groups?(k)
        min, max, checks_empty = @ir.repeats[k]
        checks_empty && @ir.repeat_sets_groups[k] && min != max
      end

      # The groups that the matching from the block `body` may set before the
      # end of an iteration of the repetition `k` (in the subroutines that it
      # calls too), as the bits of an integer: not in the negative
      # lookarounds, after which the groups are as before them.
      def groups_set_from(body, k)
        seen = { body => true }
        pending = [body]
        bits = 0
        until pending.empty?
          block = @ir.blocks[pending.pop]
          block.ops.each { bits |= 1 << it.group if CAPTURES.include?(it.class) }
          term = block.term
          next if term.is_a?(IR::RepeatEnd) && term.repeat == k

          successors = term.is_a?(IR::NegLook) ? [term.after] : @ir.successors(term)
          successors.each do |s|
            pending << s unless seen[s]
            seen[s] = true
          end
        end
        bits
      end

      # The groups set only out of the lookarounds and the subroutines, as the
      # bits of an integer: where the matching moves forward, in the frame of
      # the depth 0.
      def groups_set_forward
        @ir.regions.reduce((1 << (@ir.num_captures + 1)) - 1) do |bits, region|
          next bits unless region.kind.is_a?(IR::CaptureRegion)

          outer = region.parent
          outer = @ir.regions[outer].parent while outer && ![IR::LookaroundRegion, IR::SubroutineRegion].include?(@ir.regions[outer].kind.class)
          outer ? bits & ~(1 << region.kind.group) : bits
        end
      end

      # The groups that a call may set, as the bits of an integer: those in
      # the subroutines.
      def groups_set_in_subroutines
        @ir.regions.reduce(0) do |bits, region|
          next bits unless region.kind.is_a?(IR::CaptureRegion)

          outer = region.parent
          outer = @ir.regions[outer].parent while outer && !@ir.regions[outer].kind.is_a?(IR::SubroutineRegion)
          outer ? bits | (1 << region.kind.group) : bits
        end
      end

      # The groups entered and not left at the beginning of the block `i`, at
      # the depth of the calls where the matching is there, whose ends the
      # matching from it may reach (in its lookaround, if any), as the bits of
      # an integer: those around the block, but those that it enters, and
      # those that it leaves.
      def groups_open(i)
        bits = 0
        region = start_region(i)
        while region && ![IR::LookaroundRegion, IR::SubroutineRegion].include?(@ir.regions[region].kind.class)
          kind = @ir.regions[region].kind
          bits |= 1 << kind.group if kind.is_a?(IR::CaptureRegion)
          region = @ir.regions[region].parent
        end
        first = {}
        @ir.blocks[i].ops.each { first[it.group] ||= it if CAPTURES.include?(it.class) }
        first.reduce(bits) { |acc, (n, op)| op.is_a?(IR::CaptureBegin) ? acc & ~(1 << n) : acc | (1 << n) }
      end

      # The groups that the matching from each block may read, as the bits of
      # an integer, by those that the blocks read themselves (`own`): those of
      # the blocks it may go to (the least fixed point).
      def reach(own)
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
          case (kind = r.kind)
          when *UNMEMOIZED then return nil
          when IR::LookaroundRegion
            positive, sets_groups, = @ir.looks[kind.look]
            return [deps.compact + atomics, kind.look, positive && sets_groups]
          when IR::AtomicRegion then atomics.unshift([ATOMIC, kind.atomic, 0])
          when IR::RepeatRegion
            k = kind.repeat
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
