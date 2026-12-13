# frozen_string_literal: true

module Naraku
  class Compiler
    # The stages of the compiler, translated to C so that the order of the
    # stages and of the passes is written once. In C, each stage of Kikyo
    # (`%a{kikyo:stage}`) runs in an arena of its own, freed after its result is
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

      # In C, `build` frees the arrays of the nodes, and the result is in the arena after it.
      #
      #: (Array[Internal::flat_node_t] nodes, Array[Internal::flat_class_expr_t] exprs, C::Encoding enc,
      #   C::EncodingCache encoding_cache, u32 num_captures, Settings settings) -> Lowered
      def compile(nodes, exprs, enc, encoding_cache, num_captures, settings)
        ir = build(nodes, exprs, enc, encoding_cache, num_captures, settings.optimize,
                   settings.optimize && !fast_compile?(settings))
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
      #: (Array[Internal::flat_node_t] nodes, Array[Internal::flat_class_expr_t] exprs, C::Encoding enc,
      #   C::EncodingCache encoding_cache, bool warnings) -> Array[PatternChecks::warning]
      def check(nodes, exprs, enc, encoding_cache, warnings)
        groups = FlatNodes.groups_of(nodes)
        names = Names.new(enc)
        char_sets = CharSets.new(nodes, exprs, enc, encoding_cache, names, CaseFolds.new(enc, encoding_cache))
        recursion = nil #: usize?
        recursion = RecursionAtSamePosition.new(nodes, groups, Nullable.new(nodes, groups)).find if FlatNodes.calls?(nodes)
        checks = PatternChecks.new(nodes, exprs, groups, names, char_sets)
        checks.check(recursion)
        return [] unless warnings

        checks.warnings
      end

      #: %a{kikyo:stage} (Array[Internal::flat_node_t] nodes, Array[Internal::flat_class_expr_t] exprs, C::Encoding enc,
      #   C::EncodingCache encoding_cache, u32 num_captures, bool optimize, bool inline_calls) -> IR
      def build(nodes, exprs, enc, encoding_cache, num_captures, optimize, inline_calls)
        groups = FlatNodes.groups_of(nodes)
        names = Names.new(enc)
        folds = CaseFolds.new(enc, encoding_cache)
        char_sets = CharSets.new(nodes, exprs, enc, encoding_cache, names, folds)
        nullable = Nullable.new(nodes, groups)
        inlined = Array.new(nodes.size, false)
        inlined = InlinedCalls.new(nodes, groups).find if inline_calls
        rewrites = TreeRewrites.new(nodes, groups, enc, char_sets, nullable, inlined)
        builder = Builder.new(nodes, exprs, groups, enc, optimize, names, folds, char_sets, nullable, rewrites, inlined)
        builder.build_pattern(num_captures)
      end

      # The lowering, the prefilter and the automata add strings and sets to
      # the IR, in this order.
      #
      #: %a{kikyo:stage} (IR ir, C::Encoding enc, C::EncodingCache encoding_cache, Settings settings) -> Lowered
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

      # Whether `compile_tree` compiles the pattern, not `compile`.
      #
      #: (Array[Internal::flat_node_t] nodes, Settings settings) -> bool
      def tree_lowering?(nodes, settings)
        fast_compile?(settings) && settings.optimize && TreeLowering.lowers?(nodes, FlatNodes.groups_of(nodes))
      end

      # `compile` of a fast compile without the IR.
      #
      #: (Array[Internal::flat_node_t] nodes, Array[Internal::flat_class_expr_t] exprs, C::Encoding enc,
      #   C::EncodingCache encoding_cache, u32 num_captures, Settings settings) -> Lowered
      def compile_tree(nodes, exprs, enc, encoding_cache, num_captures, settings)
        lowered = lower_tree(nodes, exprs, enc, encoding_cache, num_captures)
        check_parts(lowered, settings)
        check_execution_settings(lowered, settings)
        lowered
      end

      #: %a{kikyo:stage} (Array[Internal::flat_node_t] nodes, Array[Internal::flat_class_expr_t] exprs, C::Encoding enc,
      #   C::EncodingCache encoding_cache, u32 num_captures) -> Lowered
      def lower_tree(nodes, exprs, enc, encoding_cache, num_captures)
        lowering = TreeLowering.new(nodes, exprs, FlatNodes.groups_of(nodes), enc, encoding_cache)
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
