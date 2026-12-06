# frozen_string_literal: true

require_relative 'test_helper'

# The resolution of the names and the references, which `Parser#parse` does
# after parsing.
class ResolveTest < Minitest::Test
  include NarakuLightParserCheck

  def assert_resolve_error(pattern, message, offset:, length:)
    assert_light_parser_agrees(pattern)
    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, pattern)
    begin
      parser.parse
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

  def collect_warnings(pattern, encoding: Naraku::Encoding::UTF_8, **)
    parser = Naraku::Parser.new(encoding, pattern, **)
    parser.parse
    parser.warnings.map do |w|
      { warning: w[:warning], message: Naraku.warning_message(w[:warning]), offset: w[:offset], length: w[:length] }
    end
  end

  def test_named_capture_are_renumbered_and_numbered_capture_becomes_group
    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, '(?<a>x)(y)(?<b>z)')
    result = parser.parse

    assert_equal true, parser.has_named_captures
    assert_equal 2, parser.num_capture_groups

    assert_equal :concat, result[:type]
    assert_equal 3, result[:children].length

    first = result[:children][0]
    assert_equal :capture, first[:type]
    assert_equal true, first[:has_name]
    assert_equal 'a', first[:name]
    assert_equal 1, first[:capture_num]

    second = result[:children][1]
    assert_equal :group, second[:type]
    assert_equal :literal, second[:child][:type]
    assert_equal 'y', second[:child][:buf]

    third = result[:children][2]
    assert_equal :capture, third[:type]
    assert_equal true, third[:has_name]
    assert_equal 'b', third[:name]
    assert_equal 2, third[:capture_num]
  end

  # `#parse` resolves the tree, which is the Hashes; the C tree is freed.
  def test_parse_is_once
    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, 'a')
    assert_equal :literal, parser.parse[:type]
    assert_raises(RuntimeError) { parser.parse }
  end

  def test_empty_pattern
    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, '')
    assert_equal({ type: :concat, span_offset: 0, span_length: 0, children: [] }, parser.parse)
    assert_equal 0, parser.num_capture_groups
  end

  # The warnings found until an error are kept.
  def test_warnings_until_an_error
    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, '\o\k<a>')
    assert_raises(Naraku::ParseError) { parser.parse }
    warnings = parser.warnings.map { [Naraku.warning_message(it[:warning]), it[:offset], it[:length]] }
    assert_equal [['unknown escape sequence', 0, 2]], warnings
  end

  def test_capture_information
    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, '(?<a>x)(?<b>y)(?<a>z)')
    assert_equal [], parser.capture_entries
    parser.parse
    assert_equal 3, parser.num_capture_groups
    assert_equal true, parser.has_named_captures
    entries = parser.capture_entries
    names = parser.capture_names_map
    assert_equal [1, 3], entries[names['a']][:capture_nums]
    assert_equal [2], entries[names['b']][:capture_nums]
    # The span of the name as written in the first group of the name.
    assert_equal [3, 1], entries[names['a']].values_at(:name_offset, :name_length)
    assert_equal [10, 1], entries[names['b']].values_at(:name_offset, :name_length)
  end

  def test_capture_name_span_as_written
    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, %q(x(?'a\u0062'y)(?<ab>z)))
    parser.parse
    entry = parser.capture_entries[parser.capture_names_map['ab']]
    assert_equal [1, 2], entry[:capture_nums]
    assert_equal [4, 7], entry.values_at(:name_offset, :name_length)
  end

  def test_numbered_captures_are_kept_when_no_named_capture_exists
    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, '(a)(b)')
    after = parser.parse

    assert_equal false, parser.has_named_captures
    assert_equal 2, parser.num_capture_groups

    assert_equal :concat, after[:type]
    assert_equal :capture, after[:children][0][:type]
    assert_equal 1, after[:children][0][:capture_num]
    assert_equal :capture, after[:children][1][:type]
    assert_equal 2, after[:children][1][:capture_num]
  end

  def test_resolved_capture_nums_for_named_back_ref_and_conditional
    parser = Naraku::Parser.new(
      Naraku::Encoding::UTF_8,
      '(?:(?<foo>1)(?<foo>2)\k<foo>(?(<foo>)a|b)(?<foo>3)(?<foo>4))*'
    )
    result = parser.parse

    concat = result[:child][:child]
    assert_equal [1, 2, 3, 4], concat[:children][2][:resolved_capture_nums]
    assert_equal [1, 2, 3, 4], concat[:children][3][:resolved_capture_nums]
  end

  def test_resolved_capture_nums_for_numeric_back_ref_and_conditional_without_named_capture
    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, '(a)(b)\2(?(1)x|y)')
    result = parser.parse

    assert_equal [2], result[:children][2][:resolved_capture_nums]
    assert_equal [1], result[:children][3][:resolved_capture_nums]
  end

  def test_call_resolved_capture_num
    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, '(?<a>x)\g<a>\g<0>')
    result = parser.parse

    assert_equal 1, result[:children][1][:resolved_capture_num]
    assert_equal 0, result[:children][2][:resolved_capture_num]
  end

  # All the groups of a name are the candidates of a reference, also the ones
  # defined after it, as MatchData resolves the name.
  def test_named_reference_candidates_include_groups_after_it
    assert_equal [], collect_warnings('(?:(?<foo>1)(?<foo>2)\k<foo>(?<foo>3)(?<foo>4))*')

    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, '(?<n>a)\k<n>(?<n>b)(?(<n>)c)')
    children = parser.parse[:children]
    assert_equal [1, 2], children[1][:resolved_capture_nums]
    assert_equal [1, 2], children[3][:resolved_capture_nums]
  end

  def test_named_forward_reference
    result = Naraku::Parser.new(Naraku::Encoding::UTF_8, '\k<n>(?<n>a)').parse
    assert_equal [1], result[:children][0][:resolved_capture_nums]

    result = Naraku::Parser.new(Naraku::Encoding::UTF_8, '(?(<n>)a)(?<n>b)').parse
    assert_equal [1], result[:children][0][:resolved_capture_nums]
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
