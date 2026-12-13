# frozen_string_literal: true

module Naraku
  class Compiler
    # The lengths of the paths of a pattern in bytes, whether every match ends
    # at the end of the string, and the blocks that every path to a match goes
    # through. The contents of the lookarounds read nothing, and the least of a
    # block may be fewer bytes than any matching reads.
    class Lengths # :nodoc: # rubocop:disable Metrics/ClassLength
      # @rbs!
      #   %a{kikyo:fields: min max}
      #   type length = [usize, usize?]
      #
      #   # The least is `nil` if the block is not reached, and the most if it
      #   # is unbounded or does not reach a match.
      #   %a{kikyo:fields: min max}
      #   type block_distance = [usize?, usize?]
      #
      #   type end_anchor = :none | :end_string_loose | :end_string
      #
      #   %a{kikyo:fields: fold_str fold}
      #   type folded_str = [usize, usize]
      #
      #   # `bytes` is empty where the encoding has no character of the code.
      #   %a{kikyo:fields: len bytes}
      #   type fold_option = [usize, String]
      #
      #   %a{kikyo:fields: len min max}
      #   type fold_way = [usize, usize, usize]
      #
      #   %a{kikyo:fields: dist block}
      #   type heap_item = [usize, usize]
      #
      #   %a{kikyo:fields: node at}
      #   type frame = [usize, usize]

      # The ends from the weakest: 0 for none, 1 for `\Z`, and 2 for `\z`.
      STRONGEST = 2 #: u8

      attr_reader :min #: usize
      attr_reader :max #: usize?
      attr_reader :end_anchor #: end_anchor
      attr_reader :required_blocks #: Array[usize]
      attr_reader :reach #: usize?

      # @rbs @ir: IR
      # @rbs @enc: C::Encoding
      # @rbs @fold_lengths: Hash[folded_str, length]
      # @rbs @succ_starts: Array[usize]
      # @rbs @succs: Array[usize]
      # @rbs @succ_bounded: Array[bool]
      # @rbs @depths: Array[usize?]
      # @rbs @weights: Array[length]
      # @rbs @pred_starts: Array[usize]
      # @rbs @preds: Array[usize]
      # @rbs @pred_bounded: Array[bool]
      # @rbs @reaches: Array[bool]
      # @rbs @min_dists: Array[usize?]
      # @rbs @max_dists: Array[usize?]
      # @rbs @ranks: Array[u8]

      #: (IR ir, C::Encoding enc) -> void
      def initialize(ir, enc)
        @ir = ir
        @enc = enc
        @fold_lengths = {}
        chain = chain_to_match
        if chain
          add_up(chain)
          return
        end

        # The edges from each block, and those to it, are those of the ranges
        # of the starts; the most of an edge is 0 if it is bounded, and
        # otherwise unbounded, and the least is 0.
        @succ_starts = Array.new(ir.blocks.size + 1, 0)
        @succs = []
        @succ_bounded = []
        ir.blocks.each_with_index do |b, i|
          add_successors(b.term)
          @succ_starts[i + 1] = @succs.size
        end
        @depths = depths
        @weights = weights
        @pred_starts = predecessor_starts
        @preds = Array.new(@pred_starts.last, 0)
        @pred_bounded = Array.new(@pred_starts.last, false)
        fill_predecessors
        @reaches = reaching_match
        @min_dists = shortest
        @max_dists = longest
        @min, @max = match_lengths
        @end_anchor = end_anchor_of(end_rank)
        @required_blocks = dominators
        @reach = longest_reach
        @succ_starts.clear
        @succs.clear
        @succ_bounded.clear
        @weights.clear
        @pred_starts.clear
        @preds.clear
        @pred_bounded.clear
        @reaches.clear
        @ranks.clear
      end

      #: (usize block) -> block_distance
      def distance(block) = [@min_dists[block], @max_dists[block]]

      # The number of the positive lookarounds around the beginning of a block.
      #
      #: (usize block) -> usize?
      def depth(block) = @depths[block]

      #: (IR::op op) -> length
      def op_length(op)
        case op
        when IR::Str
          size = @ir.strs[op.str].bytesize
          [size, size]
        when IR::CharSet then char_length_of_set(@ir.sets[op.set])
        when IR::Any, IR::AnyButNewline then [min_len, max_len]
        when IR::GraphemeCluster then [min_len, nil]
        when IR::StrFold then @fold_lengths[[op.fold_str, op.fold]] ||= fold_length(op.fold_str, op.fold)
        when IR::Assert, IR::Peek, IR::WordBoundary, IR::NotWordBoundary, IR::GraphemeBoundary, IR::NotGraphemeBoundary,
             IR::CaptureBegin, IR::CaptureEnd, IR::CaptureEndBack, IR::Keep, IR::RepeatInit, IR::AtomicBegin, IR::AtomicEnd,
             IR::LookBegin, IR::LookEnd, IR::ShortestMatchFrom, IR::BeforeShortestMatch
          [0, 0]
        else [0, nil]
        end
      end

      #: (usize fold_str, usize fold, usize i) -> Array[fold_option]
      def fold_options(fold_str, fold, i)
        codes = @ir.fold_strs[fold_str]
        charset_mode, case_fold = @ir.case_fold_of(fold)
        options = [] #: Array[fold_option]
        C.encoding_unfold_prefixes(@enc, charset_mode, case_fold, codes[i, C::MAX_FOLD_LEN]).each do |prefix| # rubocop:disable Style/MapIntoArray
          options << [prefix[:folded_len], encode(prefix[:code])]
        end
        folded = C.encoding_fold(@enc, charset_mode, case_fold, codes[i])
        options << [1, encode(codes[i])] if folded.size == 1 && folded[0] == codes[i]
        options
      end

      private

      # The blocks if each goes to the next up to a match, all of them, without
      # lookarounds.
      #
      #: () -> Array[usize]?
      def chain_to_match
        n = @ir.blocks.size
        chain = [] #: Array[usize]
        block = 0 #: usize
        loop do
          return nil if chain.size == n

          chain << block
          b = @ir.blocks[block]
          return nil if b.ops.any? { it.is_a?(IR::LookBegin) || it.is_a?(IR::LookEnd) }

          term = b.term
          case term
          when IR::Goto then block = term.block
          when IR::Match then break
          else return nil
          end
        end
        chain.size == n ? chain : nil
      end

      # The lengths of a chain to a match are the sums of those of its blocks.
      #
      #: (Array[usize] chain) -> void
      def add_up(chain)
        n = @ir.blocks.size
        @depths = Array.new(n, 0)
        @min_dists = Array.new(n, nil)
        @max_dists = Array.new(n, nil)
        min = 0 #: usize
        max = 0 #: usize?
        reach = 0 #: usize?
        rank = 0 #: u8
        chain.each do |block|
          @min_dists[block] = min
          @max_dists[block] = max
          @ir.blocks[block].ops.each do |op|
            a, b = op_length(op)
            min += a
            max = max && b ? max + b : nil
            bytes = reach_length(op)
            reach = reach && bytes ? reach + bytes : nil
            rank = [rank, rank_of(op.assertion)].max if op.is_a?(IR::Assert)
          end
        end
        @min = min
        @max = max
        @end_anchor = end_anchor_of(rank)
        @required_blocks = chain
        @reach = reach
      end

      #: (u32 code) -> String
      def encode(code)
        result, bytes = C.scheme_encode(scheme, code, C::SCHEME_MAX_CHAR_LEN)
        result[:status] == C::ENCODE_OK ? bytes : ''
      end

      #: () -> C::scheme_t
      def scheme = C.encoding_t(@enc)[:scheme]

      #: () -> usize
      def min_len = C.scheme_info(scheme)[:min_len]

      #: () -> usize
      def max_len = C.scheme_info(scheme)[:max_len]

      # The code 0 is also an invalid byte sequence.
      #
      #: (usize fold_str, usize fold) -> length
      def fold_length(fold_str, fold)
        n = @ir.fold_strs[fold_str].size
        mins = Array.new(n + 1, nil) #: Array[usize?]
        maxs = Array.new(n + 1, 0) #: Array[usize]
        mins[n] = 0
        n.times do |k|
          i = n - 1 - k
          found = false
          least = 0 #: usize
          most = 0 #: usize
          fold_ways(fold_str, fold, i).each do |len, a, b|
            next unless i + len <= n

            rest = mins[i + len]
            next unless rest

            least = a + rest if !found || a + rest < least
            most = [most, b + maxs[i + len]].max
            found = true
          end
          next unless found

          mins[i] = least
          maxs[i] = most
        end
        first = mins[0]
        return [first, maxs[0]] if first

        [((n + C::MAX_FOLD_LEN - 1) / C::MAX_FOLD_LEN) * min_len, n * max_len]
      end

      #: (usize fold_str, usize fold, usize i) -> Array[fold_way]
      def fold_ways(fold_str, fold, i)
        return [[1, min_len, max_len]] if @ir.fold_strs[fold_str][i].zero?

        ways = [] #: Array[fold_way]
        fold_options(fold_str, fold, i).each do |len, bytes|
          ways << [len, bytes.bytesize, bytes.bytesize] unless bytes.empty?
        end
        ways
      end

      # Without the subroutines, the contents of the negative lookarounds and
      # the shortest matches of the absence operators.
      #
      #: (IR::term? term) -> void
      def add_successors(term)
        case term
        when IR::Goto then add_edge(term.block, true)
        when IR::Split then term.blocks.each { add_edge(it, true) }
        when IR::Repeat
          add_edge(term.body, true)
          add_edge(term.exit, true)
        when IR::RepeatEnd
          add_edge(term.head, true)
          add_edge(term.exit, true)
        when IR::IfSet, IR::IfSetLevel
          add_edge(term.yes, true)
          add_edge(term.no, true)
        when IR::NegLook, IR::ShortestMatch then add_edge(term.after, true)
        when IR::Call then add_edge(term.after, false)
        end
      end

      #: (usize block, bool bounded) -> void
      def add_edge(block, bounded)
        @succs << block
        @succ_bounded << bounded
      end

      #: () -> Array[usize?]
      def depths
        depths = Array.new(@ir.blocks.size, nil) #: Array[usize?]
        depths[0] = 0
        queue = [0] #: Array[usize]
        k = 0 #: usize
        while k < queue.size
          block = queue[k]
          k += 1
          entry = depths[block]
          next unless entry

          depth = entry
          @ir.blocks[block].ops.each { depth = depth_after(depth, it) }
          j = @succ_starts[block]
          while j < @succ_starts[block + 1]
            succ = @succs[j]
            j += 1
            next if depths[succ]

            depths[succ] = depth
            queue << succ
          end
        end
        depths
      end

      #: (usize depth, IR::op op) -> usize
      def depth_after(depth, op)
        case op
        when IR::LookBegin then depth + 1
        when IR::LookEnd then depth - 1
        else depth
        end
      end

      # The edges to a block are those from the blocks that the matching
      # reaches.
      #
      #: () -> Array[usize]
      def predecessor_starts
        n = @ir.blocks.size
        starts = Array.new(n + 1, 0) #: Array[usize]
        n.times do |i|
          next unless @depths[i]

          first = @succ_starts[i]
          (@succ_starts[i + 1] - first).times { starts[@succs[first + it] + 1] += 1 }
        end
        n.times { starts[it + 1] += starts[it] }
        starts
      end

      # In the order of the blocks and of their edges.
      #
      #: () -> void
      def fill_predecessors
        n = @ir.blocks.size
        filled = Array.new(n, 0) #: Array[usize]
        n.times do |i|
          next unless @depths[i]

          first = @succ_starts[i]
          (@succ_starts[i + 1] - first).times do |e|
            j = first + e
            succ = @succs[j]
            at = @pred_starts[succ] + filled[succ]
            @preds[at] = i
            @pred_bounded[at] = @succ_bounded[j]
            filled[succ] += 1
          end
        end
      end

      #: () -> Array[length]
      def weights
        Array.new(@depths.size) do |i|
          depth = @depths[i]
          depth ? weight(i, depth) : [0, 0]
        end
      end

      #: (usize block, usize depth) -> length
      def weight(block, depth)
        min = 0 #: usize
        max = 0 #: usize?
        @ir.blocks[block].ops.each do |op|
          depth = depth_after(depth, op)
          next unless depth.zero?

          a, b = op_length(op)
          min += a
          max = max && b ? max + b : nil
        end
        [min, max]
      end

      # The code 0 is also an invalid byte sequence.
      #
      #: (Array[C::range] ranges) -> length
      def char_length_of_set(ranges)
        return [min_len, max_len] if ranges.empty? || ranges[0].first.zero?

        last = ranges.last.last
        return [1, 1] if C.scheme_info(scheme)[:flags].anybits?(C::SCHEME_FLAG_ASCII_COMPATIBLE) && last <= 0x7F
        return [1, utf_8_length(last)] if scheme == C::SCHEME_UTF_8

        [min_len, max_len]
      end

      #: (u32 code) -> usize
      def utf_8_length(code)
        if code <= 0x7F then 1
        elsif code <= 0x7FF then 2
        elsif code <= 0xFFFF then 3
        else 4
        end
      end

      #: (usize block) -> bool
      def match?(block) = @ir.blocks[block].term.is_a?(IR::Match)

      #: () -> Array[bool]
      def reaching_match
        reaches = Array.new(@ir.blocks.size, false)
        queue = [] #: Array[usize]
        @ir.blocks.size.times do |block|
          next unless @depths[block] && match?(block)

          reaches[block] = true
          queue << block
        end
        k = 0 #: usize
        while k < queue.size
          block = queue[k]
          k += 1
          first = @pred_starts[block]
          (@pred_starts[block + 1] - first).times do |e|
            j = first + e
            pred = @preds[j]
            next if reaches[pred]

            reaches[pred] = true
            queue << pred
          end
        end
        reaches
      end

      #: () -> Array[usize?]
      def shortest
        dist = Array.new(@ir.blocks.size, nil) #: Array[usize?]
        heap = [[0, 0]] #: Array[heap_item]
        until heap.empty?
          d, block = heap_pop(heap)
          next if dist[block]

          dist[block] = d
          out = d + @weights[block][0]
          first = @succ_starts[block]
          (@succ_starts[block + 1] - first).times do |e|
            j = first + e
            succ = @succs[j]
            heap_push(heap, [out, succ]) unless dist[succ]
          end
        end
        dist
      end

      #: (heap_item a, heap_item b) -> bool
      def later?(a, b) = a[0] > b[0] || (a[0] == b[0] && a[1] > b[1])

      #: (Array[heap_item] heap, heap_item item) -> void
      def heap_push(heap, item)
        heap << item
        i = heap.size - 1
        while i.positive? && later?(heap[(i - 1) / 2], heap[i])
          heap[(i - 1) / 2], heap[i] = heap[i], heap[(i - 1) / 2]
          i = (i - 1) / 2
        end
      end

      #: (Array[heap_item] heap) -> heap_item
      def heap_pop(heap)
        top = heap[0]
        last = heap.pop
        return top if heap.empty?

        heap[0] = last
        i = 0 #: usize
        loop do
          child = (2 * i) + 1
          break if child >= heap.size

          child += 1 if child + 1 < heap.size && later?(heap[child], heap[child + 1])
          break unless later?(heap[i], heap[child])

          heap[i], heap[child] = heap[child], heap[i]
          i = child
        end
        top
      end

      # A block that a loop reaches is left out of the topological order, and
      # has no bound.
      #
      #: () -> Array[usize?]
      def longest
        dist = Array.new(@ir.blocks.size, nil) #: Array[usize?]
        topological_order.each do |block|
          if block.zero?
            dist[0] = 0
            next
          end
          max = 0 #: usize
          found = false
          bounded = true
          first = @pred_starts[block]
          (@pred_starts[block + 1] - first).times do |e|
            j = first + e
            pred = @preds[j]
            next unless @reaches[pred]

            d = dist[pred]
            w = @weights[pred][1]
            if d && w && @pred_bounded[j]
              max = [max, d + w].max
              found = true
            else
              bounded = false
            end
          end
          dist[block] = found && bounded ? max : nil
        end
        dist
      end

      #: () -> Array[usize]
      def topological_order
        ins = Array.new(@ir.blocks.size, 0) #: Array[usize]
        @ir.blocks.size.times do |block|
          next unless @reaches[block]

          first = @succ_starts[block]
          (@succ_starts[block + 1] - first).times do |e|
            j = first + e
            succ = @succs[j]
            ins[succ] += 1 if @reaches[succ]
          end
        end
        order = [] #: Array[usize]
        @ir.blocks.size.times { |block| order << block if @reaches[block] && ins[block].zero? }
        k = 0 #: usize
        while k < order.size
          block = order[k]
          k += 1
          first = @succ_starts[block]
          (@succ_starts[block + 1] - first).times do |e|
            j = first + e
            succ = @succs[j]
            next unless @reaches[succ]

            ins[succ] -= 1
            order << succ if ins[succ].zero?
          end
        end
        order
      end

      #: () -> usize?
      def longest_reach
        n = @ir.blocks.size
        ins = Array.new(n, 0) #: Array[usize]
        seen = Array.new(n, false)
        seen[0] = true
        queue = [0] #: Array[usize]
        k = 0 #: usize
        while k < queue.size
          block = queue[k]
          k += 1
          return nil if @ir.blocks[block].term.is_a?(IR::Call)

          first = @succ_starts[block]
          (@succ_starts[block + 1] - first).times { reach_enter(@succs[first + it], ins, seen, queue) }
          body = look_body(@ir.blocks[block].term)
          reach_enter(body, ins, seen, queue) if body
        end
        return nil unless ins[0].zero?

        dists = Array.new(n, 0) #: Array[usize]
        order = [0] #: Array[usize]
        most = 0 #: usize
        k = 0
        while k < order.size
          block = order[k]
          k += 1
          dist = dists[block]
          @ir.blocks[block].ops.each do |op|
            bytes = reach_length(op)
            return nil unless bytes

            dist += bytes
          end
          most = [most, dist].max
          first = @succ_starts[block]
          (@succ_starts[block + 1] - first).times { reach_leave(@succs[first + it], dist, dists, ins, order) }
          body = look_body(@ir.blocks[block].term)
          reach_leave(body, dist, dists, ins, order) if body
        end
        order.size == queue.size ? most : nil
      end

      #: (IR::term? term) -> usize?
      def look_body(term)
        case term
        when IR::NegLook, IR::ShortestMatch then term.body
        end
      end

      #: (usize succ, Array[usize] ins, Array[bool] seen, Array[usize] queue) -> void
      def reach_enter(succ, ins, seen, queue)
        ins[succ] += 1
        return if seen[succ]

        seen[succ] = true
        queue << succ
      end

      #: (usize succ, usize dist, Array[usize] dists, Array[usize] ins, Array[usize] order) -> void
      def reach_leave(succ, dist, dists, ins, order)
        dists[succ] = [dists[succ], dist].max
        ins[succ] -= 1
        order << succ if ins[succ].zero?
      end

      #: (IR::op op) -> usize?
      def reach_length(op)
        case op
        when IR::StrBack, IR::CharSetBack, IR::AnyBack, IR::AnyButNewlineBack, IR::StrFoldBack, IR::GraphemeClusterBack,
             IR::BackRefBack, IR::BackRefFoldBack, IR::BackRefLevelBack, IR::BackRefLevelFoldBack
          0
        else
          _, max = op_length(op)
          max
        end
      end

      #: () -> length
      def match_lengths
        found = false
        min = 0 #: usize
        max = 0 #: usize
        bounded = true
        @ir.blocks.size.times do |block|
          dist = @min_dists[block]
          next unless dist && @reaches[block] && match?(block)

          least = dist + @weights[block][0]
          min = least if !found || least < min
          found = true
          most = @max_dists[block]
          b = @weights[block][1]
          if most && b
            max = [max, most + b].max
          else
            bounded = false
          end
        end
        return [0, nil] unless found

        [min, bounded ? max : nil]
      end

      #: (u8 rank) -> end_anchor
      def end_anchor_of(rank)
        case rank
        when 1 then :end_string_loose
        when 2 then :end_string
        else :none
        end
      end

      # The greatest fixed point.
      #
      #: () -> u8
      def end_rank
        @ranks = Array.new(@ir.blocks.size, STRONGEST)
        queue = [] #: Array[usize]
        queued = Array.new(@ir.blocks.size, false)
        @ir.blocks.size.times do |block|
          next unless @depths[block]

          queue << block
          queued[block] = true
        end
        k = 0 #: usize
        while k < queue.size
          block = queue[k]
          k += 1
          queued[block] = false
          rank = block_end_rank(block)
          next if rank == @ranks[block]

          @ranks[block] = rank
          first = @pred_starts[block]
          (@pred_starts[block + 1] - first).times do |e|
            j = first + e
            pred = @preds[j]
            next if queued[pred]

            queued[pred] = true
            queue << pred
          end
        end
        @ranks[0]
      end

      #: (usize block) -> u8
      def block_end_rank(block)
        rank = STRONGEST
        first = @succ_starts[block]
        (@succ_starts[block + 1] - first).times { rank = [rank, @ranks[@succs[first + it]]].min }
        rank = 0 if match?(block)
        entry = @depths[block]
        return rank unless entry

        depth = entry
        @ir.blocks[block].ops.each do |op|
          depth = depth_after(depth, op)
          rank = [rank, rank_of(op.assertion)].max if depth.zero? && op.is_a?(IR::Assert)
        end
        rank
      end

      #: (IR::assertion assertion) -> u8
      def rank_of(assertion)
        case assertion
        when :end_string_loose then 1
        when :end_string then 2
        else 0
        end
      end

      # The blocks that dominate a sink after the matches, by Cooper, Harvey
      # and Kennedy.
      #
      #: () -> Array[usize]
      def dominators
        return [] unless @reaches[0]

        sink = @ir.blocks.size
        succ_starts = Array.new(sink + 2, 0) #: Array[usize]
        succs = [] #: Array[usize]
        added = Array.new(sink, sink) #: Array[usize]
        sink.times do |b|
          if @reaches[b]
            first = @succ_starts[b]
            (@succ_starts[b + 1] - first).times do |e|
              succ = @succs[first + e]
              next unless @reaches[succ] && added[succ] != b

              added[succ] = b
              succs << succ
            end
            succs << sink if match?(b)
          end
          succ_starts[b + 1] = succs.size
        end
        succ_starts[sink + 1] = succs.size
        pred_starts = Array.new(sink + 2, 0) #: Array[usize]
        succs.each { pred_starts[it + 1] += 1 }
        (sink + 1).times { pred_starts[it + 1] += pred_starts[it] }
        preds = Array.new(succs.size, 0) #: Array[usize]
        filled = Array.new(sink + 1, 0) #: Array[usize]
        sink.times do |b|
          first = succ_starts[b]
          (succ_starts[b + 1] - first).times do |e|
            succ = succs[first + e]
            preds[pred_starts[succ] + filled[succ]] = b
            filled[succ] += 1
          end
        end
        order = postorder(succ_starts, succs)
        index = Array.new(sink + 1, 0) #: Array[usize]
        order.each_with_index { |b, i| index[b] = i }
        idom = dominator_tree(order, pred_starts, preds, index)
        chain = [] #: Array[usize]
        b = idom[sink]
        until b.zero?
          chain << b
          b = idom[b]
        end
        chain << 0
        Array.new(chain.size) { |i| chain[chain.size - 1 - i] }
      end

      #: (Array[usize] starts, Array[usize] succs) -> Array[usize]
      def postorder(starts, succs)
        order = [] #: Array[usize]
        seen = Array.new(starts.size - 1, false)
        seen[0] = true
        stack = [[0, starts[0]]] #: Array[frame]
        until stack.empty?
          node, at = stack.last
          if at < starts[node + 1]
            stack.last[1] += 1
            succ = succs[at]
            next if seen[succ]

            seen[succ] = true
            stack << [succ, starts[succ]]
          else
            order << node
            stack.pop
          end
        end
        order
      end

      # 0 for the nodes out of the order.
      #
      #: (Array[usize] order, Array[usize] starts, Array[usize] preds, Array[usize] index) -> Array[usize]
      def dominator_tree(order, starts, preds, index)
        idom = Array.new(starts.size - 1, 0) #: Array[usize]
        known = Array.new(starts.size - 1, false)
        known[0] = true
        changed = true
        while changed
          changed = false
          order.size.times do |k|
            b = order[order.size - 1 - k]
            next if b.zero?

            dom = nil #: usize?
            first = starts[b]
            (starts[b + 1] - first).times do |e|
              pred = preds[first + e]
              next unless known[pred]

              found = dom
              dom = found ? intersect(found, pred, idom, index) : pred
            end
            next unless dom
            next if known[b] && idom[b] == dom

            idom[b] = dom
            known[b] = true
            changed = true
          end
        end
        idom
      end

      #: (usize x, usize y, Array[usize] idom, Array[usize] index) -> usize
      def intersect(x, y, idom, index)
        until x == y
          x = idom[x] while index[x] < index[y]
          y = idom[y] while index[y] < index[x]
        end
        x
      end
    end
  end
end
