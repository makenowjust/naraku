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
    # A location is not memoized in a subroutine (of a call that is not
    # expanded, see `InlinedCalls`; a subroutine calls those of the larger
    # groups in it that such calls call, see `Builder#build_call`, and no
    # call reaches a block out of the subroutines) out of the lookarounds in
    # it: the matching from it returns to the caller, whose frame and place
    # the keys do not tell. In a lookaround in a subroutine, the matching
    # from a location ends at the end of the lookaround, before the
    # subroutine returns, and reads the registers of the frame of the call as
    # the matching at the top level reads its own: the location is memoized
    # there, as in a lookaround whose contents make calls. A location is not
    # memoized in a pattern that reads the groups at a depth of the calls (a
    # back reference or a condition with a level), which the keys do not
    # tell; nor if its keys depend on the values of more than
    # `MAX_GROUPS_OF_LOCATION` groups (where a group was entered counts as
    # one more, and so does the nearest end of a shortest match).
    #
    # It is translated to C (kikyo/README.md).
    class MemoLocations # :nodoc:
      # @rbs!
      #   # A dependency (`ink_memo_dep_t`): its kind, the index of its
      #   # repetition, atomic group, group or shortest match, and its radix.
      #   %a{fields: kind index radix}
      #   type dep = [u32, usize, u64]
      #
      #   # A memo location: its dependencies, its lookaround (`nil` out of
      #   # the lookarounds), and whether its record has the groups set.
      #   %a{fields: deps look captures}
      #   type location = [Array[dep], usize?, bool]
      #
      #   # The dependency on the number of the iterations that saves the most
      #   # keys as one on the iterations left: its index in the dependencies,
      #   # the numbers under the lower bound that it keeps, and its keys.
      #   %a{fields: index kept keys}
      #   type count_left = [usize, u64, u64]
      #
      #   # Whether the matching from a block cannot fail, as far as
      #   # `sure_to_match?` knows.
      #   type sureness = :unknown | :sure | :unsure
      #
      #   # A word of a set of the groups (see `add_group`).
      #   %a{bits: 64}
      #   type group_word = Integer

      # The kinds of the dependencies (`ink_memo_dep_kind_t`).
      COUNT = 0 #: u32
      EMPTY = 1 #: u32
      EMPTY_SKIP = 2 #: u32
      ATOMIC = 3 #: u32
      GROUP = 4 #: u32
      REMAINING = 5 #: u32
      GROUP_EMPTY = 6 #: u32
      GROUP_SET = 7 #: u32
      GROUP_ENTERED = 8 #: u32
      NEAREST_END = 9 #: u32

      # The most keys of a location for each position (`1 << 20`): a location
      # with more is not memoized.
      MAX_KEYS_OF_LOCATION = 0x10_0000 #: u64

      # The most groups that the keys of a location depend on by their values
      # (`INK_MEMO_MAX_GROUPS`), with one more for each where a group was
      # entered, and for the nearest end of a shortest match.
      MAX_GROUPS_OF_LOCATION = 16 #: usize

      # The most dependencies on the bits of the groups (`GROUP_EMPTY` and
      # `GROUP_SET`) of a location with no more than `MAX_KEYS_OF_LOCATION`
      # keys: each makes the keys twice as many.
      MAX_GROUP_BITS_OF_LOCATION = 20 #: usize

      # The bits of a word of a set of the groups.
      WORD_BITS = 64 #: usize

      # The most groups of the sets of the groups after each block that
      # `locations` reads (`reach`): of the values, one more than
      # `MAX_GROUPS_OF_LOCATION` (which tells that there are too many); of
      # the bits, one more than `MAX_GROUP_BITS_OF_LOCATION`, besides those of
      # the values, which are not bits.
      MAX_VALUE_GROUPS = MAX_GROUPS_OF_LOCATION + 1 #: usize
      MAX_BIT_GROUPS = MAX_GROUP_BITS_OF_LOCATION + 1 + MAX_GROUPS_OF_LOCATION #: usize

      # @rbs @ir: IR
      # @rbs @atomic_regions: Array[usize]
      # @rbs @look_regions: Array[usize]
      # @rbs @range_heads: Array[usize?]
      # @rbs @successors: Array[Array[usize]]

      # The blocks at whose beginnings the memo locations are, as the keys of
      # a hash, whether they are memoized or not: the merges, but those from
      # which the matching cannot fail and the heads of the repetitions whose
      # bounds are the same, each at the block where the matching from it
      # goes on first.
      attr_reader :places #: Hash[usize, bool]

      # The number of the keys of a location of the dependencies `deps` in the
      # lookaround `look` (or `nil`), with the repetitions `repeats` (of the
      # IR), for each position: the bits that the location takes in the memo
      # table for each value of its groups (`ink_memo_location_t`). Those are
      # the keys of the dependencies (each value of a number of the iterations
      # and of a bit, and each number of the repetitions whose iteration began
      # at the position) times the bits of a value (the atomic groups, the
      # location, and the end of the lookaround). A dependency on
      # the iterations left takes a bit for each number under the lower bound
      # that it keeps, and the bits of the most iterations left. The product
      # stops once it is above `MAX_KEYS_OF_LOCATION`, as a location with more
      # keys is not memoized: the number is then above it, but not exact.
      #
      #: (Array[dep] deps, usize? look, Array[IR::repetition] repeats) -> u64
      def self.keys(deps, look, repeats)
        empty = 0 #: u64
        values = look.nil? ? 1 : 2 #: u64
        deps.each do |kind, _, _|
          empty += 1 if kind == EMPTY
          values += 1 if kind == ATOMIC
        end
        words = values.bit_length
        deps.each do |kind, k, radix|
          next unless kind == REMAINING

          # The repetition has an upper bound.
          min, max, = repeats[k]
          words = max.nil? ? radix - 1 : radix - 1 + (max - min).bit_length
          break
        end
        keys = (empty + 1) * words
        deps.each do |kind, _, radix|
          break if keys > MAX_KEYS_OF_LOCATION

          case kind
          # The numbers of the iterations, and the bits (`radix` 2), make the
          # keys `radix` times as many.
          when COUNT, GROUP_EMPTY, GROUP_SET then keys *= radix
          end
        end
        keys
      end

      #: (IR ir) -> void
      def initialize(ir)
        @ir = ir
        # The regions of the atomic groups and of the lookarounds, by their
        # indices.
        @atomic_regions = Array.new(ir.num_atomics, 0)
        @look_regions = Array.new(ir.looks.size, 0)
        # The shortest matches of the absence operators of the heads of the
        # loops of their ranges, by the blocks.
        @range_heads = Array.new(ir.blocks.size, nil)
        ir.regions.each_with_index do |region, i|
          kind = region.kind
          case kind
          when IR::AtomicRegion then @atomic_regions[kind.atomic] = i
          when IR::LookaroundRegion then @look_regions[kind.look] = i
          when IR::LoopRegion
            @range_heads[region.entry] = kind.shortest_match unless kind.shortest_match.nil?
          end
        end
        # The blocks that each block goes to.
        @successors = []
        ir.blocks.each { @successors << ir.successors(it.term) }
        @places = find_places
      end

      # The dependencies of each memo location, its lookaround (or `nil`),
      # and whether its record has the groups set, by its block (of
      # `places`).
      #
      #: () -> Hash[usize, location]
      def locations
        result = {} #: Hash[usize, location]
        return result if reads_levels?

        reads = groups_read
        tested = groups_tested
        forward = groups_set_forward
        compared = sets_compared
        compared_values = groups_compared(compared, forward, false, MAX_VALUE_GROUPS)
        compared_bits = groups_compared(compared, forward, true, MAX_BIT_GROUPS)
        called = groups_set_in_subroutines
        @places.each_key do |i|
          next if in_shortest_match?(i)

          term = @ir.blocks[i].term
          head = term.is_a?(IR::Repeat) ? term.repeat : nil #: usize?
          location = location_of(start_region(i), head)
          next if location.nil?

          deps, look, = location
          # The groups whose values the keys depend on (`values`): those read,
          # and those compared that are not set only forward.
          groups = [] #: Array[u32]
          merge_least(groups, reads[i], compared_values[i], MAX_VALUE_GROUPS)
          nearest = @range_heads[i]
          # The values that the keys depend on: of the groups, and the nearest
          # end of a shortest match.
          num_values = nearest.nil? ? groups.size : groups.size + 1
          next if num_values > MAX_GROUPS_OF_LOCATION

          entered = [] #: Array[usize]
          groups.each { entered << it if group?(called, it) && open?(i, it) }
          next if num_values + entered.size > MAX_GROUPS_OF_LOCATION

          # With more bits of the groups, the location has too many keys.
          bits = MAX_GROUP_BITS_OF_LOCATION
          emptied = least_but(compared_bits[i], groups, bits + 1)
          set = least_but(tested[i], groups, bits + 1)
          next if emptied.size + set.size > bits

          emptied.each { deps << [GROUP_EMPTY, it, 2] }
          set.each { deps << [GROUP_SET, it, 2] }
          count_left(deps, head) if look.nil? && num_values.zero? && deps.none? { |kind, _, _| kind == ATOMIC }
          next unless MemoLocations.keys(deps, look, @ir.repeats) <= MAX_KEYS_OF_LOCATION

          groups.each { deps << [GROUP, it, 0] }
          entered.each { deps << [GROUP_ENTERED, it, 0] }
          deps << [NEAREST_END, nearest, 0] unless nearest.nil?
          result[i] = location
        end
        reads.clear
        tested.clear
        forward.clear
        compared.clear
        compared_values.clear
        compared_bits.clear
        called.clear
        result
      end

      # Whether a memo location of `locations` is in a lookbehind, where the
      # matching may reach it before the position where it began.
      #
      #: (Hash[usize, location] locations) -> bool
      def backward?(locations)
        locations.each_key do |i|
          region = start_region(i)
          while region
            kind = @ir.regions[region].kind
            return true if kind.is_a?(IR::LookaroundRegion) && @ir.looks[kind.look][2]

            region = @ir.regions[region].parent
          end
        end
        false
      end

      private

      # The blocks of `places` (see there).
      #
      #: () -> Hash[usize, bool]
      def find_places
        incoming = Array.new(@ir.blocks.size, 0) #: Array[usize]
        @ir.blocks.each_with_index { |block, i| add_ways_out(block.term, @successors[i], incoming) }
        sure = Array.new(@ir.blocks.size, :unknown) #: Array[sureness]
        places = {} #: Hash[usize, bool]
        @ir.blocks.each_with_index do |block, i|
          next unless incoming[i] >= 2 && !sure_to_match?(i, sure) && !fixed_head?(block.term)

          places[@ir.through(i)] = true
        end
        places
      end

      # Counts the ways to the blocks that the matching goes to from a
      # terminator (whose blocks are `successors`) in `incoming`, each once
      # for each way it may take there that the keys of the block do not tell
      # apart: the block after a call also from the return, the exit of a
      # repetition twice from its head if it has an upper bound above its
      # lower one (the head goes to it with each number between them), and
      # from the end of an iteration only if the repetition checks its
      # iterations for emptiness.
      #
      #: (IR::term? term, Array[usize] successors, Array[usize] incoming) -> void
      def add_ways_out(term, successors, incoming)
        case term
        when IR::Repeat
          min, max, = @ir.repeats[term.repeat]
          incoming[term.body] += 1
          incoming[term.exit] += 1
          incoming[term.exit] += 1 if !max.nil? && max > min
        when IR::RepeatEnd
          incoming[term.head] += 1
          incoming[term.exit] += 1 if @ir.repeats[term.repeat][2]
        else
          successors.each { incoming[it] += 1 }
          incoming[term.after] += 1 if term.is_a?(IR::Call)
        end
      end

      # Whether a terminator is the head of a repetition whose bounds are the
      # same, which never visits the memo table.
      #
      #: (IR::term? term) -> bool
      def fixed_head?(term)
        return false unless term.is_a?(IR::Repeat)

        min, max, = @ir.repeats[term.repeat]
        !max.nil? && max == min
      end

      # Whether the matching from the block `i` cannot fail: its operations
      # never fail, and it goes to the match without a choice (`sure` holds
      # the blocks known). The blocks that only go to another on the way
      # there, up to the match or a block known, are known with it.
      #
      #: (usize i, Array[sureness] sure) -> bool
      def sure_to_match?(i, sure)
        path = [] #: Array[usize]
        block = i
        while sure[block] == :unknown
          # A loop of the blocks that only go to another does not match.
          sure[block] = :unsure
          path << block
          break unless @ir.blocks[block].ops.all? { sure_op?(it) }

          term = @ir.blocks[block].term
          sure[block] = :sure if term.is_a?(IR::Match)
          break unless term.is_a?(IR::Goto)

          block = term.block
        end
        found = sure[block] == :sure
        path.each { sure[it] = found ? :sure : :unsure }
        found
      end

      # Whether an operation never fails.
      #
      #: (IR::op op) -> bool
      def sure_op?(op)
        case op
        when IR::CaptureBegin, IR::CaptureEnd, IR::CaptureEndBack, IR::Keep, IR::AtomicBegin, IR::AtomicEnd,
             IR::RepeatInit, IR::LookBegin, IR::LookEnd
          true
        else false
        end
      end

      # Whether the block `i` is in the shortest match of an absence operator
      # (in X, or the loop that reads X from each position in turn), around it
      # or in a lookaround or another structure in it.
      #
      #: (usize i) -> bool
      def in_shortest_match?(i)
        region = start_region(i)
        while region
          return true if @ir.regions[region].kind.is_a?(IR::ShortestMatchRegion)

          region = @ir.regions[region].parent
        end
        false
      end

      # The region where the block `i` begins: that of its terminator, before
      # the operations that leave or enter an atomic group or a positive
      # lookaround (a group adds no dependencies, and its region is not
      # followed).
      #
      #: (usize i) -> usize?
      def start_region(i)
        ops = @ir.blocks[i].ops
        region = @ir.blocks[i].region
        ops.size.times do |k|
          op = ops[ops.size - 1 - k]
          case op
          when IR::AtomicEnd then region = @atomic_regions[op.atomic]
          when IR::LookEnd then region = @look_regions[op.look]
          when IR::AtomicBegin then region = @ir.regions[@atomic_regions[op.atomic]].parent
          when IR::LookBegin then region = @ir.regions[@look_regions[op.look]].parent
          end
        end
        region
      end

      # Whether the matching reads the groups at a depth of the calls: a back
      # reference or a condition with a level.
      #
      #: () -> bool
      def reads_levels?
        @ir.blocks.each do |block|
          return true if block.term.is_a?(IR::IfSetLevel)

          block.ops.each do |op|
            case op
            when IR::BackRefLevel, IR::BackRefLevelBack, IR::BackRefLevelFold, IR::BackRefLevelFoldBack then return true
            end
          end
        end
        false
      end

      # The groups whose values the matching from each block may read: those
      # of the back references of the blocks it may go to (the least
      # `MAX_VALUE_GROUPS` of them, `reach`).
      #
      #: () -> Array[Array[u32]]
      def groups_read
        own = [] #: Array[Array[u32]]
        @ir.blocks.each do |block|
          groups = [] #: Array[u32]
          block.ops.each do |op|
            case op
            when IR::BackRef, IR::BackRefBack, IR::BackRefFold, IR::BackRefFoldBack
              @ir.group_lists[op.groups].each { insert_least(groups, it, MAX_VALUE_GROUPS) }
            end
          end
          own << groups
        end
        reach(own, MAX_VALUE_GROUPS)
      end

      # The groups that the matching from each block may test whether they are
      # set: those of the conditions (without a level) of the blocks it may go
      # to (the least `MAX_BIT_GROUPS` of them, `reach`).
      #
      #: () -> Array[Array[u32]]
      def groups_tested
        own = [] #: Array[Array[u32]]
        @ir.blocks.each do |block|
          groups = [] #: Array[u32]
          term = block.term
          groups << term.group if term.is_a?(IR::IfSet)
          own << groups
        end
        reach(own, MAX_BIT_GROUPS)
      end

      # The groups that an iteration of each repetition may set, if it checks
      # its iterations for emptiness and may set a group (none for the
      # others), by the repetitions.
      #
      #: () -> Array[Array[group_word]]
      def sets_compared
        sets = [] #: Array[Array[group_word]]
        @ir.repeats.size.times { sets << no_groups }
        @ir.blocks.each do |block|
          term = block.term
          next unless term.is_a?(IR::Repeat) && checks_with_groups?(term.repeat)

          sets[term.repeat] = groups_set_from(term.body, term.repeat)
        end
        sets
      end

      # The groups that the checks of the empty iterations after each block may
      # compare: those that an iteration may set (`sets`, by the
      # repetitions), of each repetition whose end the matching from the block
      # may reach; of them, those of `forward` if `in_forward`, the others if
      # not, the least `most` (`reach`).
      #
      #: (Array[Array[group_word]] sets, Array[group_word] forward, bool in_forward, usize most) -> Array[Array[u32]]
      def groups_compared(sets, forward, in_forward, most)
        own = [] #: Array[Array[u32]]
        @ir.blocks.each do |block|
          groups = [] #: Array[u32]
          term = block.term
          if term.is_a?(IR::RepeatEnd)
            sets[term.repeat].each_with_index do |word, k|
              both = word & word_of(forward, k)
              add_numbers(groups, k, in_forward ? both : word ^ both, most)
            end
          end
          own << groups
        end
        reach(own, most)
      end

      # Whether the check of an empty iteration of the repetition `k` may
      # compare groups: it checks its iterations for emptiness, may set a
      # group, and has an upper bound above the lower one (with the same
      # bounds, each iteration ends under the lower bound, unchecked).
      #
      #: (usize k) -> bool
      def checks_with_groups?(k)
        min, max, checks_empty = @ir.repeats[k]
        checks_empty && @ir.repeat_sets_groups[k] && (max.nil? || max != min)
      end

      # The groups that the matching from the block `body` may set before the
      # end of an iteration of the repetition `k` (in the subroutines that it
      # calls too): not in the negative lookarounds, after which the groups
      # are as before them.
      #
      #: (usize body, usize k) -> Array[group_word]
      def groups_set_from(body, k)
        seen = Set.new #: Set[usize]
        seen << body
        pending = [body] #: Array[usize]
        groups = no_groups
        until pending.empty?
          i = pending.pop
          @ir.blocks[i].ops.each do |op|
            case op
            when IR::CaptureBegin, IR::CaptureEnd, IR::CaptureEndBack then add_group(groups, op.group)
            end
          end
          term = @ir.blocks[i].term
          next if term.is_a?(IR::RepeatEnd) && term.repeat == k

          successors = term.is_a?(IR::NegLook) ? [term.after] : @successors[i] #: Array[usize]
          successors.each do |s|
            pending << s unless seen.include?(s)
            seen << s
          end
        end
        groups
      end

      # The groups set only out of the lookarounds and the subroutines: where
      # the matching moves forward, in the frame of the depth 0.
      #
      #: () -> Array[group_word]
      def groups_set_forward
        groups = no_groups
        (@ir.num_captures + 1).times { add_group(groups, it) }
        @ir.regions.each do |region|
          kind = region.kind
          next unless kind.is_a?(IR::CaptureRegion)

          outer = region.parent
          outer = @ir.regions[outer].parent while outer && !look_or_subroutine?(@ir.regions[outer].kind)
          delete_group(groups, kind.group) if outer
        end
        groups
      end

      # The groups that a call may set: those in the subroutines.
      #
      #: () -> Array[group_word]
      def groups_set_in_subroutines
        groups = no_groups
        @ir.regions.each do |region|
          kind = region.kind
          next unless kind.is_a?(IR::CaptureRegion)

          outer = region.parent
          outer = @ir.regions[outer].parent while outer && !@ir.regions[outer].kind.is_a?(IR::SubroutineRegion)
          add_group(groups, kind.group) if outer
        end
        groups
      end

      #: (IR::region_kind kind) -> bool
      def look_or_subroutine?(kind) = kind.is_a?(IR::LookaroundRegion) || kind.is_a?(IR::SubroutineRegion)

      # Whether the group `n` is entered and not left at the beginning of the
      # block `i`, at the depth of the calls where the matching is there, and
      # the matching from it may reach its end (in its lookaround, if any):
      # it is around the block, but the block enters it, or it leaves it (by
      # the first operation of the group in the block).
      #
      #: (usize i, usize n) -> bool
      def open?(i, n)
        @ir.blocks[i].ops.each do |op|
          case op
          when IR::CaptureBegin then return false if op.group == n
          when IR::CaptureEnd, IR::CaptureEndBack then return true if op.group == n
          end
        end
        region = start_region(i)
        while region && !look_or_subroutine?(@ir.regions[region].kind)
          kind = @ir.regions[region].kind
          return true if kind.is_a?(IR::CaptureRegion) && kind.group == n

          region = @ir.regions[region].parent
        end
        false
      end

      # The groups that the matching from each block may read, by those that
      # the blocks read themselves (`own`, the least `most` of them each, an
      # array for each block, which this changes): those of the blocks it may
      # go to (the least fixed point), the least `most` of them.
      #
      # The least of the groups after a block are the least of the least of
      # those of each block it goes to: as many of the groups as `locations`
      # reads take the memory of the blocks, where all of them would take that
      # of the blocks times the groups.
      #
      #: (Array[Array[u32]] own, usize most) -> Array[Array[u32]]
      def reach(own, most)
        merged = [] #: Array[u32]
        loop do
          changed = false
          @ir.blocks.size.times do |k|
            i = @ir.blocks.size - 1 - k
            @successors[i].each do |s|
              next if own[s].empty?

              merged.pop until merged.empty?
              merge_least(merged, own[i], own[s], most)
              next if merged == own[i]

              own[i].pop until own[i].empty?
              merged.each { own[i] << it }
              changed = true
            end
          end
          break unless changed
        end
        own
      end

      # The dependencies of a location in `region`, the head of the
      # repetition `head` (or `nil`), its lookaround and whether its record
      # has the groups set, or `nil` if it is not memoized.
      #
      #: (usize? region, usize? head) -> location?
      def location_of(region, head)
        deps = [] #: Array[dep]
        # The atomic groups around the location, from the innermost.
        atomics = [] #: Array[usize]
        if head
          add_count_dep(deps, head, true)
          deps << [EMPTY_SKIP, head, 1] if @ir.repeats[head][2] && @ir.repeat_sets_groups[head]
        end
        while region
          kind = @ir.regions[region].kind
          case kind
          when IR::SubroutineRegion then return nil
          when IR::LookaroundRegion
            positive, sets_groups, = @ir.looks[kind.look]
            add_atomic_deps(deps, atomics)
            return [deps, kind.look, positive && sets_groups]
          when IR::AtomicRegion then atomics << kind.atomic
          when IR::RepeatRegion
            k = kind.repeat
            add_count_dep(deps, k, false)
            deps << [@ir.repeat_sets_groups[k] ? EMPTY_SKIP : EMPTY, k, 1] if @ir.repeats[k][2]
          end
          region = @ir.regions[region].parent
        end
        add_atomic_deps(deps, atomics)
        [deps, nil, false]
      end

      # Adds the dependencies on the atomic groups `atomics` (from the
      # innermost) to `deps`, from the outermost.
      #
      #: (Array[dep] deps, Array[usize] atomics) -> void
      def add_atomic_deps(deps, atomics)
        atomics.size.times { deps << [ATOMIC, atomics[atomics.size - 1 - it], 0] }
      end

      # Makes one dependency on the number of the iterations of a repetition
      # with an upper bound a dependency on the iterations left (`REMAINING`),
      # at a location whose records are only failures, the head of the
      # repetition `head` (or `nil`): the one that saves the most keys, if
      # any does. The dependency keeps the numbers under the lower bound
      # (`radix - 1` of them), but at the head, where there are none.
      #
      #: (Array[dep] deps, usize? head) -> void
      def count_left(deps, head)
        best = nil #: count_left?
        deps.each_with_index do |dep, i|
          kind, k, radix = dep
          next unless kind == COUNT

          min, max, = @ir.repeats[k]
          next unless !max.nil? && max > min

          kept = !head.nil? && k == head ? 0 : min #: u64
          keys = kept + (max - min).bit_length
          next unless keys < radix && (best.nil? || radix * best[2] > deps[best[0]][2] * keys)

          best = [i, kept, keys]
        end
        return if best.nil?

        index, kept, = best
        deps[index] = [REMAINING, deps[index][1], kept + 1]
      end

      # Adds the dependency on the number of the iterations of the repetition
      # `k` (at its head if `head`) to `deps`, if the keys depend on it. In an
      # iteration, or at the head before one, the number is below the upper
      # bound. Without an upper bound, the numbers from the lower bound are
      # one: at the head, the number is always one of them.
      #
      #: (Array[dep] deps, usize k, bool head) -> void
      def add_count_dep(deps, k, head)
        min, max, = @ir.repeats[k]
        if max
          deps << [COUNT, k, [max, 1].max]
        elsif !min.zero? && !head
          deps << [COUNT, k, min + 1]
        end
      end

      # ----------------------------------------------------------------------
      # The sets of the groups: the group `n` is the bit `n % 64` of the word
      # `n / 64`, of as many words as the largest group in the set needs (or
      # more), as an Integer of Ruby has.
      # ----------------------------------------------------------------------

      # A set of no groups.
      #
      #: () -> Array[group_word]
      def no_groups = []

      #: (Array[group_word] groups, usize n) -> void
      def add_group(groups, n)
        groups << 0 while groups.size <= n / WORD_BITS
        groups[n / WORD_BITS] |= 1 << (n % WORD_BITS)
      end

      #: (Array[group_word] groups, usize n) -> void
      def delete_group(groups, n)
        return if groups.size <= n / WORD_BITS

        word = groups[n / WORD_BITS]
        groups[n / WORD_BITS] = word ^ (word & (1 << (n % WORD_BITS)))
      end

      # The word `k` of a set of the groups (0 past its words).
      #
      #: (Array[group_word] groups, usize k) -> group_word
      def word_of(groups, k) = k < groups.size ? groups[k] : 0

      # Whether the group `n` is in the set.
      #
      #: (Array[group_word] groups, usize n) -> bool
      def group?(groups, n) = word_of(groups, n / WORD_BITS).anybits?(1 << (n % WORD_BITS))

      # Adds the numbers of the groups of `word`, the word `k` of a set, to
      # `groups` (their numbers, from the least), while they are fewer than
      # `most`.
      #
      #: (Array[u32] groups, usize k, group_word word, usize most) -> void
      def add_numbers(groups, k, word, most)
        return if word.zero?

        WORD_BITS.times do |bit|
          break if groups.size >= most

          groups << ((k * WORD_BITS) + bit) if word.anybits?(1 << bit)
        end
      end

      # ----------------------------------------------------------------------
      # The least groups of a set: their numbers, from the least.
      # ----------------------------------------------------------------------

      # Adds the group `n` to the least `most` groups `groups`.
      #
      #: (Array[u32] groups, u32 n, usize most) -> void
      def insert_least(groups, n, most)
        i = groups.bsearch_index { it >= n } || groups.size
        return if i == most || (i < groups.size && groups[i] == n)

        groups << n
        k = groups.size - 1
        while k > i
          groups[k] = groups[k - 1]
          k -= 1
        end
        groups[i] = n
        groups.pop if groups.size > most
      end

      # Adds the least `most` groups of `a` and `b` (the least of each, from
      # the least) to `merged` (empty), from the least.
      #
      #: (Array[u32] merged, Array[u32] a, Array[u32] b, usize most) -> void
      def merge_least(merged, a, b, most)
        i = 0 #: usize
        j = 0 #: usize
        while merged.size < most && (i < a.size || j < b.size)
          if j == b.size || (i < a.size && a[i] <= b[j])
            j += 1 if j < b.size && a[i] == b[j]
            merged << a[i]
            i += 1
          else
            merged << b[j]
            j += 1
          end
        end
      end

      # The groups of `groups` (from the least) but those of `skipped`, the
      # first `most` of them.
      #
      #: (Array[u32] groups, Array[u32] skipped, usize most) -> Array[u32]
      def least_but(groups, skipped, most)
        numbers = [] #: Array[u32]
        groups.each do |n|
          break if numbers.size == most

          numbers << n unless skipped.include?(n)
        end
        numbers
      end
    end
  end
end
