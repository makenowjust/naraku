# frozen_string_literal: true

require_relative '../test_helper'

# The subroutines of the calls not expanded: a subroutine reads a group in it
# that such a call calls, if it has more than `MAX_NESTED_GROUP_NODES` nodes,
# by a call of the subroutine of that group (see `Builder#build_call`), so
# that the program grows with the pattern; but not in a pattern that reads
# the groups at a level.
module EngineSubroutinesTest
  include NarakuImplementations

  ENC = Naraku::Encoding::UTF_8

  # Recursive groups one in another: `(?<r0>a\g<r0>?(?<r1>a\g<r1>?...))`.
  def self.recursion_nested(n) = "#{(0...n).map { "(?<r#{it}>a\\g<r#{it}>?" }.join}#{')' * n}"

  # The instructions of the program of `recursion_nested` grow with the
  # pattern (each subroutine would otherwise read all the groups in it, and
  # the program would grow as the square of their number).
  def test_program_of_recursive_groups_one_in_another
    [true, false].each do |optimize|
      parser = Naraku::Parser.new(ENC, EngineSubroutinesTest.recursion_nested(200).b)
      insns = lower_tree(parser, parser.parse, ENC, optimize:)[0].size / 4
      assert_operator insns, :<=, 25 * 200, "optimize: #{optimize}"
    end
  end

  # A back reference with a level reads the group at the depth of the calls
  # of the level from the current one: in `\A(?<a>(?<b>x\g<b>?y)\k<b+0>\g<a>?)`
  # on "xyxyxyxy", the call of `a` at 4 reads `b` at its depth, which
  # `\k<b+0>` reads there, and matches to the end. A call of the subroutine
  # of `b` would set it one depth deeper, and the match would end at 4.
  def test_reference_with_a_level_in_a_subroutine
    padding = '(?:)' * Naraku::Compiler::Builder::MAX_NESTED_GROUP_NODES
    ['\A(?<a>(?<b>x\g<b>?y)\k<b+0>\g<a>?)', "\\A(?<a>(?<b>#{padding}x\\g<b>?y)\\k<b+0>\\g<a>?)"].each do |source|
      [true, false].each do |optimize|
        match = new_regexp(source.b, ENC, optimize:).search('xyxyxyxy'.b, ENC)
        assert_equal [[0, 8], [nil, [0, 8], [4, 6]]], [match.range, match.captures], "#{source} (optimize: #{optimize})"
      end
    end
  end
end

NarakuImplementations.test_classes(EngineSubroutinesTest)

# The IR of the subroutines by the Builder in Ruby (which the tests of Kikyo
# compare with the C).
class EngineSubroutineBuildTest < Minitest::Test
  ENC = Naraku::Encoding::UTF_8
  IR = Naraku::Compiler::IR
  MAX_NODES = Naraku::Compiler::Builder::MAX_NESTED_GROUP_NODES

  # The subroutine of `a` calls that of the larger group `b` in it, and does
  # not read `b` in place; it reads a group of at most `MAX_NODES` nodes in
  # place (`c`, of 6 nodes: the group, its concatenation, `c`, the
  # repetition, the call and `d`).
  def test_subroutine_calls_that_of_a_larger_group_in_it
    padding = '(?:)' * MAX_NODES
    [true, false].each do |optimize|
      ir = build("\\A(?<a>a(?<b>#{padding}b\\g<b>?c)(?<c>c\\g<c>?d)\\g<a>?d)", optimize)
      calls, captures = called_and_captured(ir, 1)
      assert_includes calls, subroutine_entries(ir).fetch(2), "optimize: #{optimize}"
      refute_includes captures, 2, "optimize: #{optimize}"
      assert_includes captures, 3, "optimize: #{optimize}"
    end
  end

  # In a pattern that reads the groups at a level, the subroutine of `a`
  # reads `b` in place.
  def test_subroutine_reads_groups_in_place_with_a_level
    padding = '(?:)' * MAX_NODES
    ir = build("\\A(?<a>(?<b>#{padding}x\\g<b>?y)\\k<b+0>\\g<a>?)", true)
    assert_includes called_and_captured(ir, 1)[1], 2
  end

  # The IR of `recursion_nested` grows with the pattern.
  def test_ir_of_recursive_groups_one_in_another
    [100, 200].each do |n|
      ir = build(EngineSubroutinesTest.recursion_nested(n), true)
      size = ir.blocks.sum { it.ops.size + 1 }
      assert_operator size, :<=, 20 * n, "n: #{n}"
    end
  end

  private

  def build(source, optimize)
    parser = Naraku::Parser.new(ENC, source.b)
    Naraku::Compiler.new(parser, ENC, optimize:).build(parser.parse)
  end

  # The entries of the subroutines (forward) by their groups.
  def subroutine_entries(ir)
    ir.regions.each_with_object({}) do |region, entries|
      kind = region.kind
      entries[kind.group] = region.entry if kind.is_a?(IR::SubroutineRegion) && !kind.backward
    end
  end

  # The blocks that the calls in the subroutine of the group `num` call, and
  # the groups that it captures.
  def called_and_captured(ir, num)
    calls = []
    captures = []
    ir.blocks.each do |block|
      next unless subroutine_of(ir, block.region) == num

      calls << block.term.target if block.term.is_a?(IR::Call)
      block.ops.each { captures << it.group if it.is_a?(IR::CaptureBegin) }
    end
    [calls, captures]
  end

  # The group of the subroutine that the region is in, or nil.
  def subroutine_of(ir, region)
    while region
      kind = ir.regions[region].kind
      return kind.group if kind.is_a?(IR::SubroutineRegion)

      region = ir.regions[region].parent
    end
    nil
  end
end
