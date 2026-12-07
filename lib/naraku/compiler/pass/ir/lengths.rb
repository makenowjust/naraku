# frozen_string_literal: true

module Naraku
  class Compiler
    # The lengths of the paths of a pattern, in bytes read forward from where
    # the matching is tried: to the beginning of each block (`distance`), and
    # to a match (`min`, and `max`, nil for no bound); whether every match
    # ends at the end of the string (`end_anchor`: `:end_string` for `\z`,
    # `:end_string_loose` for `\Z`, or `:none`); and the blocks that every
    # path to a match goes through (`required_blocks`).
    #
    # The paths are those of the blocks from the beginning of the pattern.
    # The contents of the lookarounds read nothing (the matching goes back to
    # the position after them), and a negative lookaround goes on after it,
    # as the shortest match of an absence operator does. A call and a back
    # reference read from none to any bytes. The least of a block is that of
    # the shortest path to it, which may read fewer bytes than any matching
    # (a repetition may be left before its least number of iterations); the
    # most is that of the longest one, and none if a path to it goes through
    # a loop. The end is that of the assertions out of the lookarounds that
    # every path has (the matching after `\z` reads nothing: if it reads, it
    # fails).
    #
    # It is translated to C (kikyo/README.md).
    class Lengths # :nodoc:
      # @rbs!
      #   # The least and the most bytes that a part of a path reads (the most
      #   # `nil` for no bound).
      #   %a{fields: min max}
      #   type length = [usize, usize?]
      #
      #   # The least and the most bytes to the beginning of a block: the
      #   # least `nil` if the matching does not reach it, and the most `nil`
      #   # for no bound (or if the block does not reach a match).
      #   %a{fields: min max}
      #   type block_distance = [usize?, usize?]
      #
      #   # An edge between two blocks: the block at its other end, and the
      #   # bytes read on the way.
      #   %a{fields: block length}
      #   type edge = [usize, length]
      #
      #   # The end of the string that every match ends at: that of `\z`
      #   # (`:end_string`), that of `\Z` (`:end_string_loose`), or none.
      #   type end_anchor = :none | :end_string_loose | :end_string
      #
      #   # A string after the case folding by a case folding of the IR: the
      #   # indices of both.
      #   %a{fields: fold_str fold}
      #   type folded_str = [usize, usize]
      #
      #   # A way to read a code of a string after the case folding: a
      #   # character whose case folding is the `len` codes from it, and its
      #   # bytes (none where the encoding has no character of the code).
      #   %a{fields: len bytes}
      #   type fold_option = [usize, String]
      #
      #   # A way to read the codes of a string after the case folding from
      #   # one of them: the number of the codes, and the least and the most
      #   # bytes that it reads.
      #   %a{fields: len min max}
      #   type fold_way = [usize, usize, usize]
      #
      #   # An item of the heap of the shortest paths: the bytes to the
      #   # beginning of a block, and the block.
      #   %a{fields: dist block}
      #   type heap_item = [usize, usize]
      #
      #   # A node of a depth-first search, and the index of its next
      #   # successor.
      #   %a{fields: node next}
      #   type frame = [usize, usize]

      # The rank of the strongest end of the string. The ends are ranked from
      # the weakest: 0 for none, 1 for that of `\Z`, and 2 for that of `\z`.
      STRONGEST = 2 #: u8

      attr_reader :min #: usize
      attr_reader :max #: usize?
      attr_reader :end_anchor #: end_anchor
      attr_reader :required_blocks #: Array[usize]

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
        # The graph and the tables of the analyses are not read after them.
        @edges.clear
        @weights.clear
        @preds.clear
        @reaches.clear
        @ranks.clear
      end

      # The least and the most bytes (nil for no bound) from where the matching
      # is tried to the beginning of a block that reaches a match.
      #
      #: (usize block) -> block_distance
      def distance(block) = [@min_dists[block], @max_dists[block]]

      # The number of the positive lookarounds around the beginning of a block
      # (nil if the matching does not reach it).
      #
      #: (usize block) -> usize?
      def depth(block) = @depths[block]

      # The bytes that an operation reads forward: `[min, max]` (max nil for
      # no bound).
      #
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
        # The operations that read nothing.
        when IR::Assert, IR::Peek, IR::WordBoundary, IR::NotWordBoundary, IR::GraphemeBoundary, IR::NotGraphemeBoundary,
             IR::CaptureBegin, IR::CaptureEnd, IR::CaptureEndBack, IR::Keep, IR::RepeatInit, IR::AtomicBegin, IR::AtomicEnd,
             IR::LookBegin, IR::LookEnd, IR::ShortestMatchFrom, IR::BeforeShortestMatch
          [0, 0]
        else [0, nil]
        end
      end

      # The ways to read the code `i` of the string after the case folding
      # `fold_str` by the case folding `fold` (of the IR) and on: `[n,
      # bytes]`, a character whose case folding is the `n` codes from it
      # (its bytes empty where the encoding has no character of the code).
      #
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

      # The bytes of the code, or none where the encoding has no character of
      # it.
      #
      #: (u32 code) -> String
      def encode(code)
        result, bytes = C.scheme_encode(scheme, code, C::SCHEME_MAX_CHAR_LEN)
        result[:status] == C::ENCODE_OK ? bytes : ''
      end

      # The scheme of the encoding.
      #
      #: () -> C::scheme_t
      def scheme = C.encoding_t(@enc)[:scheme]

      # The least and the most bytes of a character of the encoding.
      #
      #: () -> usize
      def min_len = C.scheme_info(scheme)[:min_len]

      #: () -> usize
      def max_len = C.scheme_info(scheme)[:max_len]

      # The least and the most bytes of the characters that the string after
      # the case folding `fold_str` by `fold` reads: by the ways to read each
      # code and on (`fold_options`). The code 0 is also an invalid byte
      # sequence.
      #
      #: (usize fold_str, usize fold) -> length
      def fold_length(fold_str, fold)
        n = @ir.fold_strs[fold_str].size
        # Those of the codes from each on (nil if no way reads them).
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

      # The edges of the matching that stays in the pattern: `[block, [min,
      # max]]`, the bytes read on the way (a call reads any). The subroutines,
      # the contents of the negative lookarounds and the shortest matches of
      # the absence operators are left out.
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

      # The number of the positive lookarounds around the beginning of each
      # block that the matching from the beginning of the pattern reaches by
      # the edges (nil for the others).
      #
      #: () -> Array[usize?]
      def depths
        depths = Array.new(@ir.blocks.size, nil) #: Array[usize?]
        depths[0] = 0
        queue = [0] #: Array[usize]
        k = 0 #: usize
        while k < queue.size
          block = queue[k]
          k += 1
          # Every block in the queue has its depth.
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

      # The number of the positive lookarounds around the position after the
      # operation `op`, from `depth` before it.
      #
      #: (usize depth, IR::op op) -> usize
      def depth_after(depth, op)
        case op
        when IR::LookBegin then depth + 1
        when IR::LookEnd then depth - 1
        else depth
        end
      end

      # The edges into each reached block: `[block, [min, max]]`.
      #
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

      # The bytes that the operations of each block read out of the
      # lookarounds (`[0, 0]` for a block that the matching does not reach,
      # which no path goes through).
      #
      #: () -> Array[length]
      def weights
        weights = [] #: Array[length]
        @depths.each_with_index { |depth, i| weights << (depth ? weight(i, depth) : [0, 0]) }
        weights
      end

      # The bytes that the operations of the block read out of the
      # lookarounds: `[min, max]`.
      #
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

      # The lengths of a character of a set: of one byte if they are of ASCII
      # in an encoding compatible with it (not the code 0, which an invalid
      # byte sequence is read as); in UTF-8, at most that of its largest code.
      #
      #: (Array[C::range] ranges) -> length
      def char_length_of_set(ranges)
        return [min_len, max_len] if ranges.empty? || ranges[0].first.zero?

        last = ranges.last.last
        return [1, 1] if C.scheme_info(scheme)[:flags].anybits?(C::SCHEME_FLAG_ASCII_COMPATIBLE) && last <= 0x7F
        return [1, utf_8_length(last)] if scheme == C::SCHEME_UTF_8

        [min_len, max_len]
      end

      # The length of the code in UTF-8.
      #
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

      # The blocks reached from the beginning that reach a match.
      #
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

      # The least bytes to the beginning of each reached block (Dijkstra's, by
      # a binary heap).
      #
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

      # Whether the item `a` comes after the item `b` in the heap: by the
      # bytes, then by the block.
      #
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
          # The first of the least of the children.
          child = (2 * i) + 1
          break if child >= heap.size

          child += 1 if child + 1 < heap.size && later?(heap[child], heap[child + 1])
          break unless later?(heap[i], heap[child])

          heap[i], heap[child] = heap[child], heap[i]
          i = child
        end
        top
      end

      # The most bytes to the beginning of each block that reaches a match
      # (nil for no bound): by the blocks that reach a match, in the order of
      # the edges (Kahn's). A block that a loop reaches is left out of the
      # order, and has none.
      #
      #: () -> Array[usize?]
      def longest
        dist = Array.new(@ir.blocks.size, nil) #: Array[usize?]
        topological_order.each do |block|
          if block.zero?
            dist[0] = 0
            next
          end
          # The most of the bytes by the edges from the blocks that reach a
          # match, if each has a bound.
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

      # The blocks that reach a match, in an order where each comes before
      # those it goes to, without those that a loop reaches.
      #
      #: () -> Array[usize]
      def topological_order
        ins = Array.new(@ir.blocks.size, 0) #: Array[usize]
        @ir.blocks.size.times do |block|
          next unless @reaches[block]

          @edges[block].each { |(succ, _)| ins[succ] += 1 if @reaches[succ] }
        end
        order = [] #: Array[usize]
        @ir.blocks.size.times { |block| order << block if @reaches[block] && ins[block].zero? }
        # Each block of the order in turn adds those after it that no other
        # block goes to.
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

      # The least and the most bytes to a match.
      #
      #: () -> length
      def match_lengths
        found = false
        min = 0 #: usize
        max = 0 #: usize
        bounded = true
        @ir.blocks.size.times do |block|
          # The blocks that reach a match are reached, with their distances.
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

      # The end of the string of the rank `rank`.
      #
      #: (u8 rank) -> end_anchor
      def end_anchor_of(rank)
        case rank
        when 1 then :end_string_loose
        when 2 then :end_string
        else :none
        end
      end

      # The rank of the end of the string that every path from the beginning
      # has: the greatest fixed point, by a work list (a block that does not
      # reach a match has the strongest).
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

      # The end that every path from the beginning of the block has, by those
      # of the blocks it goes to.
      #
      #: (usize block) -> u8
      def block_end_rank(block)
        rank = STRONGEST
        @edges[block].each { |(succ, _)| rank = [rank, @ranks[succ]].min }
        rank = 0 if match?(block)
        # The blocks of the work list are reached, with their depths.
        entry = @depths[block]
        return rank unless entry

        depth = entry
        @ir.blocks[block].ops.each do |op|
          depth = depth_after(depth, op)
          rank = [rank, rank_of(op.assertion)].max if depth.zero? && op.is_a?(IR::Assert)
        end
        rank
      end

      # The rank of the end of the string that an assertion has (0 for none).
      #
      #: (IR::assertion assertion) -> u8
      def rank_of(assertion)
        case assertion
        when :end_string_loose then 1
        when :end_string then 2
        else 0
        end
      end

      # The blocks that every path from the beginning to a match goes through,
      # from the beginning: those that dominate a node after the matches, by
      # the iterations of Cooper, Harvey and Kennedy over the blocks that reach
      # a match.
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
        # The index of each node in the order (of those in it).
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

      # The nodes from 0 by `succs` in the postorder of a depth-first search.
      #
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

      # The immediate dominator of each node of the order (0 for those out of
      # it).
      #
      #: (Array[usize] order, Array[Array[usize]] preds, Array[usize] index) -> Array[usize]
      def dominator_tree(order, preds, index)
        idom = Array.new(preds.size, 0) #: Array[usize]
        # Whether the immediate dominator of each node is known.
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
