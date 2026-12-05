# frozen_string_literal: true

module Naraku
  class Compiler
    # The prefilter of a program (`ink_prefilter_t`): conditions at the
    # positions from which the matching may succeed, which a search checks
    # before it tries a position. They are made from the paths of the pattern
    # to a match (`Lengths`):
    #
    # - if every path has `\A` or `\G` before it reads anything, the matching
    #   may succeed only from that position; with `^`, only from the
    #   beginning of a line;
    # - if every path reads some characters of known bytes (strings,
    #   characters of sets of one character, characters of sets of characters
    #   of one byte, and strings under `i` whose characters fold from
    #   characters of the same length alone), only from a position from
    #   which, at a distance, the bytes in a row are in the sets of the bytes
    #   that they may read (the needle): the one of the rows that it rules out
    #   the most positions by (`score`);
    # - if each path reads some known bytes first, only from a position where
    #   one of them begins (a set of literals, `prefix_literals`), if they
    #   rule out more positions than the needle, which is not where the
    #   matching begins nor at no bounded distance, and are not literals of
    #   one byte each that a search finds faster by the table of the first
    #   bytes below (`few_first_bytes?`);
    # - unless the needle is where the matching begins, only from a position
    #   whose byte (or the end of the string) is in the set of the first bytes
    #   of the pattern (`FirstBytes`), if it is not all of them; and if every
    #   path begins with a loop of characters of one byte in that set, right
    #   before the needle, only from the run of those bytes before a needle
    #   (`loop_before_needle?`);
    # - only from where the least bytes of a match are left, and, if every
    #   match ends at the end of the string (`\z` or `\Z`), from where the most
    #   bytes of a match reach it;
    # - if every path begins with `.*`, a search goes on after a failed try
    #   from after the next newline, or stops if `.` reads it.
    #
    # The operations that read nothing (the assertions, the boundaries, the
    # captures, `\K`, and the lookarounds) are skipped in the rows: they do
    # not move the position, and the matching after them reads the characters
    # after them there. The contents of a lookahead are rows from its
    # position.
    class Prefilter
      # The operations that read nothing and move nowhere.
      ZERO_WIDTH = [
        IR::Assert, IR::Peek, IR::WordBoundary, IR::NotWordBoundary, IR::GraphemeBoundary, IR::NotGraphemeBoundary,
        IR::CaptureBegin, IR::CaptureEnd, IR::Keep, IR::RepeatInit, IR::AtomicBegin, IR::AtomicEnd
      ].freeze

      # The most sets of the bytes of a needle of sets (those at its
      # beginning are a condition too).
      MAX_SETS = 32

      # The least value (`value`) of a needle at no bounded distance: a search
      # finds it only to know that it is still there after a position.
      MIN_UNBOUNDED_VALUE = 8.0

      # The least value of a needle of sets: a search for sets of many bytes
      # each is slower than one for the first bytes alone.
      MIN_SETS_VALUE = 4.0

      # The bytes from the most common in the strings to the less common: the
      # space and the letters of English text by their frequency. The other
      # bytes are ranked by `rank`.
      COMMON = ' etaoinshrdlcumwfgypbvkjxqz'.b.freeze

      NO_BOUND = Program::PREFILTER_NO_BOUND

      # The most literals of a set of literals (`INK_TEDDY_MAX_LITERALS`), and
      # the most bytes of each.
      MAX_LITERALS = 64
      MAX_LITERAL_LEN = 16

      # The most places on the paths where the literals are looked for.
      MAX_LITERAL_STATES = 4096

      # The most bytes of the table of the first bytes that a search finds by
      # `memchr` or by SIMD instead of the table.
      MAX_SEARCHED_BYTES = 3

      def initialize(ir, enc, first_bytes)
        @ir = ir
        @enc = enc
        @first_bytes = first_bytes
        @lengths = Lengths.new(ir, enc)
      end

      # The prefilter: `[kind, str, offset, offset2, min_distance,
      # max_distance, flags, head, min_len, max_to_end]` (see
      # `ink_prefilter_t`).
      def to_a
        lengths = [bound(@lengths.min, NO_BOUND - 1), max_to_end]
        return [Program::PREFILTER_BEGIN_STRING, 0, 0, 0, 0, 0, 0, 0, *lengths] if starts_with?(:begin_string)
        return [Program::PREFILTER_BEGIN_MATCHING, 0, 0, 0, 0, 0, 0, 0, *lengths] if starts_with?(:begin_matching)

        flags = 0
        flags |= Program::PREFILTER_LINE_HEAD if starts_with?(:begin_line)
        case dot_star
        when :once then flags |= Program::PREFILTER_ONCE
        when :next_line then flags |= Program::PREFILTER_NEXT_LINE
        end
        needle = best_needle
        needle = literals_needle(needle) || needle
        head = 0
        unless needle && needle[2].zero? && needle[3]&.zero?
          table = head_table
          needle ||= single_byte(table)
          if table && !(needle && needle[2].zero? && needle[3]&.zero?)
            flags |= Program::PREFILTER_HEAD
            flags |= Program::PREFILTER_LOOP_BEFORE_NEEDLE if loop_before_needle?(needle)
            head = @ir.str(table)
          end
        end
        [*needle_fields(needle), flags, head, *lengths]
      end

      private

      def bound(value, limit) = value && value <= limit ? value : NO_BOUND

      # If every match ends at the end of the string, the most bytes from where
      # it is tried to the end (with those of a newline before it for `\Z`).
      def max_to_end
        return NO_BOUND unless @lengths.end_anchor != :none && @lengths.max

        newline = @lengths.end_anchor == :end_string_loose ? (encode(0x0A)&.bytesize || @enc.max_len) : 0
        bound(@lengths.max + newline, NO_BOUND - 1)
      end

      # ----------------------------------------------------------------------
      # The beginnings of the paths
      # ----------------------------------------------------------------------

      # Whether every path from the beginning of the pattern meets the
      # assertion `kind` before it reads anything.
      def starts_with?(kind)
        seen = {}
        queue = [0]
        until queue.empty?
          block = queue.pop
          next if seen[block]

          seen[block] = true
          met = meets_first(@ir.blocks[block].ops, kind)
          return false if met.nil?
          next if met

          nexts = next_blocks(@ir.blocks[block].term)
          return false unless nexts

          queue.concat(nexts)
        end
        true
      end

      # Whether the operations meet the assertion `kind` before they read
      # anything (nil if they read first).
      def meets_first(ops, kind)
        i = 0
        while i < ops.size
          op = ops[i]
          case op
          when IR::Assert then return true if op.assertion == kind
          when *ZERO_WIDTH then nil
          when IR::LookBegin
            i = look_end_index(ops, i)
            return nil unless i
          else return nil
          end
          i += 1
        end
        false
      end

      # The blocks where the matching may go on after a terminator before it
      # reads anything, or nil if it may read or go elsewhere.
      def next_blocks(term)
        case term
        when IR::Goto then [term.block]
        when IR::Split then term.blocks
        when IR::Repeat then @ir.repeats[term.repeat][0].positive? ? [term.body] : [term.body, term.exit]
        when IR::RepeatEnd then [term.head, term.exit]
        when IR::IfSet, IR::IfSetLevel then [term.yes, term.no]
        when IR::NegLook then [term.after]
        end
      end

      # The index of the end of the positive lookaround that the operation `i`
      # of `ops` begins, if it is in them.
      def look_end_index(ops, i)
        look = ops[i].look
        ((i + 1)...ops.size).find { ops[it].is_a?(IR::LookEnd) && ops[it].look == look }
      end

      # How every path begins with `.*` (`dot_star_dot`): `:once` if each
      # `.` reads newlines and has nothing before it, `:next_line` if not;
      # nil if a path does not begin with one (after captures that are not
      # referred to, `\K` and `^`).
      #
      # If the matching fails from a position, `.*` there reads up to the next
      # newline (or to the end, if it reads newlines) in every way that it
      # does from a position after it: the matching fails from those too. The
      # captures around it begin at the position, and must not be referred
      # to. Before `.*` that reads newlines, `^` lets the matching fail from a
      # position but succeed from a later beginning of a line, which is after
      # the next newline.
      def dot_star
        referenced = referenced_groups
        kinds = []
        seen = {}
        queue = [[0, false]]
        until queue.empty?
          block, line = queue.pop
          next if seen[[block, line]]

          seen[[block, line]] = true
          dot = dot_star_dot(block)
          if dot
            kinds << (dot == IR::Any && !line ? :once : :next_line)
            next
          end
          @ir.blocks[block].ops.each do |op|
            case op
            when IR::CaptureBegin then return nil if referenced[op.group]
            when IR::Keep then nil
            when IR::Assert
              return nil unless op.assertion == :begin_line

              line = true
            else return nil
            end
          end
          term = @ir.blocks[block].term
          nexts =
            case term
            when IR::Goto then [term.block]
            when IR::Split then term.blocks
            end
          return nil unless nexts

          nexts.each { queue << [it, line] }
        end
        return nil if kinds.empty?

        kinds.all?(:once) ? :once : :next_line
      end

      # The class of the operation of `.` (`IR::Any` or `IR::AnyButNewline`)
      # of a loop of `.*` (greedy or not) that begins at the block, or nil if
      # it is not one.
      def dot_star_dot(block)
        head = @ir.blocks[block]
        return nil unless head.ops.empty? && head.term.is_a?(IR::Split) && head.term.blocks.size == 2

        head.term.blocks.each do |body|
          b = @ir.blocks[body]
          next unless b.term.is_a?(IR::Goto) && b.term.block == block && b.ops.size == 1 &&
                      [IR::Any, IR::AnyButNewline].include?(b.ops[0].class)
          # Entered from one block, and from its body.
          next unless predecessors_of(block).size == 2 && predecessors_of(body) == [block]

          return b.ops[0].class
        end
        nil
      end

      def predecessors_of(block)
        @predecessors ||= @ir.blocks.each_index.with_object(Hash.new { |h, k| h[k] = [] }) do |b, preds|
          @ir.successors(@ir.blocks[b].term).each { preds[it] << b }
        end
        @predecessors[block]
      end

      # The groups that a back reference or a condition refers to.
      def referenced_groups
        groups = {}
        @ir.blocks.each do |b|
          b.ops.each do |op|
            @ir.group_lists[op.groups].each { groups[it] = true } if IR::BACK_REFS.include?(op.class)
          end
          groups[b.term.group] = true if [IR::IfSet, IR::IfSetLevel].include?(b.term.class)
        end
        groups
      end

      # ----------------------------------------------------------------------
      # The needles
      # ----------------------------------------------------------------------

      # The needle that rules out the most positions: `[kind, sets, min, max]`
      # (`kind` `:literal` or `:sets`, `sets` the sets of the bytes, and the
      # least and the most bytes from the position to it, max nil for no
      # bound), or nil.
      def best_needle
        needles = @lengths.required_blocks.flat_map { block_rows(it) }.flat_map { needles_of(*it) }
        needles.reject! { |kind, sets, min, max| kind == :sets && sets.size == 1 && min.zero? && max&.zero? }
        needles.reject! { |kind, sets, _, max| max.nil? && value(kind, sets) < MIN_UNBOUNDED_VALUE }
        needles.reject! { |kind, sets, _, _| kind == :sets && value(kind, sets) < MIN_SETS_VALUE }
        needles.max_by { |needle| [score(needle), -needle[2], needle[1].size] }
      end

      # The rows of the bytes that every path reads from the beginning of the
      # block (if it is out of the lookarounds), and on: `[sets, [min, max]]`.
      def block_rows(block)
        rows = []
        return rows unless @lengths.depth(block)&.zero?

        pos = @lengths.distance(block)
        return rows unless pos[0]

        row = [[], pos]
        seen = {}
        while block && !seen[block] && pos
          seen[block] = true
          pos = scan(@ir.blocks[block].ops, pos, row, rows)
          block = next_block(@ir.blocks[block].term)
        end
        flush(row, rows)
        rows
      end

      # Scans the operations from the position `pos` (`[min, max]`), adding
      # the bytes that they read to the row `row` (`[sets, its position]`) and
      # the rows that end to `rows`; returns the position after them, or nil
      # if they leave the position unknown (in a lookaround that goes on in
      # another block).
      def scan(ops, pos, row, rows)
        i = 0
        while i < ops.size
          op = ops[i]
          case op
          when IR::LookBegin
            j = look_end_index(ops, i)
            return nil unless j

            unless @ir.looks[op.look][2]
              inner = [[], pos]
              scan(ops[(i + 1)...j], pos, inner, rows)
              flush(inner, rows)
            end
            i = j
          when *ZERO_WIDTH then nil
          else pos = scan_op(op, pos, row, rows)
          end
          i += 1
        end
        pos
      end

      def scan_op(op, pos, row, rows)
        sets, all = known_sets(op)
        if sets && !sets.empty?
          row[1] = pos if row[0].empty?
          row[0].concat(sets)
        end
        return add(pos, [sets.size, sets.size]) if all

        flush(row, rows)
        pos = add(pos, @lengths.op_length(op))
        row[1] = pos
        pos
      end

      def add(pos, len) = [pos[0] + len[0], pos[1] && len[1] && (pos[1] + len[1])]

      def flush(row, rows)
        rows << [row[0], row[1]] unless row[0].empty?
        row[0] = []
      end

      # The block where the row goes on after a terminator, or nil: after a
      # move, the first iteration of a repetition that has one, or after a
      # negative lookaround (where the matching goes on at the position).
      def next_block(term)
        case term
        when IR::Goto then term.block
        when IR::Repeat then @ir.repeats[term.repeat][0].positive? ? term.body : nil
        when IR::NegLook then term.after
        end
      end

      # The sets of the bytes that the operation reads, and whether they are
      # all that it reads (nil if it reads none of known bytes).
      def known_sets(op)
        case op
        when IR::Str then [@ir.strs[op.str].bytes.map { 1 << it }, true]
        when IR::CharSet
          sets = sets_of_set(op.set)
          sets && [sets, true]
        when IR::StrFold then fold_sets(op.fold_str, op.fold)
        end
      end

      # The needles of a row: the row (its first `MAX_SETS` sets, if they are
      # not all of one byte), and its rows of single bytes.
      def needles_of(sets, (min, max))
        return [[:literal, sets, min, max]] if sets.all? { single?(it) }

        needles = [[:sets, sets.take(MAX_SETS), min, max]]
        i = 0
        while i < sets.size
          j = i
          j += 1 while j < sets.size && single?(sets[j])
          needles << [:literal, sets[i...j], min + i, max && (max + i)] if j > i
          i = j + 1
        end
        needles
      end

      # How many positions a needle rules out (a guess): its value, divided by
      # the number of the distances from the position to it (by 20 if they
      # are not bounded).
      def score((kind, sets, min, max)) = value(kind, sets) * (max ? 1.0 / (max - min + 1) : 0.05)

      # How rare the bytes of a needle are in the strings (a guess), more for a
      # literal, which a search finds faster.
      def value(kind, sets) = sets.sum { value_of_set(it) } * (kind == :literal ? 2.0 : 1.0)

      def value_of_set(set)
        count = set.to_s(2).count('1')
        return 4.0 + ((255 - rank(set.bit_length - 1)) / 64.0) if count == 1

        [6.0 - Math.log2(count), 0.0].max
      end

      # The fields of the needle: `[kind, str, offset, offset2, min_distance,
      # max_distance]`. A search for a literal looks for its rarest byte and
      # the next rarest at another offset together (`offset` and `offset2`).
      def needle_fields(needle)
        return [Program::PREFILTER_NONE, 0, 0, 0, 0, 0] unless needle

        kind, sets, min, max = needle
        fields = [bound(min, NO_BOUND - 1), bound(max, NO_BOUND - 1)]
        return [Program::PREFILTER_SETS, @ir.str(pack_sets(sets)), 0, 0, *fields] if kind == :sets
        return [Program::PREFILTER_LITERALS, @ir.str(pack_literals(sets)), 0, 0, *fields] if kind == :literals

        bytes = sets.map { it.bit_length - 1 }.pack('C*')
        offset, offset2 = (0...bytes.bytesize).sort_by { [rank(bytes.getbyte(it)), it] }
        [Program::PREFILTER_LITERAL, @ir.str(bytes), offset, offset2 || offset, *fields]
      end

      # The sets of the bytes of a character of the set `set`, or nil: the
      # bytes of the character of a set of one, or the bytes of a set of
      # characters of one byte. The code 0 is out of them, as an invalid byte
      # sequence is read as it.
      def sets_of_set(set)
        ranges = @ir.sets[set]
        return nil if ranges.empty? || ranges[0][0].zero?

        if ranges.size == 1 && ranges[0][0] == ranges[0][1]
          bytes = encode(ranges[0][0])
          return bytes&.bytes&.map { 1 << it }
        end
        return nil unless @enc.ascii_compatible? && ranges[-1][1] <= 0x7F

        [ranges.sum { |first, last| ((1 << (last - first + 1)) - 1) << first }]
      end

      # The sets of the bytes of the characters that the string after the case
      # folding `fold_str` by the case folding `fold` (of the IR) reads, while
      # the characters that fold to each of its codes are of the same length,
      # and none folds to codes from it on, more than one; and whether they
      # are those of all the codes.
      def fold_sets(fold_str, fold)
        sets = []
        @ir.fold_strs[fold_str].each_index do |i|
          encoded = fold_variants(fold_str, fold, i)
          return [sets, false] unless encoded

          encoded[0].bytesize.times { |j| sets << encoded.map { 1 << it.getbyte(j) }.reduce(:|) }
        end
        [sets, true]
      end

      # The bytes of the characters that fold to the code `i` of the string, if
      # they are of the same length and none folds to its codes from it on,
      # more than one; otherwise nil.
      def fold_variants(fold_str, fold, i)
        return nil if @ir.fold_strs[fold_str][i].zero?

        options = @lengths.fold_options(fold_str, fold, i)
        return nil if options.empty? || options.any? { |n, bytes| n > 1 || bytes.empty? }

        encoded = options.map { it[1] }
        encoded.map(&:bytesize).uniq.size == 1 ? encoded : nil
      end

      def encode(code)
        status, bytes = @enc.encode_with_status(code)
        status == :ok ? bytes : nil
      end

      def single?(set) = set.nobits?(set - 1)

      # The sets as a string: 32 bytes each, the bit `b % 8` of the byte `b /
      # 8` for the byte `b`.
      def pack_sets(sets) = sets.flat_map { |set| Array.new(32) { (set >> (8 * it)) & 0xFF } }.pack('C*')

      # The literals as a string: each a byte of its length and its bytes.
      def pack_literals(literals) = literals.sort.map { [it.bytesize].pack('C') + it }.join.b

      # ----------------------------------------------------------------------
      # The literals at the beginning
      # ----------------------------------------------------------------------

      # The needle of the set of the literals that every match begins with
      # (`[:literals, literals, 0, 0]`), if it has more than one and rules out
      # more positions than the needle `best`, or there is none; nil if
      # `best` is where the matching begins, or at no bounded distance (a
      # search finds it first, and tries no position where it is not after).
      # Nil too for literals of one byte each when the table of the first
      # bytes has few bytes: a search finds them by the bytes, faster than
      # Teddy, which takes longer for each literal that it finds.
      def literals_needle(best)
        return nil if best && (best[3].nil? || best[3].zero?)

        literals = prefix_literals
        return nil unless literals && literals.size > 1
        return nil if best && literals_value(literals) <= score(best)
        return nil if literals.all? { it.bytesize == 1 } && few_first_bytes?

        [:literals, literals, 0, 0]
      end

      # Whether the table of the first bytes of the pattern lets at most
      # `MAX_SEARCHED_BYTES` bytes through, which a search finds by `memchr`
      # or by SIMD (`prefilter_bytes` of the program).
      def few_first_bytes?
        table = head_table
        !table.nil? && 256.times.count { table.getbyte(it) != 0 } <= MAX_SEARCHED_BYTES
      end

      # How many positions a set of literals at the position rules out (a
      # guess): the value of its weakest literal, less for the number of the
      # literals that a search looks for.
      def literals_value(literals)
        weakest = literals.map { |literal| value(:literal, literal.bytes.map { 1 << it }) }.min
        weakest - (2.0 * Math.log2(literals.size))
      end

      # The literals that every match begins with: the known bytes that each
      # path reads first (at most `MAX_LITERAL_LEN` of them), but those that
      # another one begins; nil if a path may read no known byte first. On a
      # path, the operations that read nothing and the lookarounds are
      # skipped; a string adds its bytes, and a character of a set or of a
      # string under `i` (`known_sets`) those of the character, a path for
      # each byte that it may read there; the path goes on after a move,
      # into the first iteration of a repetition that has one, after a
      # negative lookaround, and into each branch of a choice. While the
      # paths would be more than `MAX_LITERALS`, each ends where it would
      # branch.
      def prefix_literals
        literals = []
        stack = [[0, 0, ''.b]]
        seen = {}
        until stack.empty?
          state = stack.pop
          next if seen[state]
          return nil if seen.size == MAX_LITERAL_STATES

          seen[state] = true
          literal_paths(*state, MAX_LITERALS - literals.size - stack.size).each do |path|
            next stack << path if path.is_a?(Array)
            return nil if path.empty?

            literals << path
          end
        end
        literals.uniq.sort_by(&:bytesize).each_with_object([]) do |literal, kept|
          kept << literal if kept.none? { literal.start_with?(it) }
        end
      end

      # The paths from the operation `i` of the block, after the bytes
      # `prefix`, into at most `budget` paths: each the place where it goes on
      # (`[block, index of the operation, prefix]`) or its literal.
      def literal_paths(block, i, prefix, budget)
        ops = @ir.blocks[block].ops
        while i < ops.size
          op = ops[i]
          case op
          when *ZERO_WIDTH then i += 1
          when IR::LookBegin
            j = look_end_index(ops, i)
            return [prefix] unless j

            i = j + 1
          else
            sets, all = known_sets(op)
            return [prefix] unless sets

            prefixes, complete = spell(prefix, sets, budget)
            return prefixes unless complete && all
            return prefixes.map { [block, i + 1, it] } if prefixes.size > 1

            prefix = prefixes[0]
            i += 1
          end
        end
        literal_term(@ir.blocks[block].term, prefix, budget)
      end

      # The paths after the terminator `term` (see `literal_paths`).
      def literal_term(term, prefix, budget)
        case term
        when IR::Goto then [[term.block, 0, prefix]]
        when IR::Split then term.blocks.size <= budget ? term.blocks.map { [it, 0, prefix] } : [prefix]
        when IR::Repeat then @ir.repeats[term.repeat][0].positive? ? [[term.body, 0, prefix]] : [prefix]
        when IR::NegLook then [[term.after, 0, prefix]]
        when IR::Fail then []
        else [prefix]
        end
      end

      # The bytes `prefix` with each byte of each set of the bytes `sets` in
      # turn, while they are at most `budget` and `MAX_LITERAL_LEN` bytes, and
      # whether they are with all the sets.
      def spell(prefix, sets, budget)
        prefixes = [prefix]
        sets.each do |set|
          bytes = (0...256).select { set[it] == 1 }
          return [prefixes, false] if prefix.bytesize == MAX_LITERAL_LEN || prefixes.size * bytes.size > budget

          prefixes = prefixes.flat_map { |p| bytes.map { (p + it.chr).b } }
          prefix = prefixes[0]
        end
        [prefixes, true]
      end

      # ----------------------------------------------------------------------
      # The loop before the needle
      # ----------------------------------------------------------------------

      # Whether every path begins with a loop of characters of one byte, each
      # in the set of the first bytes of the pattern (with the characters of
      # one byte of the same before it), right before the needle at no
      # bounded distance (see `INK_PREFILTER_LOOP_BEFORE_NEEDLE`): from the
      # position to the needle, the bytes are those of the characters that
      # the loop reads, which the table of the first bytes lets through.
      def loop_before_needle?(needle)
        return false unless needle && %i[literal sets].include?(needle[0]) && needle[3].nil?

        exit = loop_exit(@first_bytes[0] & ((1 << 256) - 1))
        exit ? reads_first?(exit, needle[1]) : false
      end

      # The block after the loop that every path begins with, if the
      # operations before it, those of its head, and those of its body read
      # characters of one byte of `bytes` (a bit for each byte), besides
      # those that read nothing; otherwise nil. A loop is a choice of two
      # blocks, one of them its body, which goes back to it.
      def loop_exit(bytes)
        block = 0
        seen = {}
        until seen[block]
          seen[block] = true
          return nil unless @ir.blocks[block].ops.all? { loop_op?(it, bytes) }

          term = @ir.blocks[block].term
          case term
          when IR::Goto then block = term.block
          when IR::Split
            body = term.blocks.find { loop_body?(it, block, bytes) }
            return term.blocks.size == 2 && body ? term.blocks.find { it != body } : nil
          else return nil
          end
        end
        nil
      end

      # Whether the block `body` reads a character of one byte of `bytes` and
      # goes back to the block `head`.
      def loop_body?(body, head, bytes)
        ops = @ir.blocks[body].ops
        back = @ir.blocks[body].term
        back.is_a?(IR::Goto) && back.block == head && ops.all? { loop_op?(it, bytes) } &&
          ops.one? { !ZERO_WIDTH.include?(it.class) }
      end

      # Whether the operation reads nothing, or a character of a set of
      # characters of one byte, each of `bytes`.
      def loop_op?(op, bytes)
        return true if ZERO_WIDTH.include?(op.class)
        return false unless op.is_a?(IR::CharSet)

        sets = sets_of_set(op.set)
        sets&.size == 1 && sets[0].nobits?(~bytes)
      end

      # Whether every path from the beginning of the block reads the bytes in
      # the sets `sets` first, each in its set in turn (past the operations
      # that read nothing and the lookarounds).
      def reads_first?(block, sets)
        k = 0
        seen = {}
        while block && !seen[block]
          seen[block] = true
          ops = @ir.blocks[block].ops
          i = 0
          while i < ops.size
            case ops[i]
            when *ZERO_WIDTH then nil
            when IR::LookBegin
              i = look_end_index(ops, i)
              return false unless i
            else
              read, all = known_sets(ops[i])
              (read || []).each do |set|
                return false unless set.nobits?(~sets[k])

                k += 1
                return true if k == sets.size
              end
              return false unless read && all
            end
            i += 1
          end
          block = next_block(@ir.blocks[block].term)
        end
        false
      end

      # ----------------------------------------------------------------------
      # The first bytes
      # ----------------------------------------------------------------------

      # The table of the first bytes of the pattern (see `INK_PREFILTER_HEAD`),
      # or nil if it has all of them.
      def head_table
        first = @first_bytes[0]
        return nil if first & FirstBytes::ALL_BYTES == FirstBytes::ALL_BYTES

        Array.new(TreeRewrites::INK_PEEK_SIZE) { first[it] }.pack('C*')
      end

      # A needle of the byte of the table of the first bytes, if it has one
      # and not the end of the string.
      def single_byte(table)
        return nil unless table&.getbyte(256)&.zero?

        only = 256.times.select { table.getbyte(it) == 1 }
        only.size == 1 ? [:literal, [1 << only[0]], 0, 0] : nil
      end

      # How common a byte is in the strings (a guess): the common ones of
      # English text, the other lowercase letters, the bytes out of ASCII, the
      # uppercase letters, the digits, the newline and the common punctuation,
      # the other printable ones, then the control characters. In UTF-8, a
      # byte that begins a character is in all the characters of a script
      # (D0 and D1 in those of Cyrillic, E4 to E9 in the CJK ideographs), as
      # common as a lowercase letter, and the bytes after it are spread over
      # 64.
      def rank(byte)
        common = COMMON.index(byte.chr)
        return 255 - common if common

        case byte
        when 0x61..0x7A then 200
        when 0xC0..0xFF then @enc.scheme == :utf_8 ? 190 : 150 # rubocop:disable Naming/VariableNumber
        when 0x80..0xBF then @enc.scheme == :utf_8 ? 130 : 150 # rubocop:disable Naming/VariableNumber
        when 0x41..0x5A, 0x30..0x39, 0x0A, 0x2C, 0x2E then 100
        when 0x21..0x7E then 50
        else 0
        end
      end
    end
  end
end
