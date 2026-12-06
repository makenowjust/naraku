# frozen_string_literal: true

# The parts of the compiler (lib/naraku/compiler) translated from Ruby to C by
# Kikyo (kikyo/README.md), which translates the files it is given: the rules of
# their C (rakelib/generate.rake) give it these files, and the tests that
# compare the C with the Ruby check them.
module CompilerTranslation
  # The translated files, each after those whose classes it has in its
  # instance variables (kikyo/README.md).
  FILES = %w[
    lib/naraku/compiler/code_ranges.rb
    lib/naraku/compiler/case_folds.rb
    lib/naraku/compiler/names.rb
    lib/naraku/compiler/tree.rb
    lib/naraku/compiler/char_sets.rb
    lib/naraku/compiler/class_set.rb
    lib/naraku/compiler/nullable.rb
    lib/naraku/compiler/inlined_calls.rb
    lib/naraku/compiler/recursion_at_same_position.rb
    lib/naraku/compiler/tree_rewrites.rb
    lib/naraku/compiler/ir.rb
    lib/naraku/compiler/builder.rb
    lib/naraku/compiler/alphabet.rb
    lib/naraku/compiler/first_bytes.rb
    lib/naraku/compiler/lengths.rb
    lib/naraku/compiler/automaton.rb
    lib/naraku/compiler/prefilter.rb
    lib/naraku/compiler/memo_locations.rb
    lib/naraku/compiler/lowering.rb
    lib/naraku/compiler/pipeline.rb
  ].freeze

  # The header of their C; the source of each is in src/compiler/generated.
  HEADER = 'include/naraku/internal/compiler.h'
end
