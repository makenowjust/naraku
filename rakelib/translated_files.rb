# frozen_string_literal: true

# The parts of the compiler that Kikyo translates to C.
module CompilerTranslation
  DIR = 'lib/naraku/compiler'

  # These files declare C modules and intrinsic functions without emitting C sources.
  DECLARATIONS = %w[lib/naraku/compiler/runtime.rb lib/naraku/compiler/intrinsics.rb].freeze

  # Each file comes after those whose classes it has in its instance variables.
  SOURCES = %w[
    lib/naraku/compiler/code_ranges.rb
    lib/naraku/compiler/case_folds.rb
    lib/naraku/compiler/names.rb
    lib/naraku/compiler/flat_nodes.rb
    lib/naraku/compiler/tree_reads.rb
    lib/naraku/compiler/char_sets.rb
    lib/naraku/compiler/class_set.rb
    lib/naraku/compiler/pass/tree/nullable.rb
    lib/naraku/compiler/pass/tree/call_graph.rb
    lib/naraku/compiler/pass/tree/inlined_calls.rb
    lib/naraku/compiler/pass/tree/recursion_at_same_position.rb
    lib/naraku/compiler/pass/tree/pattern_checks.rb
    lib/naraku/compiler/pass/tree/tree_rewrites.rb
    lib/naraku/compiler/char_set_table.rb
    lib/naraku/compiler/ir.rb
    lib/naraku/compiler/pass/build.rb
    lib/naraku/compiler/pass/ir/alphabet.rb
    lib/naraku/compiler/first_byte_sets.rb
    lib/naraku/compiler/pass/ir/first_bytes.rb
    lib/naraku/compiler/pass/ir/lengths.rb
    lib/naraku/compiler/pass/ir/automaton.rb
    lib/naraku/compiler/pass/ir/prefilter.rb
    lib/naraku/compiler/pass/ir/memo_locations.rb
    lib/naraku/compiler/bytecode.rb
    lib/naraku/compiler/pass/lower.rb
    lib/naraku/compiler/pass/tree/tree_facts.rb
    lib/naraku/compiler/pass/lower_tree.rb
    lib/naraku/compiler/pass/single_walk.rb
    lib/naraku/compiler/pipeline.rb
  ].freeze

  FILES = (DECLARATIONS + SOURCES).freeze

  HEADER = 'include/naraku/internal/compiler/generated.h'

  # The one source of the compiler in C that the build compiles: it includes
  # PARTS, which are not compiled alone.
  UNITY = 'src/compiler/compiler.c'

  def self.source(path) = "src/compiler/generated/#{path.delete_prefix("#{DIR}/").delete_suffix('.rb')}.c"

  PARTS = [*SOURCES.map { source(it) }, 'src/compiler/runtime.c'].sort.freeze
end
