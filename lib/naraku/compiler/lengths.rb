# frozen_string_literal: true

module Naraku
  class Compiler
    # The lengths of the paths of a pattern, in bytes read forward from where
    # the matching is tried: to the beginning of each block (`distance`), and
    # to a match (`min`, and `max`, nil for no bound); whether every match
    # ends at the end of the string (`end_anchor`: `:end_string` for `\z`,
    # `:end_string_loose` for `\Z`, or nil); and the blocks that every path to
    # a match goes through (`required_blocks`).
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
    class Lengths # :nodoc:
      # The assertions of the end of the string, from the weakest.
      END_ANCHORS = [nil, :end_string_loose, :end_string].freeze

      # The operations that read nothing.
      ZERO_WIDTH = [
        IR::Assert, IR::Peek, IR::WordBoundary, IR::NotWordBoundary, IR::GraphemeBoundary, IR::NotGraphemeBoundary,
        IR::CaptureBegin, IR::CaptureEnd, IR::CaptureEndBack, IR::Keep, IR::RepeatInit, IR::AtomicBegin,
        IR::AtomicEnd, IR::LookBegin, IR::LookEnd, IR::ShortestMatchFrom, IR::BeforeShortestMatch
      ].freeze

      attr_reader :min, :max, :end_anchor, :required_blocks

      def initialize(ir, enc)
        @ir = ir
        @enc = enc
        @fold_lengths = {}
        @edges = @ir.blocks.map { successors(it.term) }
        @depths = depths
        @weights = @depths.each_with_index.map { |depth, i| depth && weight(i, depth) }
        @preds = predecessors
        @reaches = reaching_match
        @min_dists = shortest
        @max_dists = longest
        @min, @max = match_lengths
        @end_anchor = END_ANCHORS[end_rank]
        @required_blocks = dominators
      end

      # The least and the most bytes (nil for no bound) from where the matching
      # is tried to the beginning of a block that reaches a match.
      def distance(block) = [@min_dists[block], @max_dists[block]]

      # The number of the positive lookarounds around the beginning of a block
      # (nil if the matching does not reach it).
      def depth(block) = @depths[block]

      # The bytes that an operation reads forward: `[min, max]` (max nil for
      # no bound).
      def op_length(op)
        case op
        when IR::Str then [@ir.strs[op.str].bytesize] * 2
        when IR::CharSet then char_length_of_set(@ir.sets[op.set])
        when IR::Any, IR::AnyButNewline then [@enc.min_len, @enc.max_len]
        when IR::GraphemeCluster then [@enc.min_len, nil]
        when IR::StrFold then @fold_lengths[[op.fold_str, op.fold]] ||= fold_length(op.fold_str, op.fold)
        when *ZERO_WIDTH then [0, 0]
        else [0, nil]
        end
      end

      # The ways to read the code `i` of the string after the case folding
      # `fold_str` by the case folding `fold` (of the IR) and on: `[n,
      # bytes]`, a character whose case folding is the `n` codes from it.
      def fold_options(fold_str, fold, i)
        codes = @ir.fold_strs[fold_str]
        mode, *case_fold = @ir.folds[fold]
        case_fold = CaseFold.from_ext(*case_fold)
        mode = Encoding::MODES.key(mode)
        options = @enc.unfold(codes[i, Encoding::MAX_FOLD_LEN], case_fold, mode:).map { |n, c| [n, encode(c)] }
        options << [1, encode(codes[i])] if @enc.fold(codes[i], case_fold, mode:) == [codes[i]]
        options
      end

      private

      def encode(code)
        status, bytes = @enc.encode_with_status(code)
        status == :ok ? bytes : nil
      end

      # The least and the most bytes of the characters that the string after
      # the case folding `fold_str` by `fold` reads: by the ways to read each
      # code and on (`fold_options`). The code 0 is also an invalid byte
      # sequence.
      def fold_length(fold_str, fold)
        n = @ir.fold_strs[fold_str].size
        mins = Array.new(n + 1)
        maxs = Array.new(n + 1)
        mins[n] = maxs[n] = 0
        (n - 1).downto(0) do |i|
          ways = fold_ways(fold_str, fold, i).select { |k, _, _| i + k <= n && mins[i + k] }
          next if ways.empty?

          mins[i] = ways.map { |k, a, _| a + mins[i + k] }.min
          maxs[i] = ways.map { |k, _, b| b + maxs[i + k] }.max
        end
        return [mins[0], maxs[0]] if mins[0]

        [((n + Encoding::MAX_FOLD_LEN - 1) / Encoding::MAX_FOLD_LEN) * @enc.min_len, n * @enc.max_len]
      end

      def fold_ways(fold_str, fold, i)
        return [[1, @enc.min_len, @enc.max_len]] if @ir.fold_strs[fold_str][i].zero?

        fold_options(fold_str, fold, i).filter_map { |k, bytes| bytes && [k, bytes.bytesize, bytes.bytesize] }
      end

      # The edges of the matching that stays in the pattern: `[block, [min,
      # max]]`, the bytes read on the way (a call reads any). The subroutines,
      # the contents of the negative lookarounds and the shortest matches of
      # the absence operators are left out.
      def successors(term)
        case term
        when IR::Goto then [[term.block, [0, 0]]]
        when IR::Split then term.blocks.map { [it, [0, 0]] }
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
      def depths
        depths = Array.new(@ir.blocks.size)
        depths[0] = 0
        queue = [0]
        until queue.empty?
          block = queue.shift
          depth = depths[block] + @ir.blocks[block].ops.sum { look_step(it) }
          targets(block).each do |succ|
            next if depths[succ]

            depths[succ] = depth
            queue << succ
          end
        end
        depths
      end

      def targets(block) = @edges[block].map(&:first)

      def sources(block) = @preds[block].map(&:first)

      def look_step(op)
        case op
        when IR::LookBegin then 1
        when IR::LookEnd then -1
        else 0
        end
      end

      # The edges into each reached block: `[block, [min, max]]`.
      def predecessors
        preds = Array.new(@ir.blocks.size) { [] }
        @edges.each_with_index do |succs, i|
          next unless @depths[i]

          succs.each { |succ, len| preds[succ] << [i, len] }
        end
        preds
      end

      # The bytes that the operations of the block read out of the
      # lookarounds: `[min, max]`.
      def weight(block, depth)
        min = 0
        max = 0
        @ir.blocks[block].ops.each do |op|
          depth += look_step(op)
          next unless depth.zero?

          a, b = op_length(op)
          min += a
          max = b && max && (max + b)
        end
        [min, max]
      end

      # The lengths of a character of a set: of one byte if they are of ASCII
      # in an encoding compatible with it (not the code 0, which an invalid
      # byte sequence is read as); in UTF-8, at most that of its largest code.
      def char_length_of_set(ranges)
        return [@enc.min_len, @enc.max_len] if ranges.empty? || ranges[0][0].zero?

        last = ranges[-1][1]
        return [1, 1] if @enc.ascii_compatible? && last <= 0x7F
        return [1, utf_8_length(last)] if @enc.scheme == :utf_8 # rubocop:disable Naming/VariableNumber

        [@enc.min_len, @enc.max_len]
      end

      # The length of the code in UTF-8.
      def utf_8_length(code)
        if code <= 0x7F then 1
        elsif code <= 0x7FF then 2
        elsif code <= 0xFFFF then 3
        else 4
        end
      end

      def match?(block) = @ir.blocks[block].term.is_a?(IR::Match)

      # The blocks reached from the beginning that reach a match.
      def reaching_match
        reaches = Array.new(@ir.blocks.size, false)
        queue = @ir.blocks.each_index.select { @depths[it] && match?(it) }
        queue.each { reaches[it] = true }
        until queue.empty?
          sources(queue.shift).each do |pred|
            next if reaches[pred]

            reaches[pred] = true
            queue << pred
          end
        end
        reaches
      end

      # The least bytes to the beginning of each reached block (Dijkstra's, by
      # a binary heap).
      def shortest
        dist = Array.new(@ir.blocks.size)
        heap = [[0, 0]]
        until heap.empty?
          d, block = heap_pop(heap)
          next if dist[block]

          dist[block] = d
          out = d + @weights[block][0]
          @edges[block].each { |succ, (a, _)| heap_push(heap, [out + a, succ]) unless dist[succ] }
        end
        dist
      end

      def heap_push(heap, item)
        heap << item
        i = heap.size - 1
        while i.positive? && (heap[(i - 1) / 2] <=> heap[i]).positive?
          heap[(i - 1) / 2], heap[i] = heap[i], heap[(i - 1) / 2]
          i = (i - 1) / 2
        end
      end

      def heap_pop(heap)
        top = heap[0]
        last = heap.pop
        return top if heap.empty?

        heap[0] = last
        i = 0
        loop do
          child = [(2 * i) + 1, (2 * i) + 2].select { it < heap.size }.min_by { heap[it] }
          break unless child && (heap[i] <=> heap[child]).positive?

          heap[i], heap[child] = heap[child], heap[i]
          i = child
        end
        top
      end

      # The most bytes to the beginning of each block that reaches a match
      # (nil for no bound): by the blocks that reach a match, in the order of
      # the edges (Kahn's). A block that a loop reaches is left out of the
      # order, and has none.
      def longest
        dist = Array.new(@ir.blocks.size)
        topological_order.each do |block|
          if block.zero?
            dist[0] = 0
            next
          end
          ins = @preds[block].filter_map do |pred, (_, b)|
            next unless @reaches[pred]

            dist[pred] && @weights[pred][1] && b ? dist[pred] + @weights[pred][1] + b : :none
          end
          dist[block] = ins.include?(:none) ? nil : ins.max
        end
        dist
      end

      # The blocks that reach a match, in an order where each comes before
      # those it goes to, without those that a loop reaches.
      def topological_order
        blocks = @reaches.each_index.select { @reaches[it] }
        ins = Array.new(@ir.blocks.size, 0)
        blocks.each { |b| targets(b).each { |succ| ins[succ] += 1 if @reaches[succ] } }
        queue = blocks.select { ins[it].zero? }
        order = []
        until queue.empty?
          block = queue.shift
          order << block
          targets(block).each do |succ|
            next unless @reaches[succ]

            ins[succ] -= 1
            queue << succ if ins[succ].zero?
          end
        end
        order
      end

      # The least and the most bytes to a match.
      def match_lengths
        ends = @ir.blocks.each_index.select { @reaches[it] && match?(it) }
        return [0, nil] if ends.empty?

        min = ends.map { @min_dists[it] + @weights[it][0] }.min
        max = ends.map { @max_dists[it] && @weights[it][1] && (@max_dists[it] + @weights[it][1]) }
        [min, max.all? ? max.max : nil]
      end

      # The rank in `END_ANCHORS` of the end that every path from the
      # beginning has: the greatest fixed point, by a work list (a block that
      # does not reach a match has the strongest).
      def end_rank
        @ranks = Array.new(@ir.blocks.size, END_ANCHORS.size - 1)
        queue = @ir.blocks.each_index.select { @depths[it] }
        queued = Array.new(@ir.blocks.size, false)
        queue.each { queued[it] = true }
        until queue.empty?
          block = queue.shift
          queued[block] = false
          rank = block_end_rank(block)
          next if rank == @ranks[block]

          @ranks[block] = rank
          sources(block).each do |pred|
            next if queued[pred]

            queued[pred] = true
            queue << pred
          end
        end
        @ranks[0]
      end

      # The end that every path from the beginning of the block has, by those
      # of the blocks it goes to.
      def block_end_rank(block)
        b = @ir.blocks[block]
        rank = match?(block) ? 0 : @edges[block].map { @ranks[it[0]] }.min || (END_ANCHORS.size - 1)
        depth = @depths[block] + b.ops.sum { look_step(it) }
        b.ops.reverse_each do |op|
          depth -= look_step(op)
          next unless depth.zero? && op.is_a?(IR::Assert)

          index = END_ANCHORS.index(op.assertion)
          rank = [rank, index].max if index
        end
        rank
      end

      # The blocks that every path from the beginning to a match goes through,
      # from the beginning: those that dominate a node after the matches, by
      # the iterations of Cooper, Harvey and Kennedy over the blocks that reach
      # a match.
      def dominators
        return [] unless @reaches[0]

        sink = @ir.blocks.size
        succs = Array.new(sink + 1) { [] }
        preds = Array.new(sink + 1) { [] }
        @reaches.each_index do |b|
          next unless @reaches[b]

          targets = @edges[b].filter_map { |succ, _| succ if @reaches[succ] }
          targets << sink if match?(b)
          targets.uniq.each do |succ|
            succs[b] << succ
            preds[succ] << b
          end
        end
        order = postorder(succs)
        index = Array.new(sink + 1)
        order.each_with_index { |b, i| index[b] = i }
        idom = dominator_tree(order, preds, index)
        chain = []
        b = idom[sink]
        until b.zero?
          chain << b
          b = idom[b]
        end
        chain << 0
        chain.reverse
      end

      # The nodes from 0 by `succs` in the postorder of a depth-first search.
      def postorder(succs)
        order = []
        seen = Array.new(succs.size, false)
        seen[0] = true
        stack = [[0, 0]]
        until stack.empty?
          node, i = stack[-1]
          if i < succs[node].size
            stack[-1][1] += 1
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

      def dominator_tree(order, preds, index)
        idom = Array.new(preds.size)
        idom[0] = 0
        changed = true
        while changed
          changed = false
          order.reverse_each do |b|
            next if b.zero?

            dom = preds[b].select { idom[it] }.reduce { |x, y| intersect(x, y, idom, index) }
            next if dom.nil? || idom[b] == dom

            idom[b] = dom
            changed = true
          end
        end
        idom
      end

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
