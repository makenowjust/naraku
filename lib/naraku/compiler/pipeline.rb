# frozen_string_literal: true

module Naraku
  class Compiler
    # The flow of the compiler, from the tree of the compiler (`Tree`) of a
    # pattern to its program lowered for an encoding, a stage after another:
    #
    # 1. the IR of the tree (`build`: the passes that read the tree, and the
    #    build of the IR by `Builder`);
    # 2. the program of the IR (`lower`: the passes that read the IR, and the
    #    instructions of the virtual machine by `Lowering`, with the memo
    #    locations of the program);
    # 3. the checks of the execution settings written at the head of the
    #    pattern that the compiler reads (`check_execution_settings`).
    #
    # Each stage calls its passes in their order (lib/naraku/compiler/pass),
    # and gives their results to the passes after them. The tree is made of
    # the tree of the parser before it (`Tree.of` of its Hashes in Ruby,
    # `ink_tree_of` of the tree of the parser of C), and the program of the
    # parts lowered after it (`Naraku::Program.new` in Ruby, `ink_program_of`
    # in C; see `Naraku::Compiler`). It is translated to C (kikyo/README.md),
    # so that the order of the stages and of the passes is written once.
    #
    # `build` and `lower` are stages of Kikyo (`%a{stage}`): in C, each runs
    # in an arena of its own, and its result is copied into a new arena, with
    # the arena of the stage and that of its input freed. So the objects that
    # the program does not have (the tree, the IR, and the tables of the
    # passes) are freed after the stage that reads them.
    module Pipeline # :nodoc:
      # The settings of a compilation.
      Settings = Struct.new(
        # Whether the program is made with the optimizations (without them,
        # each choice is pushed, and the heads of the loops are before their
        # bodies).
        :optimize, #: bool
        # The limit of the size of the NFA, in bytes (`max_nfa_size` of
        # `nk_pattern_limits_t`, which the parser keeps).
        :max_nfa_size, #: usize
        # The most keys of the memo locations for each position of a program
        # memoized so that `linear_time?` is true
        # (`Lowering::DEFAULT_MAX_LINEAR_MEMO_KEYS_PER_CHAR` by default).
        :max_linear_memo_keys_per_char, #: u64
        # Whether the pattern is `(**no_backtrack)`: the program must have an
        # NFA.
        :no_backtrack, #: bool
        # Whether the pattern is `(**must_be_memoizable)`: the program must be
        # memoized so that `linear_time?` is true.
        :must_be_memoizable, #: bool
        # The length of the pattern in bytes, the span of an error of the
        # execution settings.
        :pattern_length #: usize
      )

      # The program lowered of the IR (`lower`): the parts of which the
      # program is made, and nothing else of the stage (the IR, the Lowering
      # and the passes are not in it, and are freed with the arena of the
      # stage in C).
      Lowered = Struct.new(
        # The instructions of the program (`Lowering#insns`), and their units
        # of 8 bytes (`Lowering#num_units`).
        :insns, #: Array[Lowering::insn]
        :num_units, #: usize
        # The tables of the IR that the program has, with the strings and the
        # sets that the lowering, the prefilter and the automata add to them:
        # the strings (`IR#strs`), the strings of the codes after the case
        # folding (`IR#fold_strs`), the case foldings (`IR#folds`), the sets
        # (`IR#sets`), the lists of the numbers of groups (`IR#group_lists`)
        # and the repetitions (`IR#repeats`).
        :strs, #: Array[String]
        :fold_strs, #: Array[Array[u32]]
        :folds, #: Array[IR::fold]
        :sets, #: Array[Array[code_range]]
        :group_lists, #: Array[Array[u32]]
        :repeats, #: Array[IR::repetition]
        # The label of the exit of each repetition (`Lowering#repeat_exits`).
        :repeat_exits, #: Array[usize]
        # The numbers of the atomic groups, of the lookarounds, of the
        # shortest matches of the absence operators and of the groups of the
        # IR (`IR#num_atomics`, ...).
        :num_atomics, #: usize
        :num_looks, #: usize
        :num_shortest_matches, #: usize
        :num_captures, #: u32
        # The memo locations of the program (`Lowering#memoization`).
        :memo, #: Lowering::memoization
        # Whether a memo location is in a lookbehind, where the matching may
        # reach it before the position where it began
        # (`MemoLocations#backward?`).
        :memo_backward, #: bool
        # The prefilter (`Prefilter.of`, or `Prefilter.none` without the
        # optimizations).
        :prefilter, #: Prefilter::fields
        # The NFA of the program (`Automaton#to_a`), or nil.
        :nfa, #: Automaton::nfa?
        # Whether the program has no NFA because it would be larger than its
        # limit (`Automaton#too_large?`).
        :nfa_too_large, #: bool
        # The automata of the absence operators (`Automaton#absences`), nil for
        # a pattern without them.
        :absences #: Automaton::absences?
      )

      # The most units of the instructions of a program, and of each part of
      # it that its instructions refer to by their indices, which are in 24
      # bits (the slot `a` of the operands, tools/lib/engine_insns.rb). A
      # program has fewer memo locations, whose largest index is
      # `Lowering::NO_MEMO`.
      MAX_PARTS = 1 << 24 #: usize

      module_function

      # The program of the tree `tree` of a pattern of `num_captures` groups
      # for `enc`, lowered with `settings`, the data of the encoding kept in
      # `encoding_cache` (of the compilation, which its caller makes and
      # frees). An error of the pattern is a `PatternError`. In C, the C calls it with the tree in the arena of the
      # compiler, which `build` frees, and the result is in the arena of the
      # compiler after it.
      #
      #: (Tree tree, C::Encoding enc, C::EncodingCache encoding_cache, u32 num_captures, Settings settings) -> Lowered
      def compile(tree, enc, encoding_cache, num_captures, settings)
        ir = build(tree, enc, encoding_cache, num_captures, settings.optimize)
        lowered = lower(ir, enc, encoding_cache, settings)
        check_parts(lowered, settings)
        check_execution_settings(lowered, settings)
        lowered
      end

      # The IR of the tree `tree` of a pattern of `num_captures` groups for
      # `enc`, with the optimizations if `optimize`: the passes that read the
      # tree (pass/tree), and then the build of the IR (pass/build.rb), which
      # reads their results. The build raises the error of the recursion at
      # the same position that its pass finds, after its check of `\K` in the
      # lookarounds (see `Builder#build_pattern`).
      #
      #: %a{stage} (Tree tree, C::Encoding enc, C::EncodingCache encoding_cache, u32 num_captures, bool optimize) -> IR
      def build(tree, enc, encoding_cache, num_captures, optimize)
        names = Names.new(enc)
        folds = CaseFolds.new(enc, encoding_cache)
        char_sets = CharSets.new(enc, encoding_cache, names, folds)
        nullable = Nullable.new(tree)
        recursion = RecursionAtSamePosition.new(tree, nullable).find
        inlined = Array.new(tree.nodes.size, false)
        inlined = InlinedCalls.new(tree).find if optimize
        rewrites = TreeRewrites.new(tree, enc, char_sets, nullable)
        builder = Builder.new(tree, enc, optimize, names, folds, char_sets, nullable, rewrites, inlined)
        builder.build_pattern(num_captures, recursion)
      end

      # The program of the IR `ir` lowered for `enc` (whose data are kept in
      # `encoding_cache`) with `settings`: the passes that read the IR before
      # the lowering (pass/ir: the memo locations, and the first bytes of the
      # blocks with the optimizations), the lowering (pass/lower.rb), which
      # reads their results, and the passes that make the other parts of the
      # program of the IR after it (the prefilter with the optimizations, and
      # the automata). The lowering, the prefilter and the automata add
      # strings and sets to the IR, in this order, which the program has.
      #
      #: %a{stage} (IR ir, C::Encoding enc, C::EncodingCache encoding_cache, Settings settings) -> Lowered
      def lower(ir, enc, encoding_cache, settings)
        memo_locations = MemoLocations.new(ir)
        locations = memo_locations.locations
        memo_backward = memo_locations.backward?(locations)
        first_bytes = nil #: FirstBytes?
        first_bytes = FirstBytes.new(ir, enc, encoding_cache) if settings.optimize
        lowering = Lowering.new(ir, memo_locations.places, locations, first_bytes, settings.max_linear_memo_keys_per_char,
                                settings.optimize)
        lowering.lower_program(enc)
        memo = lowering.memoization
        prefilter = first_bytes.nil? ? Prefilter.none : Prefilter.of(ir, enc, first_bytes)
        automaton = Automaton.new(ir, enc, settings.max_nfa_size / Internal::NFA_STATE_SIZE)
        nfa = automaton.to_a
        absences = nil #: Automaton::absences?
        absences = automaton.absences if ir.num_shortest_matches.positive?
        Lowered.new(lowering.insns, lowering.num_units, ir.strs, ir.fold_strs, ir.folds, ir.sets, ir.group_lists, ir.repeats,
                    lowering.repeat_exits, ir.num_atomics, ir.num_looks, ir.num_shortest_matches, ir.num_captures, memo,
                    memo_backward, prefilter, nfa, automaton.too_large?, absences)
      end

      # Raises `PROGRAM_TOO_LARGE` (the span is the whole pattern) if the
      # program lowered `lowered` has more than `MAX_PARTS` of the units of
      # the instructions, the strings, the strings of the codes after the case
      # folding, the case foldings, the sets, the lists of groups, the
      # repetitions, the atomic groups, the lookarounds or the absence
      # operators, or more than `MAX_PARTS - 1` memo locations.
      #
      #: (Lowered lowered, Settings settings) -> void
      def check_parts(lowered, settings)
        locations, = lowered.memo
        counts = [lowered.num_units, locations.size + 1, lowered.strs.size, lowered.fold_strs.size,
                  lowered.folds.size, lowered.sets.size, lowered.group_lists.size, lowered.repeats.size,
                  lowered.num_atomics, lowered.num_looks, lowered.num_shortest_matches] #: Array[usize]
        return unless counts.any? { it > MAX_PARTS }

        raise PatternError.new(C::ERR_PROGRAM_TOO_LARGE, 0, settings.pattern_length)
      end

      # Raises an error of the pattern for an execution setting written at
      # its head that the program lowered `lowered` does not meet:
      # `(**no_backtrack)` without an NFA (`NFA_SIZE_LIMIT_EXCEEDED` if the NFA
      # would be larger than its limit, `BACKTRACKING_REQUIRED` for a
      # construction that needs backtracking), and `(**must_be_memoizable)` on
      # a program not memoized so that `linear_time?` is true
      # (`NOT_MEMOIZABLE`). The span is the whole pattern.
      #
      #: (Lowered lowered, Settings settings) -> void
      def check_execution_settings(lowered, settings)
        if settings.no_backtrack && lowered.nfa.nil?
          code = lowered.nfa_too_large ? C::ERR_NFA_SIZE_LIMIT_EXCEEDED : C::ERR_BACKTRACKING_REQUIRED
          raise PatternError.new(code, 0, settings.pattern_length)
        end
        _, _, linear = lowered.memo
        raise PatternError.new(C::ERR_NOT_MEMOIZABLE, 0, settings.pattern_length) if settings.must_be_memoizable && !linear
      end
    end
  end
end
