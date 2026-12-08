# frozen_string_literal: true

module Naraku
  class Compiler
    # The lengths of the paths of a pattern in bytes, whether every match ends
    # at the end of the string, and the blocks that every path to a match goes
    # through. The contents of the lookarounds read nothing, and the least of a
    # block may be fewer bytes than any matching reads.
    class Lengths # :nodoc: # rubocop:disable Metrics/ClassLength
      # @rbs!
      #   %a{fields: min max}
      #   type length = [usize, usize?]
      #
      #   # The least is `nil` if the block is not reached, and the most if it
      #   # is unbounded or does not reach a match.
      #   %a{fields: min max}
      #   type block_distance = [usize?, usize?]
      #
      #   %a{fields: block length}
      #   type edge = [usize, length]
      #
      #   type end_anchor = :none | :end_string_loose | :end_string
      #
      #   %a{fields: fold_str fold}
      #   type folded_str = [usize, usize]
      #
      #   # `bytes` is empty where the encoding has no character of the code.
      #   %a{fields: len bytes}
      #   type fold_option = [usize, String]
      #
      #   %a{fields: len min max}
      #   type fold_way = [usize, usize, usize]
      #
      #   %a{fields: dist block}
      #   type heap_item = [usize, usize]
      #
      #   %a{fields: node next}
      #   type frame = [usize, usize]

      # The ends from the weakest: 0 for none, 1 for `\Z`, and 2 for `\z`.
      STRONGEST = 2 #: u8

      attr_reader :min #: usize
      attr_reader :max #: usize?
      attr_reader :end_anchor #: end_anchor
      attr_reader :required_blocks #: Array[usize]
      # The most bytes from where the matching began to a position that it
      # reaches, also in the lookarounds; `nil` if unbounded.
      attr_reader :reach #: usize?

      # @rbs @ir: IR
      # @rbs @enc: C::Encoding
      # @rbs @fold_lengths: Hash[folded_str, length]
      # @rbs @edges: Array[Array[edge]]
      # @rbs @depths: Array[usize?]
      # @rbs @weights: Array[length]
      # @rbs @preds: Array[Array[edge]]
      # @rbs @reaches: Array[bool]
      # @rbs @min_dists: Array[usize?]
      # @rbs @max_dists: Array[usize?]
      # @rbs @ranks: Array[u8]

      #: (IR ir, C::Encoding enc) -> void
      def initialize(ir, enc)
        @ir = ir
        @enc = enc
        @fold_lengths = {}
        @edges = []
        ir.blocks.each { @edges << successors(it.term) }
        @depths = depths
        @weights = weights
        @preds = predecessors
        @reaches = reaching_match
        @min_dists = shortest
        @max_dists = longest
        @min, @max = match_lengths
        @end_anchor = end_anchor_of(end_rank)
        @required_blocks = dominators
        @reach = longest_reach
        @edges.clear
        @weights.clear
        @preds.clear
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
        C.encoding_unfold(@enc, charset_mode, case_fold, codes[i, C::MAX_FOLD_LEN]).each do |item| # rubocop:disable Style/MapIntoArray
          options << [item[:folded_len], encode(item[:code])]
        end
        folded = C.encoding_fold(@enc, charset_mode, case_fold, codes[i])
        options << [1, encode(codes[i])] if folded.size == 1 && folded[0] == codes[i]
        options
      end

      private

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
      #: (IR::term? term) -> Array[edge]
      def successors(term)
        case term
        when IR::Goto then [[term.block, [0, 0]]]
        when IR::Split
          edges = [] #: Array[edge]
          term.blocks.each { edges << [it, [0, 0]] } # rubocop:disable Style/MapIntoArray
          edges
        when IR::Repeat then [[term.body, [0, 0]], [term.exit, [0, 0]]]
        when IR::RepeatEnd then [[term.head, [0, 0]], [term.exit, [0, 0]]]
        when IR::IfSet, IR::IfSetLevel then [[term.yes, [0, 0]], [term.no, [0, 0]]]
        when IR::NegLook, IR::ShortestMatch then [[term.after, [0, 0]]]
        when IR::Call then [[term.after, [0, nil]]]
        else []
        end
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
          @edges[block].each do |(succ, _)|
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

      #: () -> Array[Array[edge]]
      def predecessors
        preds = [] #: Array[Array[edge]]
        @ir.blocks.size.times { preds << [] }
        @edges.each_with_index do |succs, i|
          next unless @depths[i]

          succs.each { |succ, len| preds[succ] << [i, len] }
        end
        preds
      end

      #: () -> Array[length]
      def weights
        weights = [] #: Array[length]
        @depths.each_with_index { |depth, i| weights << (depth ? weight(i, depth) : [0, 0]) }
        weights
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
          @preds[block].each do |(pred, _)|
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
          @edges[block].each { |succ, len| heap_push(heap, [out + len[0], succ]) unless dist[succ] }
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
          @preds[block].each do |pred, len|
            next unless @reaches[pred]

            d = dist[pred]
            w = @weights[pred][1]
            b = len[1]
            if d && w && b
              max = [max, d + w + b].max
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

          @edges[block].each { |(succ, _)| ins[succ] += 1 if @reaches[succ] }
        end
        order = [] #: Array[usize]
        @ir.blocks.size.times { |block| order << block if @reaches[block] && ins[block].zero? }
        k = 0 #: usize
        while k < order.size
          block = order[k]
          k += 1
          @edges[block].each do |(succ, _)|
            next unless @reaches[succ]

            ins[succ] -= 1
            order << succ if ins[succ].zero?
          end
        end
        order
      end

      # Going back counts as no byte, and so does the going back to where a
      # lookaround began.
      #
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

          reach_successors(block).each do |succ|
            ins[succ] += 1
            next if seen[succ]

            seen[succ] = true
            queue << succ
          end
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
          reach_successors(block).each do |succ|
            dists[succ] = [dists[succ], dist].max
            ins[succ] -= 1
            order << succ if ins[succ].zero?
          end
        end
        order.size == queue.size ? most : nil
      end

      # With the contents of the negative lookarounds and of the shortest matches.
      #
      #: (usize block) -> Array[usize]
      def reach_successors(block)
        succs = [] #: Array[usize]
        @edges[block].each { |(succ, _)| succs << succ } # rubocop:disable Style/MapIntoArray
        term = @ir.blocks[block].term
        case term
        when IR::NegLook, IR::ShortestMatch then succs << term.body
        end
        succs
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
          @preds[block].each do |(pred, _)|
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
        @edges[block].each { |(succ, _)| rank = [rank, @ranks[succ]].min }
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
        succs = [] #: Array[Array[usize]]
        preds = [] #: Array[Array[usize]]
        (sink + 1).times do
          succs << []
          preds << []
        end
        @ir.blocks.size.times do |b|
          next unless @reaches[b]

          @edges[b].each do |(succ, _)|
            next unless @reaches[succ] && !succs[b].include?(succ)

            succs[b] << succ
            preds[succ] << b
          end
          next unless match?(b)

          succs[b] << sink
          preds[sink] << b
        end
        order = postorder(succs)
        index = Array.new(sink + 1, 0) #: Array[usize]
        order.each_with_index { |b, i| index[b] = i }
        idom = dominator_tree(order, preds, index)
        chain = [] #: Array[usize]
        b = idom[sink]
        until b.zero?
          chain << b
          b = idom[b]
        end
        chain << 0
        required = [] #: Array[usize]
        chain.size.times { |i| required << chain[chain.size - 1 - i] }
        required
      end

      #: (Array[Array[usize]] succs) -> Array[usize]
      def postorder(succs)
        order = [] #: Array[usize]
        seen = Array.new(succs.size, false)
        seen[0] = true
        stack = [[0, 0]] #: Array[frame]
        until stack.empty?
          node, i = stack.last
          if i < succs[node].size
            stack.last[1] += 1
            succ = succs[node][i]
            next if seen[succ]

            seen[succ] = true
            stack << [succ, 0]
          else
            order << node
            stack.pop
          end
        end
        order
      end

      # 0 for the nodes out of the order.
      #
      #: (Array[usize] order, Array[Array[usize]] preds, Array[usize] index) -> Array[usize]
      def dominator_tree(order, preds, index)
        idom = Array.new(preds.size, 0) #: Array[usize]
        known = Array.new(preds.size, false)
        known[0] = true
        changed = true
        while changed
          changed = false
          order.size.times do |k|
            b = order[order.size - 1 - k]
            next if b.zero?

            dom = nil #: usize?
            preds[b].each do |pred|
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
