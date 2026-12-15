# frozen_string_literal: true

module Naraku
  class Compiler
    # The memo locations of the IR and what their keys depend on besides the
    # location and the position.
    #
    # A location is at a block that the matching may reach in more than one
    # way and from which it may fail. The keys depend on the
    # repetitions around it (the iterations, or the iterations left where the
    # records are only failures), on the groups that the back references, the
    # conditions and the checks of the empty iterations after it read, and on
    # the atomic groups and the lookaround around it. A location from which the
    # matching may return to a caller, or with too many keys, is not memoized.
    class MemoLocations # :nodoc:
      # @rbs!
      #   # @kikyo fields: kind index radix
      #   type dep = [u32, usize, u64]
      #
      #   # `captures` is whether its record has the groups set.
      #   # @kikyo fields: deps look captures
      #   type location = [Array[dep], usize?, bool]
      #
      #   # @kikyo fields: index kept keys
      #   type count_left = [usize, u64, u64]
      #
      #   type sureness = :unknown | :sure | :unsure
      #
      #   # @kikyo bits: 64
      #   type group_word = Integer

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

      # A location with more keys for each position is not memoized.
      MAX_KEYS_OF_LOCATION = 0x10_0000 #: u64

      # Counting one more for each group entered and for the nearest end.
      MAX_GROUPS_OF_LOCATION = 16 #: usize

      # Each dependency on a bit of a group doubles the keys.
      MAX_GROUP_BITS_OF_LOCATION = 20 #: usize

      WORD_BITS = 64 #: usize

      # One more than the most of a location, which tells that there are too
      # many.
      MAX_VALUE_GROUPS = MAX_GROUPS_OF_LOCATION + 1 #: usize
      MAX_BIT_GROUPS = MAX_GROUP_BITS_OF_LOCATION + 1 + MAX_GROUPS_OF_LOCATION #: usize

      # @rbs @ir: IR
      # @rbs @atomic_regions: Array[usize]
      # @rbs @look_regions: Array[usize]
      # @rbs @range_heads: Array[usize?]
      # @rbs @successors: Array[Array[usize]]
      # @rbs @pred_starts: Array[usize]
      # @rbs @preds: Array[usize]

      # The blocks of the memo locations, memoized or not.
      attr_reader :places #: Hash[usize, bool]

      # The bits of a location in the memo table for each position, not exact
      # once above `MAX_KEYS_OF_LOCATION`.
      #
      # @kikyo cext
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

          min, max, = repeats[k]
          words = max.nil? ? radix - 1 : radix - 1 + (max - min).bit_length
          break
        end
        keys = (empty + 1) * words
        deps.each do |kind, _, radix|
          break if keys > MAX_KEYS_OF_LOCATION

          case kind
          when COUNT, GROUP_EMPTY, GROUP_SET then keys *= radix
          end
        end
        keys
      end

      # The blocks of the memo locations, which the matching may reach in more
      # than one way and from which it may fail.
      #
      #: (IR ir) -> Hash[usize, bool]
      def self.places(ir)
        incoming = Array.new(ir.blocks.size, 0) #: Array[usize]
        ir.blocks.each { MemoLocations.add_ways_out(ir, it.term, incoming) }
        sure = Array.new(ir.blocks.size, :unknown) #: Array[sureness]
        places = {} #: Hash[usize, bool]
        ir.blocks.each_with_index do |block, i|
          next unless incoming[i] >= 2 && !MemoLocations.sure_to_match?(ir, i, sure) &&
                      !MemoLocations.fixed_head?(ir, block.term)

          places[ir.through(i)] = true
        end
        places
      end

      # Counts a way to a block once for each way it may take there that the
      # keys of the block do not tell apart.
      #
      #: (IR ir, IR::term? term, Array[usize] incoming) -> void
      def self.add_ways_out(ir, term, incoming)
        case term
        when IR::Goto then incoming[term.block] += 1
        when IR::Split then term.blocks.each { incoming[it] += 1 }
        when IR::Repeat
          min, max, = ir.repeats[term.repeat]
          incoming[term.body] += 1
          incoming[term.exit] += 1
          incoming[term.exit] += 1 if !max.nil? && max > min
        when IR::RepeatEnd
          incoming[term.head] += 1
          incoming[term.exit] += 1 if ir.repeats[term.repeat][2]
        when IR::IfSet, IR::IfSetLevel
          incoming[term.no] += 1
          incoming[term.yes] += 1
        when IR::NegLook, IR::ShortestMatch
          incoming[term.body] += 1
          incoming[term.after] += 1
        when IR::Call
          incoming[term.after] += 2
          incoming[term.target] += 1
        end
      end

      # The head of a repetition whose bounds are the same never visits the
      # memo table.
      #
      #: (IR ir, IR::term? term) -> bool
      def self.fixed_head?(ir, term)
        return false unless term.is_a?(IR::Repeat)

        min, max, = ir.repeats[term.repeat]
        !max.nil? && max == min
      end

      # Whether the matching from the block `i` goes to the match without a
      # failing operation or a choice.
      #
      #: (IR ir, usize i, Array[sureness] sure) -> bool
      def self.sure_to_match?(ir, i, sure)
        path = [] #: Array[usize]
        block = i
        while sure[block] == :unknown
          # A loop of the blocks that only go to another does not match.
          sure[block] = :unsure
          path << block
          break unless ir.blocks[block].ops.all? { MemoLocations.sure_op?(it) }

          term = ir.blocks[block].term
          sure[block] = :sure if term.is_a?(IR::Match)
          break unless term.is_a?(IR::Goto)

          block = term.block
        end
        found = sure[block] == :sure
        path.each { sure[it] = found ? :sure : :unsure }
        found
      end

      #: (IR::op op) -> bool
      def self.sure_op?(op)
        case op
        when IR::CaptureBegin, IR::CaptureEnd, IR::CaptureEndBack, IR::Keep, IR::AtomicBegin, IR::AtomicEnd,
             IR::RepeatInit, IR::LookBegin, IR::LookEnd
          true
        else false
        end
      end

      #: (IR ir) -> void
      def initialize(ir)
        @ir = ir
        @atomic_regions = Array.new(ir.num_atomics, 0)
        @look_regions = Array.new(ir.looks.size, 0)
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
        @successors = ir.blocks.map { ir.successors(it.term) }
        @pred_starts = []
        @preds = []
        find_predecessors
        @places = MemoLocations.places(ir)
      end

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
          groups = [] #: Array[u32]
          merge_least(groups, reads[i], compared_values[i], MAX_VALUE_GROUPS)
          nearest = @range_heads[i]
          num_values = nearest.nil? ? groups.size : groups.size + 1
          next if num_values > MAX_GROUPS_OF_LOCATION

          entered = [] #: Array[usize]
          groups.each { entered << it if group?(called, it) && open?(i, it) }
          next if num_values + entered.size > MAX_GROUPS_OF_LOCATION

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

      # Whether a memo location is in a lookbehind.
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

      #: (usize i) -> bool
      def in_shortest_match?(i)
        region = start_region(i)
        while region
          return true if @ir.regions[region].kind.is_a?(IR::ShortestMatchRegion)

          region = @ir.regions[region].parent
        end
        false
      end

      # The region of the terminator of the block `i` before its operations
      # leave or enter an atomic group or a lookaround; a group adds no
      # dependencies.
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

      #: () -> Array[Array[u32]]
      def groups_read
        own = @ir.blocks.map do |block|
          groups = [] #: Array[u32]
          block.ops.each do |op|
            case op
            when IR::BackRef, IR::BackRefBack, IR::BackRefFold, IR::BackRefFoldBack
              @ir.group_lists[op.groups].each { insert_least(groups, it, MAX_VALUE_GROUPS) }
            end
          end
          groups
        end
        reach(own, MAX_VALUE_GROUPS)
      end

      #: () -> Array[Array[u32]]
      def groups_tested
        own = @ir.blocks.map do |block|
          groups = [] #: Array[u32]
          term = block.term
          groups << term.group if term.is_a?(IR::IfSet)
          groups
        end
        reach(own, MAX_BIT_GROUPS)
      end

      #: () -> Array[Array[group_word]]
      def sets_compared
        sets = Array.new(@ir.repeats.size) { no_groups }
        @ir.blocks.each do |block|
          term = block.term
          next unless term.is_a?(IR::Repeat) && checks_with_groups?(term.repeat)

          sets[term.repeat] = groups_set_from(term.body, term.repeat)
        end
        sets
      end

      # The groups that the checks of the empty iterations after each block may
      # compare, of `forward` or not by `in_forward`.
      #
      #: (Array[Array[group_word]] sets, Array[group_word] forward, bool in_forward, usize most) -> Array[Array[u32]]
      def groups_compared(sets, forward, in_forward, most)
        own = @ir.blocks.map do |block|
          groups = [] #: Array[u32]
          term = block.term
          if term.is_a?(IR::RepeatEnd)
            sets[term.repeat].each_with_index do |word, k|
              both = word & word_of(forward, k)
              add_numbers(groups, k, in_forward ? both : word ^ both, most)
            end
          end
          groups
        end
        reach(own, most)
      end

      # With the same bounds, each iteration ends under the lower bound,
      # unchecked.
      #
      #: (usize k) -> bool
      def checks_with_groups?(k)
        min, max, checks_empty = @ir.repeats[k]
        checks_empty && @ir.repeat_sets_groups[k] && (max.nil? || max != min)
      end

      # Not in the negative lookarounds, which restore the groups.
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
      # block `i`, at the depth of the calls there.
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

      # The blocks that go to each block are those of the ranges of the starts.
      #
      #: () -> void
      def find_predecessors
        n = @ir.blocks.size
        starts = Array.new(n + 1, 0) #: Array[usize]
        @successors.each { |successors| successors.each { starts[it + 1] += 1 } }
        n.times { starts[it + 1] += starts[it] }
        preds = Array.new(starts[n], 0) #: Array[usize]
        filled = starts[0, n]
        @successors.each_with_index do |successors, i|
          successors.each do |s|
            preds[filled[s]] = i
            filled[s] += 1
          end
        end
        @pred_starts = starts
        @preds = preds
      end

      # The least `most` groups that the matching from each block may read,
      # changing `own`; all of them would take the blocks times the groups.
      #
      #: (Array[Array[u32]] own, usize most) -> Array[Array[u32]]
      def reach(own, most)
        merged = [] #: Array[u32]
        pending = Array.new(@ir.blocks.size) { it } #: Array[usize]
        queued = Array.new(@ir.blocks.size, true)
        until pending.empty?
          i = pending.pop
          queued[i] = false
          changed = false
          @successors[i].each do |s|
            next if own[s].empty?

            merged.pop until merged.empty?
            merge_least(merged, own[i], own[s], most)
            next if merged == own[i]

            own[i].pop until own[i].empty?
            merged.each { own[i] << it }
            changed = true
          end
          next unless changed

          first = @pred_starts[i]
          (@pred_starts[i + 1] - first).times do |e|
            pred = @preds[first + e]
            next if queued[pred]

            queued[pred] = true
            pending << pred
          end
        end
        own
      end

      #: (usize? region, usize? head) -> location?
      def location_of(region, head)
        deps = [] #: Array[dep]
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

      #: (Array[dep] deps, Array[usize] atomics) -> void
      def add_atomic_deps(deps, atomics)
        atomics.size.times { deps << [ATOMIC, atomics[atomics.size - 1 - it], 0] }
      end

      # Makes the dependency on the number of the iterations that saves the
      # most keys one on the iterations left, keeping the numbers under the
      # lower bound but at the head, where there are none.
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

      # In an iteration, or at the head before one, the number is below the
      # upper bound; without one, the numbers from the lower bound are one key,
      # which the head always has.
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
      # `n / 64`.
      # ----------------------------------------------------------------------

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

      #: (Array[group_word] groups, usize k) -> group_word
      def word_of(groups, k) = k < groups.size ? groups[k] : 0

      #: (Array[group_word] groups, usize n) -> bool
      def group?(groups, n) = word_of(groups, n / WORD_BITS).anybits?(1 << (n % WORD_BITS))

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
