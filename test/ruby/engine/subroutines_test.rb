# frozen_string_literal: true

require_relative '../test_helper'

module EngineSubroutinesTest
  include NarakuImplementations

  ENC = Naraku::Encoding::UTF_8

  def self.recursion_nested(n) = "#{(0...n).map { "(?<r#{it}>a\\g<r#{it}>?" }.join}#{')' * n}"

  def test_program_of_recursive_groups_one_in_another
    [true, false].each do |optimize|
      source = EngineSubroutinesTest.recursion_nested(200).b
      insns = lower_tree(source, Naraku.parse(source, ENC), ENC, optimize:)[0].size / 4
      assert_operator insns, :<=, 25 * 200, "optimize: #{optimize}"
    end
  end

  def test_reference_with_a_level_in_a_subroutine
    padding = '(?:)' * Naraku::Compiler::FlatNodes::MAX_NESTED_GROUP_NODES
    ['\A(?<a>(?<b>x\g<b>?y)\k<b+0>\g<a>?)', "\\A(?<a>(?<b>#{padding}x\\g<b>?y)\\k<b+0>\\g<a>?)"].each do |source|
      [true, false].each do |optimize|
        match = new_regexp(source.b, ENC, optimize:).search('xyxyxyxy'.b, ENC)
        assert_equal [[0, 8], [nil, [0, 8], [4, 6]]], [match.range, match.captures], "#{source} (optimize: #{optimize})"
      end
    end
  end
end

NarakuImplementations.test_classes(EngineSubroutinesTest)

class EngineSubroutineBuildTest < Minitest::Test
  ENC = Naraku::Encoding::UTF_8
  IR = Naraku::Compiler::IR
  MAX_NODES = Naraku::Compiler::FlatNodes::MAX_NESTED_GROUP_NODES

  # `c` has 6 nodes: the group, its concatenation, `c`, the repetition, the
  # call and `d`.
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

  def test_subroutine_reads_groups_in_place_with_a_level
    padding = '(?:)' * MAX_NODES
    ir = build("\\A(?<a>(?<b>#{padding}x\\g<b>?y)\\k<b+0>\\g<a>?)", true)
    assert_includes called_and_captured(ir, 1)[1], 2
  end

  def test_ir_of_recursive_groups_one_in_another
    [100, 200].each do |n|
      ir = build(EngineSubroutinesTest.recursion_nested(n), true)
      size = ir.blocks.sum { it.ops.size + 1 }
      assert_operator size, :<=, 20 * n, "n: #{n}"
    end
  end

  def test_inlined_calls
    {
      '(?<a>x)\\g<a>(?<b>y\\g<b>?)\\g<b>' => [true, false, true],
      '(?<a>x\\g<b>?)(?<b>y\\g<a>)\\g<a>' => [false, false, true],
      '(?<a>(?<c>z\\g<a>?)\\g<c>)' => [false, false],
      '(?<a>(?<c>z)\\g<c>)\\g<a>' => [true, true],
      'a\\g<0>?' => [false],
    }.each { |source, expected| assert_equal expected, inlined_calls(source), source }
  end

  # The expansion doubles for each group, and adds more than `MAX_ADDED_NODES` from 12 groups.
  def test_inlined_calls_up_to_the_added_nodes
    [[11, true], [12, false]].each do |n, expected|
      source = (1..n).reduce(+'(?<g0>x)') { |s, i| s << "(?<g#{i}>\\g<g#{i - 1}>\\g<g#{i - 1}>)" }
      assert_equal [expected], inlined_calls(source).uniq, "n: #{n}"
    end
  end

  def test_nullable_groups_through_calls_and_references
    {
      '(?<a>\\g<b>)(?<b>\\g<c>)(?<c>(?:\\g<d>|y)z?)(?<d>)' => [true, true, true, true],
      '(?<a>\\g<b>x)(?<b>\\g<a>?)' => [false, true],
      '(?<a>x)(?<a>)(?<b>\\k<a>)' => [false, true, true],
      '(?<a>(?(<b>)x|\\g<b>))(?<b>)' => [true, true],
      '(?<a>\\g<a>)' => [false],
    }.each do |source, expected|
      nodes = flat_nodes(source)
      groups = Naraku::Compiler::FlatNodes.groups_of(nodes)
      nullable = Naraku::Compiler::Nullable.new(nodes, groups)
      assert_equal expected, groups.drop(1).map { nullable.nullable?(it) }, source
    end
  end

  private

  def flat_nodes(source) = Naraku::Internal::Compiler.parse_result_flat_nodes(Naraku.parse(source.b, ENC).c_result)

  def inlined_calls(source)
    nodes = flat_nodes(source)
    inlined = Naraku::Compiler::InlinedCalls.new(nodes, Naraku::Compiler::FlatNodes.groups_of(nodes)).find
    nodes.each_index.select { nodes[it][:type] == Naraku::C::NODE_TYPE_CALL }.map { inlined[it] }
  end

  def build(source, optimize)
    Naraku::Compiler.new(source.b, Naraku.parse(source.b, ENC), ENC, NARAKU_ENCODING_CACHE, optimize:).build
  end

  def subroutine_entries(ir)
    ir.regions.each_with_object({}) do |region, entries|
      kind = region.kind
      entries[kind.group] = region.entry if kind.is_a?(IR::SubroutineRegion) && !kind.backward
    end
  end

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

  def subroutine_of(ir, region)
    while region
      kind = ir.regions[region].kind
      return kind.group if kind.is_a?(IR::SubroutineRegion)

      region = ir.regions[region].parent
    end
    nil
  end
end
