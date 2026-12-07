# frozen_string_literal: true

# The parts of the compiler (lib/naraku/compiler) translated from Ruby to C by
# Kikyo (kikyo/README.md), which translates the files it is given: the rules of
# their C (rakelib/generate.rake) give it these files, and the tests that
# compare the C with the Ruby check them.
module CompilerTranslation
  # The directory of the translated files.
  DIR = 'lib/naraku/compiler'

  # The translated files, each after those whose classes it has in its
  # instance variables (kikyo/README.md): the data and the tools that the
  # passes share in DIR, the passes in DIR/pass (those that read the tree in
  # tree/, the build of the IR of the tree, those that read the IR in ir/, and
  # the lowering of the IR), and the flow of the compiler that calls them.
  FILES = %w[
    lib/naraku/compiler/code_ranges.rb
    lib/naraku/compiler/case_folds.rb
    lib/naraku/compiler/names.rb
    lib/naraku/compiler/tree.rb
    lib/naraku/compiler/char_sets.rb
    lib/naraku/compiler/class_set.rb
    lib/naraku/compiler/pass/tree/nullable.rb
    lib/naraku/compiler/pass/tree/inlined_calls.rb
    lib/naraku/compiler/pass/tree/recursion_at_same_position.rb
    lib/naraku/compiler/pass/tree/tree_rewrites.rb
    lib/naraku/compiler/ir.rb
    lib/naraku/compiler/pass/build.rb
    lib/naraku/compiler/pass/ir/alphabet.rb
    lib/naraku/compiler/pass/ir/first_bytes.rb
    lib/naraku/compiler/pass/ir/lengths.rb
    lib/naraku/compiler/pass/ir/automaton.rb
    lib/naraku/compiler/pass/ir/prefilter.rb
    lib/naraku/compiler/pass/ir/memo_locations.rb
    lib/naraku/compiler/pass/lower.rb
    lib/naraku/compiler/pipeline.rb
  ].freeze

  # The header of their C.
  HEADER = 'include/naraku/internal/compiler.h'

  # The source of the C of the translated file `path`, in src/compiler/generated
  # at the path of the file in DIR (`pass/build.rb` is
  # src/compiler/generated/pass/build.c).
  def self.source(path) = "src/compiler/generated/#{path.delete_prefix("#{DIR}/").delete_suffix('.rb')}.c"
end
