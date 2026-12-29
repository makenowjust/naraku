# frozen_string_literal: true

# The extension installs the runtime under the Ruby compiler.
require_relative 'naraku/compiler'
require 'naraku/naraku'

require_relative 'naraku/members'
require_relative 'naraku/case_fold'
require_relative 'naraku/error'
require_relative 'naraku/limits'
require_relative 'naraku/scheme'
require_relative 'naraku/encoding'
require_relative 'naraku/node'
require_relative 'naraku/parse'
require_relative 'naraku/program'

require_relative 'naraku/compiler/runtime'
require_relative 'naraku/compiler/intrinsics'
require_relative 'naraku/compiler/code_ranges'
require_relative 'naraku/compiler/names'
require_relative 'naraku/compiler/case_folds'
require_relative 'naraku/compiler/char_set_table'
require_relative 'naraku/compiler/ir'
require_relative 'naraku/compiler/pass/ir/memo_locations'
require_relative 'naraku/compiler/flat_nodes'
require_relative 'naraku/compiler/tree_reads'
require_relative 'naraku/compiler/pass/tree/nullable'
require_relative 'naraku/compiler/pass/tree/call_graph'
require_relative 'naraku/compiler/pass/tree/recursion_at_same_position'
require_relative 'naraku/compiler/pass/tree/inlined_calls'
require_relative 'naraku/compiler/char_sets'
require_relative 'naraku/compiler/class_set'
require_relative 'naraku/compiler/pass/tree/pattern_checks'
require_relative 'naraku/compiler/first_byte_sets'
require_relative 'naraku/compiler/pass/ir/first_bytes'
require_relative 'naraku/compiler/pass/tree/tree_rewrites'
require_relative 'naraku/compiler/pass/ir/lengths'
require_relative 'naraku/compiler/pass/ir/prefilter'
require_relative 'naraku/compiler/pass/build'
require_relative 'naraku/compiler/pass/ir/alphabet'
require_relative 'naraku/compiler/pass/ir/automaton'
require_relative 'naraku/compiler/bytecode'
require_relative 'naraku/compiler/pass/lower'
require_relative 'naraku/compiler/pass/tree/tree_facts'
require_relative 'naraku/compiler/pass/lower_tree'
require_relative 'naraku/compiler/pass/single_walk'
require_relative 'naraku/compiler/pipeline'

require_relative 'naraku/regexp'

# Naraku, the regular expression engine.
# @defgroup parse Parsing
# @defgroup errors Errors
module Naraku
end
