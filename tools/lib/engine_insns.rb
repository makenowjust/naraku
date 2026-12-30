# frozen_string_literal: true

# The instructions of the virtual machine of the matching (src/engine/vm.c).
#
# A unit is two 32-bit words: the opcode in the low 8 bits of the first, and
# the slots `a` (its high 24 bits) and `b` (the second word). The slot `c` is
# the first word of a second unit, which does not run. A label is the index of
# a unit, so a program has up to 2^24 units.
module EngineInsns
  OPERAND_KINDS = {
    label: 'the index of the first unit of an instruction',
    str: 'the index of a string of the program',
    fold_str: 'the index of a string of the program of the codes after the case folding',
    fold: 'the index of a case folding of the program (the case folding and the charset)',
    set: 'the index of a set of characters of the program',
    groups: 'the index of a list of groups of the program (one or more numbers of groups, in the order to try)',
    capture: 'the number of a group (1 to the number of the groups)',
    repeat: 'the index of a repetition of the program',
    atomic: 'the index of a register of an atomic group',
    look: 'the index of the registers of a lookaround',
    mode: 'a charset mode (`nk_charset_mode_t`)',
    shortest_match: 'the index of the registers of a shortest match (of an absence operator)',
    level: 'a level of the depth of the calls of subexpressions (a signed integer, in two\'s complement)',
    peek: 'the index of a string of the program of 257 bytes, each 0 to 3: a table of the bytes, and of the end of ' \
          'the string at 256',
    memo: 'the index of a memo location of the program, or `INK_NO_MEMO` for none',
  }.freeze

  MAX_OPERANDS = 3

  # The slot `a` is read with a shift, so the index read each time an
  # instruction runs goes in `b`.
  A_KINDS = %i[label memo].freeze

  WIDE_KIND = :level

  # `internal`: put after each program by the virtual machine.
  # For `one_pass`, `:simple` instructions are always eligible, `:checked` instructions
  # need a dedicated case in `prepare_instructions`, and `:unsupported` instructions rule out one-pass execution.
  Insn = Data.define(:name, :operands, :doc, :internal, :one_pass) do
    def slots
      kinds = operands.values
      a = kinds.index { A_KINDS.include?(it) } || kinds.index { it != WIDE_KIND } if kinds.size > 1
      rest = %i[b c].each
      kinds.each_index.map { it == a ? :a : rest.next }
    end

    def units = slots.include?(:c) ? 2 : 1
  end

  def self.insn(name, operands, doc, internal: false, one_pass: :unsupported)
    Insn.new(name:, operands:, doc:, internal:, one_pass:)
  end

  INSNS = [
    insn(:match, {}, 'The match ends here: the matching succeeds.', one_pass: :simple),
    insn(:fail, {}, 'Fails: the matching comes back to the last choice.', one_pass: :simple),
    insn(:jump, { target: :label }, 'Moves to `target`.', one_pass: :checked),
    insn(:push, { target: :label },
         'Pushes a choice to come back to: `target`, at the current position.'),
    # An invalid character is read alone, out of a run, so that the heads of
    # the characters that a run gives back agree with its reading forward.
    # While the memo table is used, a loop reads a character at a time unless
    # its memo location is out of the atomic groups and the lookarounds and
    # has no groups, as only then are its records only failures.
    insn(:loop_set, { set: :set, peek: :peek, memo: :memo },
         'The head of a greedy loop whose iteration reads a character of `set`, and whose exit is the next ' \
         'instruction: looks up the byte at each position in `peek` as SPLIT_PEEK does (bit 0 for the ' \
         'iteration, bit 1 for the exit). Reads the characters of `set` while the iteration may, then moves to ' \
         'the next instruction if the exit may, or fails; the choices of the exit at the positions before them ' \
         'where it may too are a run (RUN_BACK), or a choice for each.', one_pass: :checked),
    insn(:split_peek, { peek: :peek, target: :label },
         'Looks up the byte at the current position (256 at the end of the string) in `peek`: its bit 0 tells ' \
         'whether the matching from the next instruction may succeed from there, its bit 1 whether the one from ' \
         '`target` may. Goes on at the one that may; if both may, pushes a choice of `target` first. Fails if ' \
         'neither may.', one_pass: :checked),
    insn(:loop_peek, { peek: :peek, target: :label, memo: :memo },
         'The head of a loop placed after its body: as SPLIT_PEEK, but the first branch (bit 0) is at ' \
         '`target`, and the rest (bit 1) at the next instruction. If both may, pushes a choice of the next ' \
         'instruction first.'),
    # The memo locations are at the beginnings of the blocks that more than
    # one block goes to.
    insn(:memo, { memo: :memo },
         'Visits the memo table at `memo`, if the matching uses it: a matching that reached its key (the ' \
         'position, and the values of the dependencies of the location) before does as it did from there; ' \
         'otherwise it goes on at the next instruction.', one_pass: :simple),

    # Characters
    insn(:str, { str: :str }, 'Reads the bytes of `str` (not empty).', one_pass: :simple),
    insn(:set, { set: :set }, 'Reads a character of `set`.', one_pass: :simple),
    insn(:any, {}, 'Reads a character.', one_pass: :simple),
    insn(:any_but_newline, {}, 'Reads a character other than the newline (U+000A).', one_pass: :simple),
    insn(:grapheme_cluster, { mode: :mode },
         'Reads up to the next boundary of the grapheme clusters of the string, by the charset of `mode` (`\X`).'),
    insn(:str_fold, { str: :fold_str, fold: :fold },
         'Reads the characters whose case foldings by `fold`, joined, are `str` (not empty).', one_pass: :simple),

    # Characters read backward, in a lookbehind
    insn(:str_back, { str: :str }, 'Reads the bytes of `str` (not empty) backward.'),
    insn(:set_back, { set: :set }, 'Reads a character of `set` backward.'),
    insn(:any_back, {}, 'Reads a character backward.'),
    insn(:any_but_newline_back, {}, 'Reads a character other than the newline (U+000A) backward.'),
    insn(:grapheme_cluster_back, { mode: :mode },
         'Reads backward up to the previous boundary of the grapheme clusters of the string, by the charset of ' \
         '`mode`.'),
    insn(:str_fold_back, { str: :fold_str, fold: :fold },
         'Reads backward the characters whose case foldings by `fold`, joined, are `str` (not empty).'),

    # Assertions
    insn(:begin_line, {}, 'At the beginning of a line (`^`).', one_pass: :simple),
    insn(:end_line, {}, 'At the end of a line (`$`).', one_pass: :simple),
    insn(:begin_string, {}, 'At the beginning of the string (`\A`).', one_pass: :simple),
    insn(:end_string, {}, 'At the end of the string (`\z`).', one_pass: :simple),
    insn(:end_string_loose, {}, 'At the end of the string, or before a newline that ends it (`\Z`).',
         one_pass: :simple),
    insn(:end_previous_match, {}, 'At the end of the previous match (`\G`).', one_pass: :simple),
    insn(:peek, { peek: :peek },
         'Where the bit 0 of the entry of the byte at the current position (256 at the end of the string) in ' \
         '`peek` is set.', one_pass: :simple),
    insn(:word_boundary, { word: :set },
         'Between a character of `word` and one that is not (or an end of the string) (`\b`).', one_pass: :simple),
    insn(:not_word_boundary, { word: :set }, 'Not between a character of `word` and one that is not (`\B`).',
         one_pass: :simple),
    insn(:grapheme_boundary, { mode: :mode },
         'At a boundary of the grapheme clusters of the string, by the charset of `mode` (`\y`).'),
    insn(:not_grapheme_boundary, { mode: :mode },
         'Not at a boundary of the grapheme clusters of the string, by the charset of `mode` (`\Y`).'),

    # Captures
    insn(:capture_begin, { group: :capture },
         'Enters the group: unsets it, and records the position where it begins.', one_pass: :simple),
    insn(:capture_end, { group: :capture }, 'Leaves the group: sets it, from where it began to the current position.',
         one_pass: :simple),
    insn(:capture_end_back, { group: :capture },
         'Leaves the group read backward: sets it, from the current position to where it began.'),
    insn(:keep, {}, 'Moves the beginning of the match to the current position (`\K`).'),
    # A back reference reads only the first group of `groups` that is set and
    # whose string it can read, and does not come back to try the others.
    insn(:back_ref, { groups: :groups }, 'Reads the string of a group of `groups`.'),
    insn(:back_ref_back, { groups: :groups }, 'Reads the string of a group of `groups` backward.'),
    insn(:back_ref_fold, { groups: :groups, fold: :fold },
         'Reads the characters whose case foldings by `fold`, joined, are those of the string of a group of ' \
         '`groups`.'),
    insn(:back_ref_fold_back, { groups: :groups, fold: :fold },
         'Reads backward the characters whose case foldings by `fold`, joined, are those of the string of a ' \
         'group of `groups`.'),
    insn(:jump_if_set, { group: :capture, target: :label }, 'Moves to `target` if `group` is set.'),
    # A group at a depth keeps its value after the calls of the depth return.
    insn(:back_ref_level, { groups: :groups, level: :level },
         'Reads the string of a group of `groups` set at the depth `level` from the current one.'),
    insn(:back_ref_level_back, { groups: :groups, level: :level },
         'Reads backward the string of a group of `groups` set at the depth `level` from the current one.'),
    insn(:back_ref_level_fold, { groups: :groups, fold: :fold, level: :level },
         'Reads the characters whose case foldings by `fold`, joined, are those of the string of a group of ' \
         '`groups` set at the depth `level` from the current one.'),
    insn(:back_ref_level_fold_back, { groups: :groups, fold: :fold, level: :level },
         'Reads backward the characters whose case foldings by `fold`, joined, are those of the string of a ' \
         'group of `groups` set at the depth `level` from the current one.'),
    insn(:jump_if_set_level, { group: :capture, level: :level, target: :label },
         'Moves to `target` if `group` is set at the depth `level` from the current one.'),

    # Repetitions, laid out as
    #
    #   head:  REPEAT_GREEDY or REPEAT_RELUCTANT  repeat, memo
    #          LOOP_ENTER repeat
    #   body:  ... (the contents)
    #          REPEAT_END repeat, head
    #   exit:
    #
    # after REPEAT_INIT, which one from 0 without an upper bound and without
    # the check of an empty iteration does not need.
    insn(:repeat_init, { repeat: :repeat }, 'Begins a repetition: no iteration yet.'),
    insn(:repeat_greedy, { repeat: :repeat, memo: :memo },
         'At the upper bound, moves to the exit of `repeat`. Otherwise, pushes a choice of the exit if the lower ' \
         'bound is reached, enters an iteration as LOOP_ENTER does, and moves to the body (the second instruction ' \
         'after).'),
    insn(:repeat_reluctant, { repeat: :repeat, memo: :memo },
         'Under the lower bound, moves to the next instruction (LOOP_ENTER). At the upper bound, moves to the exit ' \
         'of `repeat`. Otherwise, pushes a choice of the next instruction, and moves to the exit.'),
    insn(:loop_enter, { repeat: :repeat },
         'Enters an iteration: records where it begins, for the check of an empty iteration (if the repetition ' \
         'checks its iterations).'),
    insn(:repeat_end, { repeat: :repeat, head: :label },
         'Ends an iteration. An optional one that ends where it began is taken and ends the repetition at the ' \
         'exit of `repeat` if the captures are those of when an iteration began at the position, one after ' \
         'another up to this one. Otherwise, the repetition goes on at `head`.'),

    # Atomic groups
    insn(:atomic_begin, { atomic: :atomic }, 'Enters an atomic group: records the height of the stack of the choices.'),
    insn(:atomic_end, { atomic: :atomic },
         'Leaves an atomic group: takes away the choices pushed in it.'),

    # Lookarounds, atomic. Only a positive one keeps the captures made in it.
    insn(:look_begin, { look: :look },
         'Enters a positive lookaround: records the height of the stack of the choices, and the position.'),
    insn(:look_end, { look: :look },
         'Leaves a positive lookaround: takes away the choices pushed in it, and moves back to the position where ' \
         'it was entered.'),
    insn(:neg_look_begin, { look: :look, after: :label },
         'Enters a negative lookaround: records the height of the stack of the choices, and pushes a choice of ' \
         '`after`, at the current position.'),
    insn(:neg_look_end, { look: :look },
         'The contents of a negative lookaround matched: takes away the choices pushed in it with the choice of ' \
         '`after`, and fails.'),

    # Absence operators. `(?~X)` reads the ranges from the position, longest
    # first, that end before the end of the shortest match of `.*?X`. It is
    # laid out as
    #
    #          SHORTEST_MATCH_BEGIN shortest_match, after
    #   head:  SHORTEST_MATCH_FROM shortest_match
    #          PUSH next
    #          ... (X)
    #          SHORTEST_MATCH_END shortest_match
    #   next:  ANY
    #          JUMP head
    #   after: BEFORE_SHORTEST_MATCH shortest_match
    #          LOOP_BEFORE_SHORTEST_MATCH shortest_match, peek, memo
    insn(:shortest_match_begin, { shortest_match: :shortest_match, after: :label },
         'Begins a shortest match: records the position and the height of the stack of the choices. If the nearest ' \
         'end from the position is known (while the memo table is used), records it and moves to `after`; ' \
         'otherwise records no end found, and pushes a choice of `after`, at the current position.'),
    insn(:shortest_match_from, { shortest_match: :shortest_match },
         'X is read from the current position: fails unless the position is nearer than the nearest end found ' \
         '(any position is if none was), and records it.'),
    insn(:shortest_match_end, { shortest_match: :shortest_match },
         'X matched: records the position as the nearest end if it is nearer than the one found (or none was), ' \
         'and fails. If it is where X was read from, takes away the choices pushed in the shortest match but the ' \
         'choice of `after` first: no match from there or beyond ends nearer.'),
    insn(:before_shortest_match, { shortest_match: :shortest_match },
         'Fails unless the current position is nearer than the nearest end that the shortest match found (any ' \
         'position is if it found none). Where the shortest match began, keeps the nearest end for the position ' \
         '(while the memo table is used).'),
    insn(:loop_before_shortest_match, { shortest_match: :shortest_match, peek: :peek, memo: :memo },
         'The head of the greedy loop of the ranges, whose iteration reads a character to a position nearer than ' \
         'the nearest end that the shortest match found, and whose exit is the next instruction: as LOOP_SET, ' \
         'with any character for those of the set.'),

    # Calls. Each depth has its own registers but the captures.
    insn(:call, { target: :label },
         'Calls the subexpression at `target`: enters the depth one deeper, to return to the next instruction.'),
    insn(:return, {},
         'Returns from a call: leaves the depth, to the instruction after the call. At the depth 0, fails.'),

    # The bottom choices of the stack of the choices.
    insn(:try_next, {},
         'The bottom choice of a matching that tries each position: no match from the position; the matching goes on from ' \
         'the next character, or ends without a match at the end of the string.',
         internal: true),
    insn(:no_match, {}, 'The bottom choice of a matching from one position: it ends without a match.', internal: true),

    insn(:run_back, {},
         'Gives back the characters of the run before the position one at a time, down to where the run began ' \
         '(the first position of the run where the exit may), and moves to the exit of the loop (the instruction ' \
         'after it) at the first position where the exit may (by the bit 1 of the table of the loop), with the ' \
         'choice pushed again there if the run began before it. Fails if there is no such position.',
         internal: true),
  ].freeze

  PROGRAM_INSNS = INSNS.reject(&:internal)
  raise 'the internal instructions must be the last' unless INSNS.take(PROGRAM_INSNS.size) == PROGRAM_INSNS
end
