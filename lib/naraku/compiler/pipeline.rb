# frozen_string_literal: true

module Naraku
  class Compiler
    # The stages of the compiler, translated to C so that the order of the
    # stages and of the passes is written once. In C, each stage of Kikyo
    # (`%a{stage}`) runs in an arena of its own, freed after its result is
    # copied out.
    module Pipeline # :nodoc:
      Settings = Struct.new(
        :optimize, #: bool
        # Without the automata and the memo locations, and with a prefilter of
        # the first bytes alone, unless the pattern needs an automaton or the
        # memo table.
        :fast_compile, #: bool
        # In bytes.
        :max_nfa_size, #: usize
        :max_linear_memo_keys_per_char, #: u64
        :no_backtrack, #: bool
        :must_be_memoizable, #: bool
        # The span of an error of the execution settings.
        :pattern_length #: usize
      )

      # Nothing else of the stage.
      Lowered = Struct.new(
        :insns, #: Array[Lowering::insn]
        # In units of 8 bytes.
        :num_units, #: usize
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
        # Whether a memo location is in a lookbehind.
        :memo_backward, #: bool
        :prefilter, #: Prefilter::fields
        :nfa, #: Automaton::nfa?
        :nfa_too_large, #: bool
        :absences, #: Automaton::absences?
        :fast_compile, #: bool
        # The memo locations laid out, of a fast compile too.
        :num_places #: usize
      )

      # The most units of the instructions, and of each part they refer to by
      # indices of 24 bits. The memo locations are fewer, up to
      # `Lowering::NO_MEMO`.
      MAX_PARTS = 1 << 24 #: usize

      module_function

      # In C, `build` frees the tree, and the result is in the arena after it.
      #
      #: (Tree tree, C::Encoding enc, C::EncodingCache encoding_cache, u32 num_captures, Settings settings) -> Lowered
      def compile(tree, enc, encoding_cache, num_captures, settings)
        ir = build(tree, enc, encoding_cache, num_captures, settings.optimize, settings.optimize && !fast_compile?(settings))
        lowered = lower(ir, enc, encoding_cache, settings)
        check_parts(lowered, settings)
        check_execution_settings(lowered, settings)
        lowered
      end

      # The errors of the pattern that the encoding of a program does not
      # change, in `enc`, the encoding of the pattern, and, with `warnings`,
      # the warnings of the classes. Any program of the pattern is compiled
      # after it.
      #
      #: (Tree tree, C::Encoding enc, C::EncodingCache encoding_cache, bool warnings) -> Array[PatternChecks::warning]
      def check(tree, enc, encoding_cache, warnings)
        names = Names.new(enc)
        char_sets = CharSets.new(enc, encoding_cache, names, CaseFolds.new(enc, encoding_cache))
        recursion = nil #: usize?
        recursion = RecursionAtSamePosition.new(tree, Nullable.new(tree)).find if tree.calls?
        checks = PatternChecks.new(tree, names, char_sets)
        checks.check(recursion)
        return [] unless warnings

        checks.warnings
      end

      #: %a{stage} (Tree tree, C::Encoding enc, C::EncodingCache encoding_cache, u32 num_captures, bool optimize,
      #   bool inline_calls) -> IR
      def build(tree, enc, encoding_cache, num_captures, optimize, inline_calls)
        names = Names.new(enc)
        folds = CaseFolds.new(enc, encoding_cache)
        char_sets = CharSets.new(enc, encoding_cache, names, folds)
        nullable = Nullable.new(tree)
        inlined = Array.new(tree.nodes.size, false)
        inlined = InlinedCalls.new(tree).find if inline_calls
        rewrites = TreeRewrites.new(tree, enc, char_sets, nullable)
        builder = Builder.new(tree, enc, optimize, names, folds, char_sets, nullable, rewrites, inlined)
        builder.build_pattern(num_captures)
      end

      # The lowering, the prefilter and the automata add strings and sets to
      # the IR, in this order.
      #
      #: %a{stage} (IR ir, C::Encoding enc, C::EncodingCache encoding_cache, Settings settings) -> Lowered
      def lower(ir, enc, encoding_cache, settings)
        return lower_fast_compile(ir, enc, encoding_cache, settings) if fast_compile?(settings)

        memo_locations = MemoLocations.new(ir)
        locations = memo_locations.locations
        memo_backward = memo_locations.backward?(locations)
        first_bytes = nil #: FirstBytes?
        first_bytes = FirstBytes.new(ir, enc, encoding_cache, false) if settings.optimize
        first_units = nil #: FirstBytes?
        first_units = FirstBytes.new(ir, enc, encoding_cache, true) if settings.optimize && FirstBytes.units?(enc)
        lowering = Lowering.new(ir, memo_locations.places, locations, first_bytes, settings.max_linear_memo_keys_per_char,
                                settings.optimize, false)
        lowering.lower_program(enc)
        memo = lowering.memoization
        prefilter = first_bytes.nil? ? Prefilter.none : Prefilter.of(ir, enc, first_bytes, first_units)
        automaton = Automaton.new(ir, enc, encoding_cache, settings.max_nfa_size / Internal::NFA_STATE_SIZE)
        nfa = automaton.to_a
        absences = nil #: Automaton::absences?
        absences = automaton.absences if ir.num_shortest_matches.positive?
        Lowered.new(lowering.insns, lowering.num_units, ir.strs, ir.fold_strs, ir.folds, ir.sets, ir.group_lists, ir.repeats,
                    lowering.repeat_exits, ir.num_atomics, ir.num_looks, ir.num_shortest_matches, ir.num_captures, memo,
                    memo_backward, prefilter, nfa, automaton.too_large?, absences, false, lowering.num_places)
      end

      #: (Settings settings) -> bool
      def fast_compile?(settings) = settings.fast_compile && !settings.no_backtrack && !settings.must_be_memoizable

      #: (IR ir, C::Encoding enc, C::EncodingCache encoding_cache, Settings settings) -> Lowered
      def lower_fast_compile(ir, enc, encoding_cache, settings)
        locations = {} #: Hash[usize, MemoLocations::location]
        first_bytes = nil #: FirstBytes?
        first_bytes = FirstBytes.new(ir, enc, encoding_cache, false) if settings.optimize
        lowering = Lowering.new(ir, MemoLocations.places(ir), locations, first_bytes, settings.max_linear_memo_keys_per_char,
                                settings.optimize, true)
        lowering.lower_program(enc)
        memo = [[], [], false] #: Lowering::memoization
        prefilter = Prefilter.none
        unless first_bytes.nil?
          units = FirstBytes.units?(enc)
          first_unit = units ? FirstBytes.new(ir, enc, encoding_cache, true)[0] : 0 #: FirstBytes::byte_set
          prefilter = Prefilter.of_first_bytes(ir, first_bytes[0], units, first_unit)
        end
        Lowered.new(lowering.insns, lowering.num_units, ir.strs, ir.fold_strs, ir.folds, ir.sets, ir.group_lists, ir.repeats,
                    lowering.repeat_exits, ir.num_atomics, ir.num_looks, ir.num_shortest_matches, ir.num_captures, memo,
                    false, prefilter, nil, false, nil, true, lowering.num_places)
      end

      # The calls that `compile_tree` expands, or `nil` if the pattern is
      # compiled by `compile`.
      #
      #: (Tree tree, Settings settings) -> Array[bool]?
      def tree_lowering_calls(tree, settings)
        return nil unless fast_compile?(settings) && settings.optimize

        TreeLowering.calls_of(tree)
      end

      # `compile` of a fast compile without the IR, for `inlined` of
      # `tree_lowering_calls`.
      #
      #: (Tree tree, C::Encoding enc, C::EncodingCache encoding_cache, u32 num_captures, Settings settings,
      #   Array[bool] inlined) -> Lowered
      def compile_tree(tree, enc, encoding_cache, num_captures, settings, inlined)
        lowered = lower_tree(tree, enc, encoding_cache, num_captures, inlined)
        check_parts(lowered, settings)
        check_execution_settings(lowered, settings)
        lowered
      end

      #: %a{stage} (Tree tree, C::Encoding enc, C::EncodingCache encoding_cache, u32 num_captures, Array[bool] inlined)
      #   -> Lowered
      def lower_tree(tree, enc, encoding_cache, num_captures, inlined)
        lowering = TreeLowering.new(tree, enc, encoding_cache, inlined)
        lowering.lower(num_captures)
        ir = lowering.ir
        memo = [[], [], false] #: Lowering::memoization
        Lowered.new(lowering.insns, lowering.num_units, ir.strs, ir.fold_strs, ir.folds, ir.sets, ir.group_lists, ir.repeats,
                    lowering.repeat_exits, ir.num_atomics, ir.num_looks, 0, ir.num_captures, memo, false,
                    lowering.prefilter, nil, false, nil, true, lowering.num_places)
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
