# frozen_string_literal: true

# The instructions of the virtual machine of the matching (src/engine/vm.c),
# in one place: `rakelib/generators/engine_insns.rb` generates from them the opcodes,
# the names and the kinds of the operands (src/engine/generated/insns.h),
# from which the virtual machine, the verifier of the programs, the dump and
# the assembler of the compiler in Ruby (`Naraku::Program::INSNS`) are made.
#
# An instruction has an opcode and up to three operands, each an unsigned
# integer of a kind (`OPERAND_KINDS`), which tells the verifier the range of
# its values. The instructions run in order; one that moves to another
# instruction says so.
#
# An instruction is a unit of 8 bytes, two 32-bit words (`ink_insn_t`): the
# opcode in the low 8 bits of the first word, and its operands in the slots
# `a` (the high 24 bits of the first word) and `b` (the second word). An
# instruction of three operands has the third in the slot `c`, the first word
# of a second unit after it, which does not run (its second word is 0). An
# instruction reads the slot `a` with a shift, and the others without one:
# the only operand of an instruction is in `b`; of more, its label or its memo
# location is in `a` (the first of them; without them, its first operand but
# a level), so that the index that it reads each time it runs is in `b`, and
# the others are in `b` and `c` in turn (`Insn#slots`). A label is the index
# of the first unit of an instruction, so that a program has up to 2^24
# units, and up to 2^24 - 1 memo locations (`INK_NO_MEMO` is 2^24 - 1).
#
# The matching keeps the current position, the registers (the captures, the
# values of the repetitions), the stack of the choices to come back to, and
# the trail, the log of the changes of the registers by which coming back to a
# choice undoes them.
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

  # The kinds of the operands that are in the slot `a` of an instruction of
  # more than one operand, before the others.
  A_KINDS = %i[label memo].freeze

  # The kind of the operands that may take 32 bits, which are not in the slot
  # `a` of 24 bits.
  WIDE_KIND = :level

  # `internal`: an instruction that the virtual machine puts after each
  # program, not one that a program has.
  Insn = Data.define(:name, :operands, :doc, :internal) do
    # The slot of each operand (`:a`, `:b` or `:c`), in their order.
    def slots
      kinds = operands.values
      a = kinds.index { A_KINDS.include?(it) } || kinds.index { it != WIDE_KIND } if kinds.size > 1
      rest = %i[b c].each
      kinds.each_index.map { it == a ? :a : rest.next }
    end

    # The units of 8 bytes of the instruction: 2 with an operand in the slot
    # `c`.
    def units = slots.include?(:c) ? 2 : 1
  end

  def self.insn(name, operands, doc, internal: false) = Insn.new(name:, operands:, doc:, internal:)

  INSNS = [
    insn(:match, {}, 'The match ends here: the matching succeeds.'),
    insn(:fail, {}, 'Fails: the matching comes back to the last choice.'),
    insn(:jump, { target: :label }, 'Moves to `target`.'),
    insn(:push, { target: :label },
         'Pushes a choice to come back to: `target`, at the current position.'),
    # The greedy loops of a character: LOOP_SET, of a loop whose iteration
    # reads a character of a set (as `.*`, `[^"]*`, and `\w+` after its first
    # iteration), and LOOP_BEFORE_SHORTEST_MATCH, of the ranges of an absence
    # operator. Not the loops with another operation in the iteration (a
    # group, an assertion), the lazy ones, those of a counted repetition, the
    # optional iterations of a small upper bound (choices one in another), nor
    # those where the matching moves backward.
    #
    # Each reads the valid characters in a row at once, as a run, and pushes
    # at its end the choices of the exit at the positions of the run where it
    # may (by the table of the loop): one or two are a choice each, as the
    # loop pushes one for a character; more are one choice of the run,
    # RUN_BACK, which gives back its characters one at a time from the last of
    # them to the first. The characters of the run are a step each, as a
    # choice or a move for each was. An invalid character is read alone, with
    # a choice of its own, so that the heads of the characters that a run
    # gives back agree with its reading forward. In a run, the loop visits the
    # memo table at each position as at its memo location there (a key
    # recorded as failed ends the run, and the matching fails there): the
    # keys of a memo location out of the atomic groups and the lookarounds,
    # without groups, are recorded when they are reached, as their records
    # are only failures. Those of the other memo locations wait for their
    # choices: while the memo table is used, such a loop reads a character
    # at a time.
    insn(:loop_set, { set: :set, peek: :peek, memo: :memo },
         'The head of a greedy loop whose iteration reads a character of `set`, and whose exit is the next ' \
         'instruction: looks up the byte at each position in `peek` as SPLIT_PEEK does (bit 0 for the ' \
         'iteration, bit 1 for the exit). Reads the characters of `set` while the iteration may, then moves to ' \
         'the next instruction if the exit may, or fails; the choices of the exit at the positions before them ' \
         'where it may too are a run (RUN_BACK), or a choice for each.'),
    insn(:split_peek, { peek: :peek, target: :label },
         'Looks up the byte at the current position (256 at the end of the string) in `peek`: its bit 0 tells ' \
         'whether the matching from the next instruction may succeed from there, its bit 1 whether the one from ' \
         '`target` may. Goes on at the one that may; if both may, pushes a choice of `target` first. Fails if ' \
         'neither may.'),
    insn(:loop_peek, { peek: :peek, target: :label, memo: :memo },
         'The head of a loop placed after its body: as SPLIT_PEEK, but the first branch (bit 0) is at ' \
         '`target`, and the rest (bit 1) at the next instruction. If both may, pushes a choice of the next ' \
         'instruction first.'),
    # The memo locations (`ink_memo_location_t`) are where the ways of the
    # matching meet: at the beginning of a block that more than one block
    # goes to. MEMO is one; the heads of the loops (LOOP_SET,
    # LOOP_BEFORE_SHORTEST_MATCH, LOOP_PEEK, REPEAT_GREEDY and REPEAT_LAZY)
    # visit the memo table themselves, as MEMO does, where they begin such a
    # block (REPEAT_GREEDY and REPEAT_LAZY from the lower bound, below the
    # upper one). Each has its memo location as the operand `memo`
    # (`INK_NO_MEMO` where the block is not memoized).
    insn(:memo, { memo: :memo },
         'Visits the memo table at `memo`, if the matching uses it: a matching that reached its key (the ' \
         'position, and the values of the dependencies of the location) before does as it did from there; ' \
         'otherwise it goes on at the next instruction.'),

    # Characters
    insn(:str, { str: :str }, 'Reads the bytes of `str` (not empty).'),
    insn(:set, { set: :set }, 'Reads a character of `set`.'),
    insn(:any, {}, 'Reads a character.'),
    insn(:any_but_newline, {}, 'Reads a character other than the newline (U+000A).'),
    insn(:grapheme_cluster, { mode: :mode },
         'Reads up to the next boundary of the grapheme clusters of the string, by the charset of `mode` (`\X`).'),
    insn(:str_fold, { str: :fold_str, fold: :fold },
         'Reads the characters whose case foldings by `fold`, joined, are `str` (not empty).'),

    # Characters read backward, in a lookbehind: the string that ends at the
    # current position, which moves to its beginning.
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
    insn(:begin_line, {}, 'At the beginning of a line (`^`).'),
    insn(:end_line, {}, 'At the end of a line (`$`).'),
    insn(:begin_string, {}, 'At the beginning of the string (`\A`).'),
    insn(:end_string, {}, 'At the end of the string (`\z`).'),
    insn(:end_string_loose, {}, 'At the end of the string, or before a newline that ends it (`\Z`).'),
    insn(:begin_matching, {}, 'Where the matching began (`\G`).'),
    insn(:peek, { peek: :peek },
         'Where the bit 0 of the entry of the byte at the current position (256 at the end of the string) in ' \
         '`peek` is set.'),
    insn(:word_boundary, { word: :set },
         'Between a character of `word` and one that is not (or an end of the string) (`\b`).'),
    insn(:not_word_boundary, { word: :set }, 'Not between a character of `word` and one that is not (`\B`).'),
    insn(:grapheme_boundary, { mode: :mode },
         'At a boundary of the grapheme clusters of the string, by the charset of `mode` (`\y`).'),
    insn(:not_grapheme_boundary, { mode: :mode },
         'Not at a boundary of the grapheme clusters of the string, by the charset of `mode` (`\Y`).'),

    # Captures
    insn(:capture_begin, { group: :capture },
         'Enters the group: unsets it, and records the position where it begins.'),
    insn(:capture_end, { group: :capture }, 'Leaves the group: sets it, from where it began to the current position.'),
    insn(:capture_end_back, { group: :capture },
         'Leaves the group read backward: sets it, from the current position to where it began.'),
    insn(:keep, {}, 'Moves the beginning of the match to the current position (`\K`).'),
    # Back references. Each tries the groups of `groups` in order: it reads
    # the string of the first that is set and whose string it can read, and
    # does not come back to try the others.
    insn(:back_ref, { groups: :groups }, 'Reads the string of a group of `groups`.'),
    insn(:back_ref_back, { groups: :groups }, 'Reads the string of a group of `groups` backward.'),
    insn(:back_ref_fold, { groups: :groups, fold: :fold },
         'Reads the characters whose case foldings by `fold`, joined, are those of the string of a group of ' \
         '`groups`.'),
    insn(:back_ref_fold_back, { groups: :groups, fold: :fold },
         'Reads backward the characters whose case foldings by `fold`, joined, are those of the string of a ' \
         'group of `groups`.'),
    insn(:jump_if_set, { group: :capture, target: :label }, 'Moves to `target` if `group` is set.'),
    # The same with a level: the groups set at the depth of the calls `level`
    # from the current one (the value of the group set last at the depth,
    # which stays after the calls of the depth return).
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

    # Repetitions. A repetition is laid out as
    #
    #   head:  REPEAT_GREEDY or REPEAT_LAZY  repeat, memo
    #          LOOP_ENTER repeat
    #   body:  ... (the contents)
    #          REPEAT_END repeat, head
    #   exit:
    #
    # (`exit` is a field of the repetition, `ink_repeat_t`), and is begun by
    # REPEAT_INIT. Each iteration begins as LOOP_ENTER does;
    # those after the lower bound are optional, and are checked at
    # REPEAT_END for emptiness, if the repetition checks its iterations
    # (`checks_empty`: an iteration may end where it began). A repetition
    # that does not, from 0 without an upper bound, needs no REPEAT_INIT.
    insn(:repeat_init, { repeat: :repeat }, 'Begins a repetition: no iteration yet.'),
    insn(:repeat_greedy, { repeat: :repeat, memo: :memo },
         'At the upper bound, moves to the exit of `repeat`. Otherwise, pushes a choice of the exit if the lower ' \
         'bound is reached, enters an iteration as LOOP_ENTER does, and moves to the body (the second instruction ' \
         'after).'),
    insn(:repeat_lazy, { repeat: :repeat, memo: :memo },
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

    # Lookarounds. A lookaround is atomic: it takes the first way its contents
    # match. A positive one is laid out as
    #
    #   LOOK_BEGIN look
    #   ... (the contents)
    #   LOOK_END look
    #
    # and keeps the captures made in it; a negative one as
    #
    #   NEG_LOOK_BEGIN look, after
    #   ... (the contents)
    #   NEG_LOOK_END look
    #   after:
    #
    # where coming back to the choice of `after` (the contents failed) undoes
    # all that the contents did.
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

    # Absence operators. `(?~X)` reads the longest range from the position
    # that contains no match of X, then the shorter ones in turn (in a
    # lookbehind, backward: the ranges that end at the position). A range
    # contains a match of X if X, read from a position in it, ends in it: the
    # ranges that contain none end before the nearest end of a match of X
    # from the position or after it, which is the end of the shortest match
    # of `.*?X` (`.` reads any character) over all the ways it may match. It
    # is laid out as
    #
    #          SHORTEST_MATCH_BEGIN shortest_match, after
    #   head:  SHORTEST_MATCH_FROM shortest_match
    #          PUSH next
    #          ... (X)
    #          SHORTEST_MATCH_END shortest_match
    #   next:  ANY
    #          JUMP head
    #   after: BEFORE_SHORTEST_MATCH shortest_match
    #          LOOP_BEFORE_SHORTEST_MATCH shortest_match, peek, memo (the ranges)
    #
    # (in a lookbehind, ANY_BACK, and the ranges a greedy loop of ANY_BACK,
    # then BEFORE_SHORTEST_MATCH shortest_match, as they are of ANY without
    # the optimizations). The shortest match reads X from each
    # position in turn, every way; each match of X records its end if it is
    # the nearest so far, and fails, and when all the ways have failed, the
    # matching goes on at `after`. The ends are compared by their distances
    # from the position where the shortest match began. X is not read from
    # the nearest end found or beyond it, where its matches end there or
    # beyond it, and a match that ends where it began takes the other ways
    # away. While the memo table is used, the nearest end from a position is
    # found by the DFAs of X, if it has them, and kept for the positions that
    # have the same one (see `ink_absence_t`), or kept for the position when
    # the shortest match finds it, if nothing else changes it.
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

    # Calls of subexpressions. A call enters the depth one deeper, whose
    # registers (but the captures) are its own: those of a depth entered for
    # the first time are as at the beginning of a matching. A call and a
    # return are undone by coming back to a choice before them.
    insn(:call, { target: :label },
         'Calls the subexpression at `target`: enters the depth one deeper, to return to the next instruction.'),
    insn(:return, {},
         'Returns from a call: leaves the depth, to the instruction after the call. At the depth 0, fails.'),

    # The bottom choices. Each try of a matching begins with one of them on
    # the stack of the choices, and coming back to it undoes all the changes
    # of the registers of the try.
    insn(:search_next, {},
         'The bottom choice of a search: no match from the position; the search goes on from the next character, ' \
         'or ends without a match at the end of the string.',
         internal: true),
    insn(:no_match, {}, 'The bottom choice of a matching from one position: it ends without a match.', internal: true),

    # The choice of a run of a loop of a character (see LOOP_SET).
    insn(:run_back, {},
         'Gives back the characters of the run before the position one at a time, down to where the run began ' \
         '(the first position of the run where the exit may), and moves to the exit of the loop (the instruction ' \
         'after it) at the first position where the exit may (by the bit 1 of the table of the loop), with the ' \
         'choice pushed again there if the run began before it. Fails if there is no such position.',
         internal: true),
  ].freeze

  # The instructions that a program has.
  PROGRAM_INSNS = INSNS.reject(&:internal)
  raise 'the internal instructions must be the last' unless INSNS.take(PROGRAM_INSNS.size) == PROGRAM_INSNS
end
