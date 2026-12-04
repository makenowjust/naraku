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
    set: 'the index of a set of characters of the program',
    capture: 'the number of a group (1 to the number of the groups)',
    repeat: 'the index of a repetition of the program',
    atomic: 'the index of a register of an atomic group',
  }.freeze

  MAX_OPERANDS = 3

  Insn = Data.define(:name, :operands, :doc)

  def self.insn(name, operands, doc) = Insn.new(name:, operands:, doc:)

  INSNS = [
    insn(:match, {}, 'The match ends here: the matching succeeds.'),
    insn(:fail, {}, 'Fails: the matching comes back to the last choice.'),
    insn(:jump, { target: :label }, 'Moves to `target`.'),
    insn(:push, { target: :label },
         'Pushes a choice to come back to: `target`, at the current position.'),

    # Characters
    insn(:str, { str: :str }, 'Reads the bytes of `str`.'),
    insn(:set, { set: :set }, 'Reads a character of `set`.'),
    insn(:any, {}, 'Reads a character.'),
    insn(:any_but_newline, {}, 'Reads a character other than the newline (U+000A).'),

    # Assertions
    insn(:begin_line, {}, 'At the beginning of a line (`^`).'),
    insn(:end_line, {}, 'At the end of a line (`$`).'),
    insn(:begin_string, {}, 'At the beginning of the string (`\A`).'),
    insn(:end_string, {}, 'At the end of the string (`\z`).'),
    insn(:end_string_loose, {}, 'At the end of the string, or before a newline that ends it (`\Z`).'),
    insn(:begin_matching, {}, 'Where the matching began (`\G`).'),
    insn(:word_boundary, { word: :set },
         'Between a character of `word` and one that is not (or an end of the string) (`\b`).'),
    insn(:not_word_boundary, { word: :set }, 'Not between a character of `word` and one that is not (`\B`).'),

    # Captures
    insn(:capture_begin, { group: :capture },
         'Enters the group: unsets it, and records the position where it begins.'),
    insn(:capture_end, { group: :capture }, 'Leaves the group: sets it, from where it began to the current position.'),

    # Repetitions. A repetition is laid out as
    #
    #   head:  REPEAT_GREEDY or REPEAT_LAZY  repeat, exit
    #          LOOP_ENTER repeat
    #   body:  ... (the contents)
    #          REPEAT_END repeat, head, exit
    #   exit:
    #
    # and is begun by REPEAT_INIT. The iterations up to the lower bound go
    # into the body directly; the others are optional, begin with
    # LOOP_ENTER, and are checked at REPEAT_END for emptiness.
    insn(:repeat_init, { repeat: :repeat }, 'Begins a repetition: no iteration yet.'),
    insn(:repeat_greedy, { repeat: :repeat, exit: :label },
         'Under the lower bound, moves to the body (the second instruction after). At the upper bound, moves to ' \
         '`exit`. Otherwise, pushes a choice of `exit`, enters an optional iteration, and moves to the body.'),
    insn(:repeat_lazy, { repeat: :repeat, exit: :label },
         'Under the lower bound, moves to the body (the second instruction after). At the upper bound, moves to ' \
         '`exit`. Otherwise, pushes a choice of the next instruction (LOOP_ENTER), and moves to `exit`.'),
    insn(:loop_enter, { repeat: :repeat },
         'Enters an optional iteration: records where it begins, for the check of an empty iteration.'),
    insn(:repeat_end, { repeat: :repeat, head: :label, exit: :label },
         'Ends an iteration. An optional one is checked for emptiness: if it made progress, or it is a mandatory ' \
         'one, the repetition goes on at `head`; if it is empty, the repetition ends at `exit`; otherwise it fails.'),

    # Atomic groups
    insn(:atomic_begin, { atomic: :atomic }, 'Enters an atomic group: records the height of the stack of the choices.'),
    insn(:atomic_end, { atomic: :atomic },
         'Leaves an atomic group: takes away the choices pushed in it.'),
  ].freeze
end
