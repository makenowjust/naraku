# frozen_string_literal: true

require_relative 'test_helper'

# The resolution of the names and the references, which `Naraku.parse` does
# after parsing.
class ResolveTest < Minitest::Test
  include NarakuLightParserCheck

  # What the parser reads of `pattern` (a `Naraku::ParseResult`).
  def parse(pattern, **) = Naraku.parse(pattern, Naraku::Encoding::UTF_8, **)

  def assert_resolve_error(pattern, message, offset:, length:)
    assert_light_parser_agrees(pattern)
    begin
      parse(pattern)
    rescue Naraku::ParseError => e
      expected_message =
        if length.positive?
          "#{message} (at span #{offset}...#{offset + length})"
        else
          "#{message} (at offset #{offset})"
        end
      assert_equal expected_message, e.message.lines.first.chomp
      assert_equal offset, e.offset
      assert_equal length, e.length
      return
    end

    assert false, "Expected Naraku::ParseError to be raised for #{pattern.inspect}"
  end

  # The message, the offset and the length of each warning.
  def places_of(warnings) = warnings.map { [it.message, it.offset, it.length] }

  def test_named_capture_are_renumbered_and_numbered_capture_becomes_group
    parsed = parse('(?<a>x)(y)(?<b>z)')
    result = parsed.tree

    assert_equal true, parsed.has_named_captures?
    assert_equal 2, parsed.num_capture_groups

    assert_equal :concat, result.type
    assert_equal 3, result.children.length

    first = result.children[0]
    assert_equal :capture, first.type
    assert_equal true, first.has_name?
    assert_equal 'a', first.name
    assert_equal 1, first.capture_num

    second = result.children[1]
    assert_equal :group, second.type
    assert_equal :literal, second.child.type
    assert_equal 'y', second.child.buf

    third = result.children[2]
    assert_equal :capture, third.type
    assert_equal true, third.has_name?
    assert_equal 'b', third.name
    assert_equal 2, third.capture_num
  end

  # A result is of a call: the tree of each is its own (the tree in C is
  # freed with its parser).
  def test_results_are_of_their_calls
    first = parse('a')
    second = parse('a')
    assert_equal :literal, first.tree.type
    assert_equal first, second
    refute_same first.tree, second.tree
  end

  def test_empty_pattern
    parsed = parse('')
    assert_equal Naraku::Node::Concat.new(span_offset: 0, span_length: 0, children: []), parsed.tree
    assert_equal 0, parsed.num_capture_groups
  end

  # The warnings found until an error are in the error.
  def test_warnings_until_an_error
    error = assert_raises(Naraku::ParseError) { parse('\o\k<a>') }
    assert_equal [['unknown escape sequence', 0, 2]], places_of(error.warnings)
  end

  def test_capture_information
    parsed = parse('(?<a>x)(?<b>y)(?<a>z)')
    assert_equal 3, parsed.num_capture_groups
    assert_equal true, parsed.has_named_captures?
    entries = parsed.capture_entries
    names = parsed.capture_names_map
    assert_equal [1, 3], entries[names['a']].capture_nums
    assert_equal [2], entries[names['b']].capture_nums
    # The span of the name as written in the first group of the name.
    assert_pattern { entries[names['a']] => Naraku::CaptureEntry[name: 'a', name_offset: 3, name_length: 1] }
    assert_pattern { entries[names['b']] => Naraku::CaptureEntry[name: 'b', name_offset: 10, name_length: 1] }
  end

  def test_capture_name_span_as_written
    parsed = parse(%q(x(?'a\u0062'y)(?<ab>z)))
    entry = parsed.capture_entries[parsed.capture_names_map['ab']]
    assert_equal Naraku::CaptureEntry.new(name: 'ab', name_offset: 4, name_length: 7, capture_nums: [1, 2]), entry
  end

  def test_numbered_captures_are_kept_when_no_named_capture_exists
    parsed = parse('(a)(b)')
    after = parsed.tree

    assert_equal false, parsed.has_named_captures?
    assert_equal 2, parsed.num_capture_groups
    # Without the names, an entry is of a group by its number.
    assert_equal([[nil, [1]], [nil, [2]]], parsed.capture_entries.map { [it.name, it.capture_nums] })
    assert_empty parsed.capture_names_map

    assert_equal :concat, after.type
    assert_equal :capture, after.children[0].type
    assert_equal 1, after.children[0].capture_num
    assert_equal :capture, after.children[1].type
    assert_equal 2, after.children[1].capture_num
  end

  def test_resolved_capture_nums_for_named_back_ref_and_conditional
    result = parse('(?:(?<foo>1)(?<foo>2)\k<foo>(?(<foo>)a|b)(?<foo>3)(?<foo>4))*').tree

    concat = result.child.child
    assert_equal [1, 2, 3, 4], concat.children[2].resolved_capture_nums
    assert_equal [1, 2, 3, 4], concat.children[3].resolved_capture_nums
  end

  def test_resolved_capture_nums_for_numeric_back_ref_and_conditional_without_named_capture
    result = parse('(a)(b)\2(?(1)x|y)').tree

    assert_equal [2], result.children[2].resolved_capture_nums
    assert_equal [1], result.children[3].resolved_capture_nums
  end

  def test_call_resolved_capture_num
    result = parse('(?<a>x)\g<a>\g<0>').tree

    assert_equal 1, result.children[1].resolved_capture_num
    assert_equal 0, result.children[2].resolved_capture_num
  end

  # All the groups of a name are the candidates of a reference, also the ones
  # defined after it, as MatchData resolves the name.
  def test_named_reference_candidates_include_groups_after_it
    assert_equal [], parse('(?:(?<foo>1)(?<foo>2)\k<foo>(?<foo>3)(?<foo>4))*').warnings

    children = parse('(?<n>a)\k<n>(?<n>b)(?(<n>)c)').tree.children
    assert_equal [1, 2], children[1].resolved_capture_nums
    assert_equal [1, 2], children[3].resolved_capture_nums
  end

  def test_named_forward_reference
    result = parse('\k<n>(?<n>a)').tree
    assert_equal [1], result.children[0].resolved_capture_nums

    result = parse('(?(<n>)a)(?<n>b)').tree
    assert_equal [1], result.children[0].resolved_capture_nums
  end

  # In a pattern with named groups, a reference is by a name; without them, a
  # name refers to no group.
  def test_reference_kind_mismatch_errors
    assert_resolve_error('(?<a>x)\1', 'group number in a pattern with named groups', offset: 7, length: 2)
    assert_resolve_error('(?<a>x)(?(1)a|b)', 'group number in a pattern with named groups', offset: 7, length: 9)
    assert_resolve_error('(?<a>x)\g<1>', 'group number in a pattern with named groups', offset: 7, length: 5)

    assert_resolve_error('(a)\k<a>', 'undefined group', offset: 3, length: 5)
    assert_resolve_error('(a)(?(<a>)x|y)', 'undefined group', offset: 3, length: 11)
    assert_resolve_error('(a)\g<a>', 'undefined group', offset: 3, length: 5)
  end

  def test_undefined_reference_errors
    assert_resolve_error('\k<a>(?<b>x)', 'undefined group', offset: 0, length: 5)
    assert_resolve_error('(?(<a>)x|y)(?<b>x)', 'undefined group', offset: 0, length: 11)
    assert_resolve_error('\g<a>(?<b>x)', 'undefined group', offset: 0, length: 5)
    assert_resolve_error('\g<a>(?<a>x)(?<a>y)', 'call of a name of more than one group', offset: 0, length: 5)
    assert_resolve_error('\g<a>(a)', 'undefined group', offset: 0, length: 5)
    assert_resolve_error('\g<2>(a)', 'undefined group', offset: 0, length: 5)
  end
end
