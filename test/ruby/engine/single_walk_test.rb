# frozen_string_literal: true

require_relative '../test_helper'

class EngineSingleWalkTest < Minitest::Test
  ENC = Naraku::Encoding::UTF_8

  REFUSED = [
    '(?i)a', '\bx', '\Bx', '\Gx', '(?=a)b', '(?<!a)b', 'a{2,5}', 'a{2}', 'a{0}', 'a++', 'a?+', '\p{Greek}', '[[:alpha:]]',
    '[\p{L}a]', '[é]', '[a-é]', '(?u)\w'
  ].freeze

  # The walk refuses the last, whose loop has a body that may be empty.
  TAKEN = ['abc', '\A(?:[a-z]+|\d)*x?\z', 'a{0,1}b{1}', '[^\da-f]', '\w+', '(?:a?c?)*b'].freeze

  def bounds(source)
    result = Naraku.parse(source.b, ENC)
    nodes = Naraku::Internal::Compiler.parse_result_flat_nodes(result.c_result)
    exprs = Naraku::Internal::Compiler.parse_result_flat_class_exprs(result.c_result)
    Naraku::Compiler::SingleWalk.bounds(nodes, exprs)
  end

  def test_bounds_refuse_the_nodes_before_the_walk
    REFUSED.each { refute bounds(it).kinds, it }
    TAKEN.each { assert bounds(it).kinds, it }
  end
end
