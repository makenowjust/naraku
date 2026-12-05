# frozen_string_literal: true

# The instructions of the virtual machine of the matching (src/engine/vm.c),
# in one place: `rakelib/generators/engine_insns.rb` generates from them the opcodes,
# the names and the kinds of the operands (src/engine/generated/insns.h),
# from which the virtual machine, the verifier of the programs, the dump and
# the assembler of the compiler in Ruby (`Naraku::Program::INSNS`) are made.
#
# An instruction has an opcode and up to three operands, each a 32-bit
# unsigned integer of a kind (`OPERAND_KINDS`), which tells the verifier the
# range of its values. The instructions run in order; one that moves to
# another instruction says so.
#
# The matching keeps the current position, the registers (the captures, the
# values of the repetitions), the stack of the choices to come back to, and
# the trail, the log of the changes of the registers by which coming back to a
# choice undoes them.
module EngineInsns
  OPERAND_KINDS = {
    label: 'the index of an instruction',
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
    absence: 'the index of the registers of an absence operator',
    level: 'a level of the depth of the calls of subexpressions (a signed integer, in two\'s complement)',
    peek: 'the index of a string of the program of 257 bytes, each 0 to 3: a table of the bytes, and of the end of ' \
          'the string at 256',
  }.freeze

  MAX_OPERANDS = 3

  # `internal`: an instruction that the virtual machine puts after each
  # program, not one that a program has.
  Insn = Data.define(:name, :operands, :doc, :internal)

  def self.insn(name, operands, doc, internal: false) = Insn.new(name:, operands:, doc:, internal:)

  INSNS = [
    insn(:match, {}, 'The match ends here: the matching succeeds.'),
    insn(:fail, {}, 'Fails: the matching comes back to the last choice.'),
    insn(:jump, { target: :label }, 'Moves to `target`.'),
    insn(:push, { target: :label },
         'Pushes a choice to come back to: `target`, at the current position.'),
    insn(:loop_set, { set: :set, peek: :peek },
         'The head of a greedy loop whose iteration reads a character of `set`, and whose exit is the next ' \
         'instruction: looks up the byte at the current position in `peek` as SPLIT_PEEK does (bit 0 for the ' \
         'iteration, bit 1 for the exit). If the iteration may and the character at the position is of `set`, ' \
         'reads it, and runs again; if the exit may too, pushes a choice of the next instruction first. ' \
         'Otherwise, moves to the next instruction if the exit may, or fails.'),
    insn(:split_peek, { peek: :peek, target: :label },
         'Looks up the byte at the current position (256 at the end of the string) in `peek`: its bit 0 tells ' \
         'whether the matching from the next instruction may succeed from there, its bit 1 whether the one from ' \
         '`target` may. Goes on at the one that may; if both may, pushes a choice of `target` first. Fails if ' \
         'neither may.'),
    insn(:loop_peek, { peek: :peek, target: :label },
         'The head of a loop placed after its body: as SPLIT_PEEK, but the first branch (bit 0) is at ' \
         '`target`, and the rest (bit 1) at the next instruction. If both may, pushes a choice of the next ' \
         'instruction first.'),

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
    #   head:  REPEAT_GREEDY or REPEAT_LAZY  repeat, exit
    #          LOOP_ENTER repeat
    #   body:  ... (the contents)
    #          REPEAT_END repeat, head, exit
    #   exit:
    #
    # and is begun by REPEAT_INIT. Each iteration begins as LOOP_ENTER does;
    # those after the lower bound are optional, and are checked at
    # REPEAT_END for emptiness, if the repetition checks its iterations
    # (`checks_empty`: an iteration may end where it began). A repetition
    # that does not, from 0 without an upper bound, needs no REPEAT_INIT.
    insn(:repeat_init, { repeat: :repeat }, 'Begins a repetition: no iteration yet.'),
    insn(:repeat_greedy, { repeat: :repeat, exit: :label },
         'At the upper bound, moves to `exit`. Otherwise, pushes a choice of `exit` if the lower bound is reached, ' \
         'enters an iteration as LOOP_ENTER does, and moves to the body (the second instruction after).'),
    insn(:repeat_lazy, { repeat: :repeat, exit: :label },
         'Under the lower bound, moves to the next instruction (LOOP_ENTER). At the upper bound, moves to `exit`. ' \
         'Otherwise, pushes a choice of the next instruction, and moves to `exit`.'),
    insn(:loop_enter, { repeat: :repeat },
         'Enters an iteration: records where it begins, for the check of an empty iteration (if the repetition ' \
         'checks its iterations).'),
    insn(:repeat_end, { repeat: :repeat, head: :label, exit: :label },
         'Ends an iteration. An optional one that ends where it began is taken and ends the repetition at `exit` ' \
         'if the captures are those of when an iteration began at the position, one after another up to this ' \
         'one. Otherwise, the repetition goes on at `head`.'),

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

    # Absence operators. `(?~X)` reads the longest range from the current
    # position that contains no match of X, then the shorter ones in turn
    # (backward, in a lookbehind: the ranges that end at the position). A
    # range contains a match of X if X, read from a position in it, ends in
    # it; so the ranges that contain none are those before the nearest end
    # of a match of X from the position or after it. It is laid out as
    #
    #          ABSENCE_BEGIN absence, body
    #   step:  ABSENCE_STEP absence, body    (or ABSENCE_STEP_BACK)
    #          ABSENCE_SHORTER absence       (or ABSENCE_SHORTER_BACK)
    #          ... (to the matching after it)
    #   body:  ... (X)
    #          ABSENCE_MATCHED absence       (or ABSENCE_MATCHED_BACK)
    #
    # X is read from each position in turn, every way it may match (each
    # match of X fails, to try the next way), to find the nearest end.
    #
    # With the memo table, ABSENCE_BEGIN_CACHED takes the nearest end from
    # the earliest ends of the matches of X from the positions, which the
    # matching keeps for the search (see src/engine/absence.c): the step
    # reads X from a position only where it is not known. Its X reads no
    # group set out of it, makes no call, and is not in a subroutine, so that
    # the earliest end from a position depends on nothing else.
    insn(:absence_begin, { absence: :absence, body: :label },
         'Enters an absence operator: records the position, pushes a choice of the next instruction (the step), ' \
         'and reads X from the position at `body`.'),
    insn(:absence_begin_cached, { absence: :absence, body: :label },
         'Enters an absence operator as ABSENCE_BEGIN does, or by the earliest ends of the matches of X kept for ' \
         'the search, with the memo table: reads X at `body` from the positions where they are not known (with ' \
         'a choice of the step), then goes on as the step does.'),
    insn(:absence_matched, { absence: :absence },
         'X matched: records the end if it is the nearest, and fails. If it is where X began, X is not read ' \
         'from there any more.'),
    insn(:absence_matched_back, { absence: :absence }, 'The same as ABSENCE_MATCHED, X read backward.'),
    insn(:absence_step, { absence: :absence, body: :label },
         'X was read every way from a position: reads it from the next position at `body` (with a choice of this ' \
         'instruction) if a match from there may end nearer. Otherwise, moves to the end of the longest range ' \
         'that contains no match, pushes a choice of the next instruction for the shorter ones, and goes on at ' \
         'the second instruction after; fails if there is none.'),
    insn(:absence_step_back, { absence: :absence, body: :label }, 'The same as ABSENCE_STEP, X read backward.'),
    insn(:absence_shorter, { absence: :absence },
         'Moves to the end of the range one character shorter, with a choice of this instruction for the next ' \
         'one, if any.'),
    insn(:absence_shorter_back, { absence: :absence }, 'The same as ABSENCE_SHORTER, the range read backward.'),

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
  ].freeze

  # The instructions that a program has.
  PROGRAM_INSNS = INSNS.reject(&:internal)
  raise 'the internal instructions must be the last' unless INSNS.take(PROGRAM_INSNS.size) == PROGRAM_INSNS
end
