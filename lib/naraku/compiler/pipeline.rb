# frozen_string_literal: true

module Naraku
  class Compiler
    # The flow of the compiler, from the tree of the compiler (`Tree`) of a
    # pattern to its program lowered for an encoding, a stage after another:
    #
    # 1. the IR of the tree (`build`: the passes that read the tree, and the
    #    build of the IR by `Builder`);
    # 2. the instructions of the virtual machine of the IR, with the parts
    #    of the program and its memo locations (`lower`, by `Lowering`);
    # 3. the checks of the execution settings written at the head of the
    #    pattern that the compiler reads (`check_execution_settings`).
    #
    # The tree is made of the tree of the parser before it (`Tree.of` of its
    # Hashes in Ruby, `ink_tree_of` of the tree of the parser of C), and the
    # program of the parts lowered after it (`Naraku::Program.new` in Ruby,
    # `ink_program_of` in C; see `Naraku::Compiler`). It is translated to C
    # (kikyo/README.md), so that the order of the stages is written once.
    module Pipeline # :nodoc:
      # @rbs!
      #   # The program lowered: the Lowering, with the parts of the program,
      #   # and the memo locations of the program (`Lowering#memoization`).
      #   %a{fields: lowering memo}
      #   type lowered = [Lowering, Lowering::memoization]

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

      module_function

      # The program of the tree `tree` of a pattern of `num_captures` groups
      # for `enc`, lowered with `settings`. An error of the pattern is a
      # `PatternError`.
      #
      #: (Tree tree, Encoding enc, u32 num_captures, Settings settings) -> lowered
      def compile(tree, enc, num_captures, settings)
        ir = build(tree, enc, num_captures, settings.optimize)
        lowering = lower(ir, enc, settings)
        memo = lowering.memoization
        check_execution_settings(lowering, memo, settings)
        [lowering, memo]
      end

      # The IR of the tree `tree` of a pattern of `num_captures` groups for
      # `enc`, with the optimizations if `optimize`: the passes that read the
      # tree (pass/tree), and then the build of the IR (pass/build.rb), which
      # reads their results. The build raises the error of the recursion at
      # the same position that its pass finds, after its check of `\K` in the
      # lookarounds (see `Builder#build_pattern`).
      #
      #: (Tree tree, Encoding enc, u32 num_captures, bool optimize) -> IR
      def build(tree, enc, num_captures, optimize)
        names = Names.new(enc)
        folds = CaseFolds.new(enc)
        char_sets = CharSets.new(enc, names, folds)
        nullable = Nullable.new(tree)
        recursion = RecursionAtSamePosition.new(tree, nullable).find
        inlined = Array.new(tree.nodes.size, false)
        inlined = InlinedCalls.new(tree).find if optimize
        rewrites = TreeRewrites.new(tree, enc, char_sets, nullable)
        builder = Builder.new(tree, enc, optimize, names, folds, char_sets, nullable, rewrites, inlined)
        builder.build_pattern(num_captures, recursion)
      end

      # The IR `ir` lowered for `enc` with `settings`: the Lowering, with the
      # parts of the program. The lowering adds strings and sets to the IR.
      #
      #: (IR ir, Encoding enc, Settings settings) -> Lowering
      def lower(ir, enc, settings)
        lowering = Lowering.new(ir, settings.max_linear_memo_keys_per_char, settings.max_nfa_size, settings.optimize)
        lowering.lower_program(enc)
        lowering
      end

      # Raises an error of the pattern for an execution setting written at
      # its head that the program does not meet: `(**no_backtrack)` without
      # an NFA (`NFA_SIZE_LIMIT_EXCEEDED` if the NFA would be larger than its
      # limit, `BACKTRACKING_REQUIRED` for a construction that needs
      # backtracking), and `(**must_be_memoizable)` on a program not memoized
      # so that `linear_time?` is true (`NOT_MEMOIZABLE`). The span is the
      # whole pattern.
      #
      #: (Lowering lowering, Lowering::memoization memo, Settings settings) -> void
      def check_execution_settings(lowering, memo, settings)
        if settings.no_backtrack && !lowering.nfa?
          code = lowering.nfa_too_large? ? ErrorCode::NFA_SIZE_LIMIT_EXCEEDED : ErrorCode::BACKTRACKING_REQUIRED
          raise PatternError.new(code, 0, settings.pattern_length)
        end
        _, _, linear = memo
        raise PatternError.new(ErrorCode::NOT_MEMOIZABLE, 0, settings.pattern_length) if settings.must_be_memoizable && !linear
      end
    end
  end
end
