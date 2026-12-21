# frozen_string_literal: true

module Naraku
  class Compiler
    # @nodoc
    class TreeReads
      # @rbs!
      #   # @kikyo fields: node unit
      #   type trie_edge = [usize, String]
      #
      #   # The node where the way ends, and the bytes it reads.
      #   # @kikyo fields: node bytes
      #   type trie_way = [usize, String]

      # @rbs @nodes: Array[Runtime::flat_node_t]
      # @rbs @exprs: Array[Runtime::flat_class_expr_t]
      # @rbs @enc: C::Encoding
      # @rbs @names: Names
      # @rbs @folds: CaseFolds
      # @rbs @trie_units: Array[String]
      # @rbs @trie_children: Array[Array[usize]]
      # @rbs @trie_terminals: Array[bool]
      # @rbs @trie_indices: Hash[trie_edge, usize]

      #: (Array[Runtime::flat_node_t] nodes, Array[Runtime::flat_class_expr_t] exprs, C::Encoding enc, Names names,
      #   CaseFolds folds) -> void
      def initialize(nodes, exprs, enc, names, folds)
        @nodes = nodes
        @exprs = exprs
        @enc = enc
        @names = names
        @folds = folds
        @trie_units = []
        @trie_children = []
        @trie_terminals = []
        @trie_indices = {}
      end

      # Under `i`, a literal reads the characters whose case foldings, joined,
      # are its case folding; the codes that only their own characters fold to
      # are read as their bytes.
      #
      #: (usize i, String buf) -> Array[Array[u32]]
      def literal_parts(i, buf)
        node = @nodes[i]
        folded = [] #: Array[u32]
        codes_of(buf).each { |code| @folds.fold(code, node[:case_fold], node[:charset_mode]).each { folded << it } }
        parts = [] #: Array[Array[u32]]
        last_others = false
        folded.each do |code|
          others = folded_from_others?(code, i)
          if parts.empty? || others != last_others
            parts << [code]
          else
            parts.last << code
          end
          last_others = others
        end
        parts
      end

      #: (u32 code, usize i) -> bool
      def folded_from_others?(code, i)
        node = @nodes[i]
        @folds.folded_from_others?(code, node[:case_fold], node[:charset_mode])
      end

      #: (String bytes) -> Array[u32]
      def codes_of(bytes)
        codes = [] #: Array[u32]
        pos = 0 #: usize
        while pos < bytes.bytesize
          char = C.scheme_next(scheme, bytes.byteslice(pos, bytes.bytesize - pos))
          codes << char[:code]
          pos += char[:len]
        end
        codes
      end

      #: (u32 code) -> String
      def encode(code)
        result, bytes = C.scheme_encode(scheme, code, C::SCHEME_MAX_CHAR_LEN)
        status = result[:status]
        raise "cannot encode #{code}: #{status}" unless status == C::ENCODE_OK

        bytes
      end

      #: (Array[u32] codes) -> String
      def encode_all(codes)
        bytes = [] #: Array[u8]
        codes.each do |code|
          char = encode(code)
          char.bytesize.times { bytes << char.getbyte(it) }
        end
        bytes.pack('C*')
      end

      #: (usize i) -> String
      def char_name_bytes(i)
        node = @nodes[i]
        expr = @exprs[node[:expr]]
        _, codes = @names.char_name(expr[:name], expr[:name_offset], expr[:name_length], node[:charset_mode],
                                    node[:flags].anybits?(Runtime::FLAT_NODE_FLAG_STRING_ESCAPES))
        encode_all(codes)
      end

      #: () -> String
      def crlf = encode_all([0x0D, 0x0A])

      #: () -> Array[C::code_range]
      def newlines
        codes = [0x0A, 0x0B, 0x0C, 0x0D] #: Array[u32]
        if C.scheme_info(scheme)[:flags].anybits?(C::SCHEME_FLAG_UNICODE_CODES)
          codes << 0x85
          codes << 0x2028
          codes << 0x2029
        end
        CodeRanges.normalize(codes.map { it..it })
      end

      #: (usize i, Array[u32] folded, bool forward) -> Array[Array[u32]]
      def folded_firsts(i, folded, forward)
        node = @nodes[i]
        result = [] #: Array[Array[u32]]
        n = 1 #: usize
        while n < folded.size
          first = forward ? folded[0, n] : folded[folded.size - n, n]
          result << @folds.folding_to(first, node[:case_fold], node[:charset_mode])
          n += 1
        end
        result
      end

      #: (Array[u32] folded, usize n, bool forward) -> Array[u32]
      def folded_rest(folded, n, forward) = forward ? folded[n, folded.size - n] : folded[0, folded.size - n]

      #: (Array[Array[u32]] sequences, bool forward) -> usize
      def new_trie(sequences, forward)
        root = add_trie_node('')
        sequences.each do |codes|
          node = root
          k = 0 #: usize
          while k < codes.size
            char = encode(forward ? codes[k] : codes[codes.size - 1 - k])
            if forward
              char.bytesize.times do |b|
                unit = [char.getbyte(b)] #: Array[u8]
                node = trie_child(node, unit.pack('C*'))
              end
            else
              node = trie_child(node, char)
            end
            k += 1
          end
          @trie_terminals[node] = true
        end
        root
      end

      #: (usize node) -> bool
      def trie_terminal?(node) = @trie_terminals[node]

      # The ways from a node read different units, so at most one can match.
      #
      #: (usize node, bool forward) -> Array[trie_way]
      def trie_ways(node, forward)
        ways = [] #: Array[trie_way]
        @trie_children[node].each do |first|
          path = [first] #: Array[usize]
          child = first
          while @trie_children[child].size == 1 && !@trie_terminals[child]
            child = @trie_children[child].first
            path << child
          end
          bytes = [] #: Array[u8]
          path.size.times do |k|
            unit = @trie_units[path[forward ? k : path.size - 1 - k]]
            unit.bytesize.times { bytes << unit.getbyte(it) }
          end
          ways << [child, bytes.pack('C*')]
        end
        ways
      end

      #: (Array[u32] nums) -> Array[u32]
      def self.descending(nums)
        sorted = nums.sort
        result = [] #: Array[u32]
        sorted.size.times { result << sorted[sorted.size - 1 - it] }
        result
      end

      private

      #: () -> C::scheme_t
      def scheme = C.encoding_t(@enc)[:scheme]

      #: (usize node, String unit) -> usize
      def trie_child(node, unit)
        key = [node, unit] #: trie_edge
        @trie_indices[key] ||= add_trie_child(node, unit)
      end

      #: (usize node, String unit) -> usize
      def add_trie_child(node, unit)
        child = add_trie_node(unit)
        @trie_children[node] << child
        child
      end

      #: (String unit) -> usize
      def add_trie_node(unit)
        @trie_units << unit
        @trie_children << []
        @trie_terminals << false
        @trie_units.size - 1
      end
    end
  end
end
