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
        # the first bytes alone, by `compile_tree` where `tree_lowering?`; the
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
        ir = build(nodes, exprs, enc, encoding_cache, num_captures, settings.optimize)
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
      # the IR, in this order.
      #
      #: %a{kikyo:stage} (IR ir, C::Encoding enc, C::EncodingCache encoding_cache, Settings settings) -> Lowered
      def lower(ir, enc, encoding_cache, settings)
        memo_locations = MemoLocations.new(ir)
        locations = memo_locations.locations
        memo_backward = memo_locations.backward?(locations)
        first_bytes = nil #: FirstBytes?
        first_bytes = FirstBytes.new(ir, enc, encoding_cache, false) if settings.optimize
        first_units = nil #: FirstBytes?
        first_units = FirstBytes.new(ir, enc, encoding_cache, true) if settings.optimize && FirstBytes.units?(enc)
        lowering = Lowering.new(ir, memo_locations.places, locations, first_bytes, settings.max_linear_memo_keys_per_char,
                                settings.optimize)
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

      # Whether `compile_tree` compiles the pattern, not `compile`.
      #
      #: (Array[Internal::flat_node_t] nodes, Settings settings) -> bool
      def tree_lowering?(nodes, settings)
        settings.fast_compile && settings.optimize && !settings.no_backtrack && !settings.must_be_memoizable &&
          TreeLowering.lowers?(nodes, FlatNodes.groups_of(nodes))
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

      # The checks and the fast compile of the onepass compile.
      Onepassed = Data.define(
        :lowered, #: Lowered
        :warnings #: Array[PatternChecks::warning]
      )

      # The checks of `check` and the program of `compile_tree` together, of a
      # pattern that the onepass compile takes; nil for another pattern.
      #
      #: (Array[Internal::flat_node_t] nodes, Array[Internal::flat_class_expr_t] exprs, u32 num_captures) -> Onepassed?
      def onepass(nodes, exprs, num_captures)
        bounds = Onepass.bounds(nodes, exprs)
        return nil unless bounds.kinds

        insn = [:match, 0, 0, 0] #: Lowering::insn
        item = [:literal, 0] #: Onepass::str_item
        parts = Onepass::Parts.new(
          Array.new(bounds.insns, insn),
          Array.new(bounds.strs, item),
          Array.new(bounds.sets, 0),
          Array.new(bounds.peeks) { Onepass::Peek.new(0, 0, false) },
          Array.new(bounds.warnings) { Onepass::Warning.new(0, 0, 0) },
          Array.new(bounds.frames) { Onepass::Frame.new(0, 0, 0, 0, 0, false, 0, 0) },
          Array.new(bounds.class_frames) { Onepass::ClassFrame.new(0, 0) }
        )
        walked = Onepass.walk(nodes, exprs, parts)
        onepassed(nodes, parts, walked, num_captures)
      rescue Onepass::Unsupported
        nil
      end

      #: (Array[Internal::flat_node_t] nodes, Onepass::Parts parts, Onepass::Walked walked, u32 num_captures) -> Onepassed
      def onepassed(nodes, parts, walked, num_captures)
        counts = walked.counts
        warnings = [] #: Array[PatternChecks::warning]
        counts.warnings.times do |k|
          warning = parts.warnings[k]
          warnings << [C::WARN_DUPLICATE_RANGE_IN_CHAR_CLASS, warning.span_offset, warning.span_length]
        end
        strs = Array.new(counts.strs) do |k|
          kind, index = parts.strs[k]
          kind == :literal ? nodes[index][:buf] : Internal.peek_table(parts.peeks[index].way_bytes, parts.peeks[index].exit_bytes)
        end
        prefilter = onepass_prefilter(strs, walked.facts)
        sets = Array.new(counts.sets) { Onepass.ranges_of(parts.sets[it]) }
        insns = parts.insns[0, counts.insns]
        memo = [[], [], false] #: Lowering::memoization
        fold_strs = [] #: Array[Array[u32]]
        folds = [] #: Array[IR::fold]
        group_lists = [] #: Array[Array[u32]]
        repeats = [] #: Array[IR::repetition]
        repeat_exits = [] #: Array[usize]
        lowered = Lowered.new(insns, counts.units, strs, fold_strs, folds, sets, group_lists, repeats, repeat_exits, 0, 0, 0,
                              num_captures, memo, false, prefilter, nil, false, nil, true, Onepass.places(insns, counts.insns))
        Onepassed.new(lowered, warnings)
      end

      # As `Prefilter.of_first_bytes` of the first bytes of the pattern, which
      # adds its table to `strs`; a literal of one byte is a string of the byte
      # alone, so that the search takes a program of only it as a literal.
      #
      #: (Array[String] strs, Onepass::Facts facts) -> Prefilter::fields
      def onepass_prefilter(strs, facts)
        return Prefilter.none if facts.nullable

        no_bound = Internal::PREFILTER_NO_BOUND
        bytes = facts.first & FirstBytes::ALL_BYTES
        if !facts.first.anybits?(FirstBytes::END_OF_STRING) && bytes.to_s(2).count('1') == 1
          byte = bytes.bit_length - 1
          str = 0 #: usize
          str += 1 while str < strs.size && !(strs[str].bytesize == 1 && strs[str].getbyte(0) == byte)
          if str == strs.size
            literal = [] #: Array[u8]
            literal << byte
            strs << literal.pack('C*')
          end
          return [Internal::PREFILTER_LITERAL, str, 0, 0, 0, 0, 0, 0, 0, no_bound, no_bound]
        end
        table = Prefilter.head_bits(facts.first)
        return Prefilter.none if table.nil?

        strs << table
        [Internal::PREFILTER_NONE, 0, 0, 0, 0, 0, Internal::PREFILTER_HEAD, strs.size - 1, 0, no_bound, no_bound]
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
