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
        # the first bytes alone, by `lower_tree` where `tree_lowering?`; the
        # full compile otherwise.
        :fast_compile, #: bool
        # In bytes.
        :max_nfa_size, #: usize
        :max_linear_memo_keys_per_char, #: u64
        :no_backtrack, #: bool
        :must_be_memoizable, #: bool
        # The span of an error of the execution settings.
        :pattern_length #: usize
      )

      # The most units of the instructions, and of each part they refer to by
      # indices of 24 bits. The memo locations are fewer, up to
      # `Lowering::NO_MEMO`.
      MAX_PARTS = 1 << 24 #: usize

      module_function

      # In C, `build` frees the arrays of the nodes, and the result is in the arena after it.
      #
      #: (Array[Internal::flat_node_t] nodes, Array[Internal::flat_class_expr_t] exprs, C::Encoding enc,
      #   C::EncodingCache encoding_cache, u32 num_captures, Settings settings) -> IR
      def compile(nodes, exprs, enc, encoding_cache, num_captures, settings)
        ir = build(nodes, exprs, enc, encoding_cache, num_captures, settings.optimize)
        ir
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
      #   C::EncodingCache encoding_cache, u32 num_captures, bool optimize) -> IR
      def build(nodes, exprs, enc, encoding_cache, num_captures, optimize)
        groups = FlatNodes.groups_of(nodes)
        names = Names.new(enc)
        folds = CaseFolds.new(enc, encoding_cache)
        char_sets = CharSets.new(nodes, exprs, enc, encoding_cache, names, folds)
        nullable = Nullable.new(nodes, groups)
        inlined = Array.new(nodes.size, false)
        inlined = InlinedCalls.new(nodes, groups).find if optimize
        rewrites = TreeRewrites.new(nodes, groups, enc, char_sets, nullable, inlined)
        builder = Builder.new(nodes, exprs, groups, enc, optimize, names, folds, char_sets, nullable, rewrites, inlined)
        builder.build_pattern(num_captures)
      end

      # The lowering, the prefilter and the automata add strings and sets to
      # the IR, in this order. `words` has room for `Lowering.units_bound(ir)`
      # units.
      #
      #: (IR ir, C::Encoding enc, C::EncodingCache encoding_cache, Settings settings, Array[u32] words) -> Lowering
      def lower(ir, enc, encoding_cache, settings, words)
        memo_locations = MemoLocations.new(ir)
        locations = memo_locations.locations
        memo_backward = memo_locations.backward?(locations)
        first_bytes = nil #: FirstBytes?
        first_bytes = FirstBytes.new(ir, enc, encoding_cache, false) if settings.optimize
        first_units = nil #: FirstBytes?
        first_units = FirstBytes.new(ir, enc, encoding_cache, true) if settings.optimize && FirstBytes.units?(enc)
        lowering = Lowering.new(ir, memo_locations.places, locations, first_bytes, settings.max_linear_memo_keys_per_char,
                                settings.optimize, words)
        lowering.lower_program(enc)
        lowering.memoize(memo_backward)
        prefilter = first_bytes.nil? ? Prefilter.none : Prefilter.of(ir, enc, first_bytes, first_units)
        automaton = Automaton.new(ir, enc, encoding_cache, settings.max_nfa_size / Internal::NFA_STATE_SIZE)
        nfa = automaton.to_a
        absences = nil #: Automaton::absences?
        absences = automaton.absences if ir.num_shortest_matches.positive?
        lowering.add_automata(prefilter, nfa, automaton.too_large?, absences)
        locations_of, = lowering.memo
        check_parts(lowering.num_units, locations_of.size, ir.strs.size, ir.sets.size, ir, settings)
        check_execution_settings(lowering, settings)
        lowering
      end

      # Whether `lower_tree` lowers the pattern, not `lower`.
      #
      #: (Array[Internal::flat_node_t] nodes, Settings settings) -> bool
      def tree_lowering?(nodes, settings)
        settings.fast_compile && settings.optimize && !settings.no_backtrack && !settings.must_be_memoizable &&
          TreeLowering.lowers?(nodes, FlatNodes.groups_of(nodes))
      end

      # The facts of the nodes of `TreeLowering`, before `lower_tree`.
      #
      #: (Array[Internal::flat_node_t] nodes, Array[Internal::flat_class_expr_t] exprs, C::Encoding enc,
      #   C::EncodingCache encoding_cache, u32 num_captures) -> TreeLowering
      def analyze_tree(nodes, exprs, enc, encoding_cache, num_captures)
        lowering = TreeLowering.new(nodes, exprs, FlatNodes.groups_of(nodes), enc, encoding_cache)
        lowering.analyze_nodes(num_captures)
        lowering
      end

      # `lower` of a fast compile without the IR, into `parts`, which has room
      # for `lowering.bounds`.
      #
      #: (TreeLowering lowering, Settings settings, TreeLowering::Parts parts) -> void
      def lower_tree(lowering, settings, parts)
        lowering.lower(parts)
        check_parts(lowering.num_units, 0, lowering.num_strs, lowering.num_sets, lowering.ir, settings)
      end

      #: (usize num_units, usize num_memo_locations, usize num_strs, usize num_sets, IR ir, Settings settings) -> void
      def check_parts(num_units, num_memo_locations, num_strs, num_sets, ir, settings)
        return unless [num_units, num_memo_locations + 1, num_strs, ir.fold_strs.size, ir.folds.size, num_sets,
                       ir.group_lists.size, ir.repeats.size, ir.num_atomics, ir.num_looks,
                       ir.num_shortest_matches].any? { it > MAX_PARTS }

        raise PatternError.new(C::ERR_PROGRAM_TOO_LARGE, 0, settings.pattern_length)
      end

      #: (Lowering lowering, Settings settings) -> void
      def check_execution_settings(lowering, settings)
        if settings.no_backtrack && lowering.nfa.nil?
          code = lowering.nfa_too_large ? C::ERR_NFA_SIZE_LIMIT_EXCEEDED : C::ERR_BACKTRACKING_REQUIRED
          raise PatternError.new(code, 0, settings.pattern_length)
        end
        _, _, linear = lowering.memo
        raise PatternError.new(C::ERR_NOT_MEMOIZABLE, 0, settings.pattern_length) if settings.must_be_memoizable && !linear
      end
    end
  end
end
