# frozen_string_literal: true

module Naraku
  class Compiler
    # The stages of the compiler, from the tree of a pattern to its program
    # lowered for an encoding. It is translated to C so that the order of the
    # stages and of the passes is written once.
    #
    # `build` and `lower` are stages of Kikyo (`%a{stage}`): in C, each runs
    # in an arena of its own, freed after its result is copied out, so the
    # tree, the IR and the tables of the passes do not outlive their stage.
    module Pipeline # :nodoc:
      # The settings of a compilation.
      Settings = Struct.new(
        # Without the optimizations, each choice is pushed, and the heads of
        # the loops are before their bodies.
        :optimize, #: bool
        # In bytes.
        :max_nfa_size, #: usize
        # The most keys of the memo locations for each position of a program
        # memoized so that `linear_time?` is true.
        :max_linear_memo_keys_per_char, #: u64
        :no_backtrack, #: bool
        :must_be_memoizable, #: bool
        # The span of an error of the execution settings.
        :pattern_length #: usize
      )

      # The parts of which the program is made, and nothing else of the stage.
      Lowered = Struct.new(
        :insns, #: Array[Lowering::insn]
        # The units of 8 bytes of the instructions.
        :num_units, #: usize
        # The tables of the IR, with the strings and the sets that the
        # lowering, the prefilter and the automata add to them.
        :strs, #: Array[String]
        :fold_strs, #: Array[Array[u32]]
        :folds, #: Array[IR::fold]
        :sets, #: Array[Array[C::range]]
        :group_lists, #: Array[Array[u32]]
        :repeats, #: Array[IR::repetition]
        :repeat_exits, #: Array[usize]
        :num_atomics, #: usize
        :num_looks, #: usize
        :num_shortest_matches, #: usize
        :num_captures, #: u32
        :memo, #: Lowering::memoization
        # Whether a memo location is in a lookbehind, where the matching may
        # reach it before the position where it began.
        :memo_backward, #: bool
        :prefilter, #: Prefilter::fields
        :nfa, #: Automaton::nfa?
        # Whether the program has no NFA because it would be larger than its
        # limit.
        :nfa_too_large, #: bool
        :absences #: Automaton::absences?
      )

      # The most units of the instructions of a program, and of each part of
      # it that its instructions refer to by their indices, which are in 24
      # bits. A program has fewer memo locations, whose largest index is
      # `Lowering::NO_MEMO`.
      MAX_PARTS = 1 << 24 #: usize

      module_function

      # In C, the tree is in the arena of the compiler, which `build` frees,
      # and the result is in the arena of the compiler after it.
      #
      #: (Tree tree, C::Encoding enc, C::EncodingCache encoding_cache, u32 num_captures, Settings settings) -> Lowered
      def compile(tree, enc, encoding_cache, num_captures, settings)
        ir = build(tree, enc, encoding_cache, num_captures, settings.optimize)
        lowered = lower(ir, enc, encoding_cache, settings)
        check_parts(lowered, settings)
        check_execution_settings(lowered, settings)
        lowered
      end

      # The build raises the error of the recursion at the same position that
      # its pass finds, after its check of `\K` in the lookarounds.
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

      # The lowering, the prefilter and the automata add strings and sets to
      # the IR, in this order.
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

      #: (Lowered lowered, Settings settings) -> void
      def check_parts(lowered, settings)
        locations, = lowered.memo
        counts = [lowered.num_units, locations.size + 1, lowered.strs.size, lowered.fold_strs.size,
                  lowered.folds.size, lowered.sets.size, lowered.group_lists.size, lowered.repeats.size,
                  lowered.num_atomics, lowered.num_looks, lowered.num_shortest_matches] #: Array[usize]
        return unless counts.any? { it > MAX_PARTS }

        raise PatternError.new(C::ERR_PROGRAM_TOO_LARGE, 0, settings.pattern_length)
      end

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
