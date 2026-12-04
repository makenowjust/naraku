# frozen_string_literal: true

module Kagura
  # The matching read an invalid byte sequence of the string. The matching
  # assumes a valid string; a string that is not (given through an API that does
  # not check it) is an error when the matching reads the broken part.
  class InvalidByteSequence < Naraku::Error
    # `NK_ERR_INVALID_BYTE_SEQUENCE`.
    ERROR_CODE = 800

    def initialize(pos)
      super("#{Naraku.error_message(ERROR_CODE)} at #{pos}")
    end
  end

  # The matching on the tree of a pattern (`Naraku::Parser#parse`).
  #
  # `each_match(node, state, dir)` yields the states after the node, one for
  # each way the node can match from `state`, in the order of the priority:
  # the first way is tried first, and the next one only when the rest of the
  # pattern fails after it (backtracking). The result of the matching is the
  # first state that reaches the end of the pattern.
  #
  # `dir` is the direction of reading: `:forward`, or `:backward` in a
  # lookbehind. Reading backward, a node reads the string that ends at the
  # current position, and a concatenation reads its last part first. The
  # other rules are the same in both directions: an atomic group takes the
  # first way read backward, a call reads the group backward, and a back
  # reference compares the string that ends at the current position.
  class Matcher
    NEWLINE = 0x0A

    # `pattern` is the pattern compiled for the encoding of the string
    # (`CompiledPattern`).
    def initialize(pattern)
      @root = pattern.tree
      @sets = pattern.sets
      @class_sets = pattern.class_sets
      @enc = pattern.enc
      @capture_nodes = {}
      collect_captures(@root)
    end

    # The state after a match from `state`, or `nil`.
    def match(state)
      first_match(@root, state, :forward)
    end

    private

    def collect_captures(node)
      return if node.nil?

      @capture_nodes[node[:capture_num]] = node if node[:type] == :capture && node[:capture_num].positive?
      %i[child yes_child no_child].each { collect_captures(node[it]) }
      node[:children]&.each { collect_captures(it) }
    end

    # The first state after `node`, or `nil` if it does not match.
    def first_match(node, state, dir)
      each_match(node, state, dir) { |s| return s } # rubocop:disable Lint/UnreachableLoop
      nil
    end

    def each_match(node, state, dir, &)
      return yield(state) if node.nil?

      case node[:type]
      when :literal then each_literal(node, state, dir, &)
      when :char_type, :char_prop, :char_class, :string_prop then each_char_set(node, state, dir, &)
      when :dot then each_dot(node, state, dir, &)
      when :newline then each_newline(state, dir, &)
      when :grapheme_cluster then each_grapheme_cluster(node, state, dir, &)
      when :keep then each_keep(state, dir, &)
      when :back_ref then each_back_ref(node, state, dir, &)
      when :call then each_call(node, state, dir, &)
      when :assertion then each_assertion(node, state, dir, &)
      when :quantifier then each_quantifier(node, state, dir, &)
      when :capture then each_capture(node, state, dir, &)
      when :group then each_match(node[:child], state, dir, &)
      when :atomic then each_atomic(node, state, dir, &)
      when :absence then each_absence(node, state, dir, &)
      when :conditional then each_conditional(node, state, dir, &)
      when :concat then each_concat(node[:children], 0, state, dir, &)
      when :alt then node[:children].each { each_match(it, state, dir, &) }
      else raise NotImplementedError, "node #{node[:type]}"
      end
    end

    # ----------------------------------------------------------------------
    # Characters
    # ----------------------------------------------------------------------

    # The character next to `pos` in the direction: `[code, the position
    # after it]`, or `nil` at the end. Reading an invalid byte sequence is an
    # error (`InvalidByteSequence`).
    def char_at(state, pos, dir)
      char = dir == :forward ? state.char_after(pos) : state.char_before(pos)
      raise InvalidByteSequence, (dir == :forward ? pos : char[1]) if char && char[0].nil?

      char
    end

    # The code of the character next to `pos` in the direction, or `nil` at the
    # end.
    def code_at(state, pos, dir) = char_at(state, pos, dir)&.first

    def mode(node) = node[:charset_mode]

    # A literal reads its characters as they are, or, under `i`, the
    # characters whose case foldings, joined, are the case folding of the
    # literal. A match ends at a boundary of characters.
    def each_literal(node, state, dir)
      codes = pattern_codes(node[:buf])
      if node[:is_ignore_case]
        target = codes.flat_map { @sets.fold(it, node[:case_fold], mode(node)) }
        pos = read_folded(state, target, state.pos, dir, node[:case_fold], mode(node))
      else
        pos = read_codes(state, codes, state.pos, dir)
      end
      yield state.with(pos:) if pos
    end

    def pattern_codes(buf)
      codes = []
      bytes = buf.b
      i = 0
      while i < bytes.bytesize
        status, len, code, = @enc.next_char(bytes.byteslice(i, bytes.bytesize - i))
        raise Naraku::Error, 'an invalid literal in the pattern' unless status == :valid

        codes << code
        i += len
      end
      codes
    end

    # Reads the characters `codes` from `pos`; the position after them, or
    # `nil`.
    def read_codes(state, codes, pos, dir)
      codes = codes.reverse if dir == :backward
      codes.each do |code|
        char = char_at(state, pos, dir)
        return nil if char.nil? || char[0] != code

        pos = char[1]
      end
      pos
    end

    # Reads the characters from `pos` whose case foldings, joined, are
    # `target`; the position after them, or `nil`.
    def read_folded(state, target, pos, dir, case_fold, mode)
      target = target.reverse if dir == :backward
      read = 0
      while read < target.size
        char = char_at(state, pos, dir)
        return nil if char.nil? || char[0].nil?

        folded = @sets.fold(char[0], case_fold, mode)
        folded = folded.reverse if dir == :backward
        return nil unless target[read, folded.size] == folded

        read += folded.size
        pos = char[1]
      end
      pos
    end

    def each_dot(node, state, dir)
      char = char_at(state, state.pos, dir)
      return if char.nil?
      return if char[0] == NEWLINE && !node[:allows_newline]

      yield state.with(pos: char[1])
    end

    # `\R`: CR LF, or one of the newlines; atomic (CR LF is not given back).
    def each_newline(state, dir)
      first = char_at(state, state.pos, dir)
      return if first.nil?

      crlf = dir == :forward ? [0x0D, 0x0A] : [0x0A, 0x0D]
      if first[0] == crlf[0]
        second = char_at(state, first[1], dir)
        return yield(state.with(pos: second[1])) if second && second[0] == crlf[1]
      end
      newlines = [0x0A, 0x0B, 0x0C, 0x0D]
      newlines += [0x85, 0x2028, 0x2029] if @enc.unicode?
      yield state.with(pos: first[1]) if newlines.include?(first[0])
    end

    # `\X` reads the string up to the next boundary of the grapheme clusters
    # (reading backward, the previous one). The boundaries are those of the
    # whole string, so that they do not depend on where a matching begins.
    def each_grapheme_cluster(node, state, dir)
      boundaries = state.grapheme_boundaries(mode(node))
      pos = dir == :forward ? boundaries.find { it > state.pos } : boundaries.rfind { it < state.pos }
      return if pos.nil?

      read_valid(state, state.pos, pos, dir)
      yield state.with(pos:)
    end

    # Reads the characters between `from` and `to` (an error if one is
    # invalid).
    def read_valid(state, from, to, dir)
      pos = from
      pos = char_at(state, pos, dir)[1] while pos != to
    end

    # ----------------------------------------------------------------------
    # Sets of characters
    # ----------------------------------------------------------------------

    # A node that reads a character of a set: a character type, a property, a
    # property of strings or a character class. It may also read a sequence of
    # characters: under `i` (see `CharClass`), the candidates are tried one
    # character first, then the shorter sequences first; under
    # `(*class_sets)` (see `ClassSet`), the longer ones first (in characters).
    # A position is tried once.
    def each_char_set(node, state, dir)
      ends =
        if node[:class_sets] || node[:type] == :string_prop
          class_set_ends(node, state, dir)
        else
          char_class_ends(node, state, dir)
        end
      ends.uniq.each { |pos| yield state.with(pos:) }
    end

    def char_class_ends(node, state, dir)
      pos = state.pos
      char_class = (@char_classes ||= {}.compare_by_identity)[node] ||= CharClass.new(node, @sets)
      ends = []
      char = char_at(state, pos, dir)
      ends << char[1] if char && char_class.single?(char[0])
      sequence_ends = char_class.strings.filter_map do |target|
        read_folded(state, target, pos, dir, node[:case_fold], mode(node))
      end
      ends + sequence_ends.sort_by { (it - pos).abs }
    end

    def class_set_ends(node, state, dir)
      pos = state.pos
      class_set = @class_sets.fetch(node)
      ends = class_set.sequence_keys.filter_map do |k|
        to = node[:is_ignore_case] ? read_folded(state, k, pos, dir, node[:case_fold], mode(node)) : read_codes(state, k, pos, dir)
        [to, state.char_codes(*[pos, to].minmax).size] if to
      end
      ends = ends.select { it[1] >= 2 }.sort_by { -it[1] }.map(&:first)
      char = char_at(state, pos, dir)
      ends << char[1] if char && class_set.single?(char[0])
      ends
    end

    # ----------------------------------------------------------------------
    # Captures and references
    # ----------------------------------------------------------------------

    # A group is unset when it is entered, and set when it is left: a back
    # reference to a group from inside it fails.
    def each_capture(node, state, dir)
      num = node[:capture_num]
      return each_match(node[:child], state, dir) { yield it } unless num.positive?

      previous = state.capture(num)
      entered = state.with_capture(num, nil).with(loops: state.loops.map { it.with_entry(num, previous) }.freeze)
      each_match(node[:child], entered, dir) do |s|
        value = dir == :forward ? [state.pos, s.pos] : [s.pos, state.pos]
        yield s.with_capture(num, value).with_level_capture(num, value)
      end
    end

    # The values of the groups a reference refers to (several for a name of
    # several groups): the groups that are set (at the depth of the level, if
    # any), from the largest number.
    def referred_values(node, state)
      values = node[:resolved_capture_nums].sort.reverse.map do |num|
        node[:has_depth] ? state.level_capture(state.depth + node[:depth], num) : state.capture(num)
      end
      values.compact
    end

    # A back reference reads the value of the first group that it can read,
    # trying the groups from the largest number. It does not come back to try
    # the others when what follows fails.
    def each_back_ref(node, state, dir)
      pos = referred_values(node, state).lazy.filter_map { read_value(node, state, it, dir) }.first
      yield state.with(pos:) if pos
    end

    # The position after reading the string of `value`, or nil if it cannot.
    def read_value(node, state, value, dir)
      codes = state.char_codes(value[0], value[1])
      return if codes.any?(&:nil?)

      if node[:is_ignore_case]
        target = codes.flat_map { @sets.fold(it, node[:case_fold], mode(node)) }
        read_folded(state, target, state.pos, dir, node[:case_fold], mode(node))
      else
        read_codes(state, codes, state.pos, dir)
      end
    end

    # A call reads the group (or the whole pattern for `\g<0>`) one depth
    # deeper. The captures made in it stay after it.
    def each_call(node, state, dir)
      num = node[:resolved_capture_num]
      target = num.zero? ? @root : @capture_nodes.fetch(num)
      each_match(target, state.with(depth: state.depth + 1), dir) do |s|
        yield s.with(depth: state.depth)
      end
    end

    # `(?(cond)yes|no)`: the condition holds if a group of the reference is
    # set.
    def each_conditional(node, state, dir, &)
      child = referred_values(node, state).empty? ? node[:no_child] : node[:yes_child]
      each_match(child, state, dir, &)
    end

    # `\K` moves the beginning of the match. It is not in a lookaround (an
    # error of the pattern), so it is read forward only.
    def each_keep(state, _dir)
      yield state.with(keep: state.pos)
    end

    # ----------------------------------------------------------------------
    # Concatenation, atomic groups and absence
    # ----------------------------------------------------------------------

    def each_concat(children, index, state, dir, &)
      return yield(state) if index == children.size

      child = dir == :forward ? children[index] : children[children.size - 1 - index]
      each_match(child, state, dir) { |s| each_concat(children, index + 1, s, dir, &) }
    end

    # An atomic group takes the first way its contents match, and does not
    # come back to try the others.
    def each_atomic(node, state, dir)
      s = first_match(node[:child], state, dir)
      yield s if s
    end

    # `(?~X)` reads the longest part of the string next to the current position (after it, or
    # before it reading backward) that includes no match of X, and gives back
    # one character at a time. A match of X is included when it begins and ends
    # in the part read; X is read in the same direction (X reads the whole string
    # around it, as everywhere). X is only checked: the captures made in it do
    # not stay.
    def each_absence(node, state, dir)
      ends = state.boundaries.select { dir == :forward ? it >= state.pos : it <= state.pos }
      ends = ends.sort_by { -(it - state.pos).abs }
      ends.each do |to|
        within = ends.select { (it - state.pos).abs <= (to - state.pos).abs }
        next if within.any? { |from| includes_match?(node[:child], state, from, to, dir) }

        yield state.with(pos: to)
      end
    end

    # Whether X matches from `from` and stops at `to` or before it.
    def includes_match?(child, state, from, to, dir)
      each_match(child, state.with(pos: from), dir) do |s|
        return true if dir == :forward ? s.pos <= to : s.pos >= to
      end
      false
    end

    # ----------------------------------------------------------------------
    # Assertions
    # ----------------------------------------------------------------------

    def each_assertion(node, state, _dir)
      case node[:assertion_type]
      when :positive_lookahead, :negative_lookahead, :positive_lookbehind, :negative_lookbehind
        return each_lookaround(node, state) { yield it }
      end
      yield state if holds?(node, state)
    end

    def holds?(node, state)
      pos = state.pos
      case node[:assertion_type]
      # A newline that ends the string begins no line (as in Ruby and Perl).
      when :begin_of_line then pos.zero? || (pos != state.size && code_at(state, pos, :backward) == NEWLINE)
      when :end_of_line then pos == state.size || code_at(state, pos, :forward) == NEWLINE
      when :begin_of_string then pos.zero?
      when :end_of_string_strict then pos == state.size
      when :end_of_string_loose
        char = char_at(state, pos, :forward)
        pos == state.size || (!char.nil? && char[0] == NEWLINE && char[1] == state.size)
      when :begin_of_matching then pos == state.begin_of_matching
      when :word_boundary then word_before?(node, state, pos) != word_after?(node, state, pos)
      when :non_word_boundary then word_before?(node, state, pos) == word_after?(node, state, pos)
      when :grapheme_boundary then grapheme_boundary?(node, state, pos)
      when :non_grapheme_boundary then !grapheme_boundary?(node, state, pos)
      else raise NotImplementedError, "assertion #{node[:assertion_type]}"
      end
    end

    # Whether `pos` is a boundary of the grapheme clusters; it reads the
    # characters next to it.
    def grapheme_boundary?(node, state, pos)
      code_at(state, pos, :backward)
      code_at(state, pos, :forward)
      state.grapheme_boundaries(mode(node)).include?(pos)
    end

    def word_after?(node, state, pos)
      code = code_at(state, pos, :forward)
      @sets.char_type?(code, :word, node[:is_ascii_only], true, mode(node))
    end

    def word_before?(node, state, pos)
      code = code_at(state, pos, :backward)
      @sets.char_type?(code, :word, node[:is_ascii_only], true, mode(node))
    end

    # A lookaround is atomic: it takes the first way its contents match. A
    # lookbehind reads its contents backward from the current position. After
    # a positive lookaround, the position is back where it was, and the
    # captures made in it stay; after a negative one, nothing is changed.
    def each_lookaround(node, state)
      type = node[:assertion_type]
      dir = %i[positive_lookahead negative_lookahead].include?(type) ? :forward : :backward
      s = first_match(node[:child], state, dir)
      if %i[positive_lookahead positive_lookbehind].include?(type)
        yield s.with(pos: state.pos) if s
      elsif s.nil?
        yield state
      end
    end

    # ----------------------------------------------------------------------
    # Quantifiers
    # ----------------------------------------------------------------------

    # A greedy quantifier tries one more iteration first, a reluctant one
    # tries to stop first, and a possessive one takes the first way as an
    # atomic group does.
    def each_quantifier(node, state, dir, &)
      if node[:quantifier_type] == :possessive
        s = first_match(node.merge(quantifier_type: :greedy), state, dir)
        yield s if s
      else
        each_iteration(node, state, dir, 0, &)
      end
    end

    def each_iteration(node, state, dir, count, &)
      if count < node[:min]
        # The iterations up to the lower bound are not checked for emptiness.
        each_match(node[:child], state, dir) { |s| each_iteration(node, s, dir, count + 1, &) }
        return
      end

      more = node[:max].nil? || count < node[:max]
      if node[:quantifier_type] == :greedy
        each_optional_iteration(node, state, dir, count, &) if more
        yield state
      else
        yield state
        each_optional_iteration(node, state, dir, count, &) if more
      end
    end

    # An iteration after the lower bound. When it ends where it began, the
    # check of an empty iteration (`empty_iteration`) decides what follows.
    def each_optional_iteration(node, state, dir, count, &)
      entered = state.with(loops: (state.loops + [LoopIteration.new(begin_pos: state.pos, entries: [].freeze)]).freeze)
      each_match(node[:child], entered, dir) do |s|
        iteration = s.loops.last
        left = s.with(loops: s.loops[0...-1].freeze)
        case empty_iteration(iteration, left)
        when :progress then each_iteration(node, left, dir, count + 1, &)
        when :empty then yield left
        end
      end
    end

    # The check of an iteration of a loop. It returns `:progress` (the loop
    # may go on), `:empty` (the iteration is taken, and the loop ends there),
    # or `:fail` (the iteration fails).
    #
    # An iteration that ends at another position than where it began is a
    # progress. One that ends where it began is judged by the groups entered
    # in it, comparing the value of each when the iteration began (a group
    # may be entered more than once in an iteration) with its value now. A
    # value goes forward from unset to nonempty to empty (`stage`):
    #
    # - the iteration is a progress if a group went forward and none went
    #   back (a group in a lookaround may be set to the same nonempty value
    #   in every iteration, which is not a progress);
    # - otherwise, a group whose value was empty at another position makes
    #   the iteration fail.
    #
    # The empty iterations that are a progress in a row are finite, as each
    # of them moves a group forward and none back.
    def empty_iteration(iteration, state)
      return :progress if state.pos != iteration.begin_pos

      began = iteration.entries.uniq(&:first)
      stages = began.map { |num, before| [stage(before), stage(state.capture(num))] }
      return :progress if stages.any? { |b, a| a > b } && stages.none? { |b, a| a < b }

      began.any? { |_, before| before && before[0] == before[1] && before[1] != state.pos } ? :fail : :empty
    end

    def stage(value)
      if value.nil? then 0
      elsif value[0] != value[1] then 1
      else 2
      end
    end
  end
end
