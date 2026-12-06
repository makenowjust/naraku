# frozen_string_literal: true

require_relative 'test_helper'

class ParserTest < Minitest::Test
  include NarakuLightParserCheck

  # Parses `pattern`, with the names and the references in it resolved.
  # Also checks that the light parser decides the same.
  def parse(pattern, encoding: Naraku::Encoding::UTF_8, **)
    result = Naraku::Parser.new(encoding, pattern, **).parse
    assert_span_consistency(pattern, result)
    assert_light_parser_agrees(pattern, encoding:, **)
    result
  end

  # An error of parsing, or of resolving the names and the references.
  def assert_parse_error(pattern, message, offset:, length:, encoding: Naraku::Encoding::UTF_8, **)
    assert_light_parser_agrees(pattern, encoding:, **)
    parser = Naraku::Parser.new(encoding, pattern, **)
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

  def collect_parse_warnings(pattern, encoding: Naraku::Encoding::UTF_8, **)
    parser = Naraku::Parser.new(encoding, pattern, **)
    result = parser.parse
    assert_span_consistency(pattern, result)
    assert_light_parser_agrees(pattern, encoding:, **)
    parser.warnings.map do |w|
      { warning: w[:warning], message: Naraku.warning_message(w[:warning]), offset: w[:offset], length: w[:length] }
    end
  end

  def assert_span_consistency(pattern, root)
    pattern_len = pattern.bytesize
    assert_node_span(root, pattern_len, 0, pattern_len)
  end

  def assert_span_fields(obj, kind, pattern_len, parent_offset, parent_end)
    assert obj.key?(:span_offset), "#{kind} is missing span_offset"
    assert obj.key?(:span_length), "#{kind} is missing span_length"
    offset = obj[:span_offset]
    length = obj[:span_length]
    assert offset.is_a?(Integer), "#{kind} span_offset must be an Integer"
    assert length.is_a?(Integer), "#{kind} span_length must be an Integer"
    assert offset >= 0, "#{kind} span_offset must be non-negative"
    assert length >= 0, "#{kind} span_length must be non-negative"

    span_end = offset + length
    assert span_end <= pattern_len, "#{kind} span must be within pattern length"
    assert offset >= parent_offset, "#{kind} span_offset must be inside parent span"
    assert span_end <= parent_end, "#{kind} span_end must be inside parent span"

    [offset, span_end]
  end

  def assert_node_span(node, pattern_len, parent_offset, parent_end)
    kind = "node(#{node[:type]})"
    offset, span_end = assert_span_fields(node, kind, pattern_len, parent_offset, parent_end)

    case node[:type]
    when :char_class
      assert_class_expr_span(node[:expr], pattern_len, offset, span_end)
    when :assertion, :quantifier, :capture, :group, :atomic, :absence
      assert_node_span(node[:child], pattern_len, offset, span_end) if node[:child]
    when :conditional
      assert_node_span(node[:yes_child], pattern_len, offset, span_end)
      assert_node_span(node[:no_child], pattern_len, offset, span_end) if node[:no_child]
    when :concat, :alt
      node[:children].each do |child|
        assert_node_span(child, pattern_len, offset, span_end)
      end
    end
  end

  def assert_class_expr_span(expr, pattern_len, parent_offset, parent_end)
    offset, span_end = assert_span_fields(expr, "class_expr(#{expr[:type]})", pattern_len, parent_offset, parent_end)
    children = expr[:children] || [expr[:child]].compact
    children.each { assert_class_expr_span(it, pattern_len, offset, span_end) }
  end

  # The expression of a character class in short: a character for a code,
  # `[:range, 'a', 'z']` (an end of `\N{...}` by its name),
  # `[:char_type, :digit, true]` and the like for the other leaves (with
  # `is_positive`; `\p{...}` and `\N{...}` by their names), and
  # `[:union, ...]` for the inner nodes.
  def class_sexp(expr)
    expr = expr[:expr] if expr[:type] == :char_class
    case expr[:type]
    when :code then expr[:code].chr(Encoding::UTF_8)
    when :range
      [:range, expr[:begin_name] || expr[:begin_code].chr(Encoding::UTF_8),
       expr[:end_name] || expr[:end_code].chr(Encoding::UTF_8)]
    when :char_type then [:char_type, expr[:char_type], expr[:is_positive]]
    when :posix_class then [:posix_class, expr[:posix_class], expr[:is_positive]]
    when :char_prop then [:char_prop, expr[:name], expr[:is_positive]]
    when :char_name then [:char_name, expr[:name]]
    when :complement then [:complement, class_sexp(expr[:child])]
    else [expr[:type], *expr[:children].map { class_sexp(it) }]
    end
  end

  # ========================================================================
  #
  # Empty pattern:
  #
  # ========================================================================

  def test_empty_pattern
    result = parse('')
    assert_equal :concat, result[:type]
    assert_equal [], result[:children]
  end

  def test_parser_default_limit_constants
    assert_equal 100_000, Naraku::Parser::DEFAULT_MAX_INTERVAL_BOUND
    assert_equal 1_000, Naraku::Parser::DEFAULT_MAX_PARSE_DEPTH
    assert_equal 1 << 20, Naraku::Parser::DEFAULT_MAX_NFA_SIZE
  end

  # ========================================================================
  #
  # Literals:
  #
  # ========================================================================

  def test_single_literal
    result = parse('a')
    assert_equal :literal, result[:type]
    assert_equal 'a', result[:buf]
  end

  def test_multi_char_literal
    result = parse('abc')
    assert_equal :literal, result[:type]
    assert_equal 'abc', result[:buf]
  end

  def test_escaped_special_char_as_literal
    result = parse('\*')
    assert_equal :literal, result[:type]
    assert_equal '*', result[:buf]
  end

  def test_escaped_plus_as_literal
    result = parse('\+')
    assert_equal :literal, result[:type]
    assert_equal '+', result[:buf]
  end

  def test_escaped_question_as_literal
    result = parse('\?')
    assert_equal :literal, result[:type]
    assert_equal '?', result[:buf]
  end

  def test_escaped_dot_as_literal
    result = parse('\.')
    assert_equal :literal, result[:type]
    assert_equal '.', result[:buf]
  end

  def test_escaped_pipe_as_literal
    result = parse('\|')
    assert_equal :literal, result[:type]
    assert_equal '|', result[:buf]
  end

  def test_escaped_caret_as_literal
    result = parse('\^')
    assert_equal :literal, result[:type]
    assert_equal '^', result[:buf]
  end

  def test_escaped_dollar_as_literal
    result = parse('\$')
    assert_equal :literal, result[:type]
    assert_equal '$', result[:buf]
  end

  def test_escaped_backslash_as_literal
    result = parse('\\\\')
    assert_equal :literal, result[:type]
    assert_equal '\\', result[:buf]
  end

  def test_escaped_brace_as_literal
    result = parse('\{')
    assert_equal :literal, result[:type]
    assert_equal '{', result[:buf]
  end

  def test_multibyte_literal
    result = parse('あ')
    assert_equal :literal, result[:type]
    assert_equal 'あ', result[:buf]
  end

  def test_adjacent_literals_with_multibyte
    result = parse('aあb')
    assert_equal :literal, result[:type]
    assert_equal 'aあb', result[:buf]
  end

  def test_node_span_for_literal
    result = parse('abc')
    assert_equal 0, result[:span_offset]
    assert_equal 3, result[:span_length]
  end

  # ========================================================================
  #
  # Dot:
  #
  # ========================================================================

  def test_dot
    result = parse('.')
    assert_equal :dot, result[:type]
    assert_equal false, result[:allows_newline]
  end

  def test_dot_allows_newline
    result = parse('.', dot_allows_newline: true)
    assert_equal :dot, result[:type]
    assert_equal true, result[:allows_newline]
  end

  # ========================================================================
  #
  # Assertions:
  #
  # ========================================================================

  def test_assertion_begin_of_line
    result = parse('^')
    assert_equal :assertion, result[:type]
    assert_equal :begin_of_line, result[:assertion_type]
    assert_nil result[:child]
  end

  def test_assertion_end_of_line
    result = parse('$')
    assert_equal :assertion, result[:type]
    assert_equal :end_of_line, result[:assertion_type]
    assert_nil result[:child]
  end

  def test_assertion_word_boundary
    result = parse('\b')
    assert_equal :assertion, result[:type]
    assert_equal :word_boundary, result[:assertion_type]
  end

  def test_assertion_non_word_boundary
    result = parse('\B')
    assert_equal :assertion, result[:type]
    assert_equal :non_word_boundary, result[:assertion_type]
  end

  def test_assertion_ascii_word_boundary
    result = parse('\b', posix_char_class_is_ascii_only: true)
    assert_equal :assertion, result[:type]
    assert_equal :word_boundary, result[:assertion_type]
    assert_equal true, result[:is_ascii_only]
    assert_equal false, parse('\b')[:is_ascii_only]
    assert_equal true, parse('(?a)\b')[:child][:is_ascii_only]
  end

  def test_assertion_non_ascii_word_boundary
    result = parse('\B', posix_char_class_is_ascii_only: true)
    assert_equal :assertion, result[:type]
    assert_equal :non_word_boundary, result[:assertion_type]
    assert_equal true, result[:is_ascii_only]
  end

  # `\y` and `\Y` are the boundaries of the grapheme clusters under
  # `(*grapheme_cluster_boundaries)`, and unknown escapes otherwise.
  def test_assertion_grapheme_boundary
    result = parse('(*grapheme_cluster_boundaries)\\y')
    assert_equal :assertion, result[:type]
    assert_equal :grapheme_boundary, result[:assertion_type]

    result = parse('\\Y', grapheme_cluster_boundaries: true)
    assert_equal :assertion, result[:type]
    assert_equal :non_grapheme_boundary, result[:assertion_type]

    # Not unknown escapes under the switch, also under `(*strict_escapes)`.
    assert_equal [], collect_parse_warnings('(*grapheme_cluster_boundaries)\\y\\Y')
    assert_equal :grapheme_boundary, parse('(*grapheme_cluster_boundaries)(*strict_escapes)\\y')[:assertion_type]

    # In a character class, `\y` is still an unknown escape.
    assert_equal 'y', class_sexp(parse('(*grapheme_cluster_boundaries)[\\y]'))
  end

  def test_grapheme_boundary_escapes_are_unknown_escapes_by_default
    assert_equal 'y', parse('\\y')[:buf]
    assert_equal 'Y', parse('\\Y')[:buf]
    assert_equal 'y', parse('(*grapheme_cluster_boundaries=off)\\y', grapheme_cluster_boundaries: true)[:buf]
    # The switch lasts until the end of its group.
    assert_equal :literal, parse('(?:(*grapheme_cluster_boundaries)a)\\y')[:children].last[:type]
  end

  def test_assertion_begin_of_string
    result = parse('\A')
    assert_equal :assertion, result[:type]
    assert_equal :begin_of_string, result[:assertion_type]
  end

  def test_assertion_end_of_string_strict
    result = parse('\z')
    assert_equal :assertion, result[:type]
    assert_equal :end_of_string_strict, result[:assertion_type]
  end

  def test_assertion_end_of_string_loose
    result = parse('\Z')
    assert_equal :assertion, result[:type]
    assert_equal :end_of_string_loose, result[:assertion_type]
  end

  def test_assertion_begin_of_matching
    result = parse('\G')
    assert_equal :assertion, result[:type]
    assert_equal :begin_of_matching, result[:assertion_type]
  end

  # ========================================================================
  #
  # Character types:
  #
  # ========================================================================

  def test_char_type_digit
    result = parse('\d')
    assert_equal :char_type, result[:type]
    assert_equal :digit, result[:char_type]
    assert_equal true, result[:is_positive]
  end

  def test_char_type_non_digit
    result = parse('\D')
    assert_equal :char_type, result[:type]
    assert_equal :digit, result[:char_type]
    assert_equal false, result[:is_positive]
  end

  def test_char_type_word
    result = parse('\w')
    assert_equal :char_type, result[:type]
    assert_equal :word, result[:char_type]
    assert_equal true, result[:is_positive]
  end

  def test_char_type_non_word
    result = parse('\W')
    assert_equal :char_type, result[:type]
    assert_equal :word, result[:char_type]
    assert_equal false, result[:is_positive]
  end

  def test_char_type_space
    result = parse('\s')
    assert_equal :char_type, result[:type]
    assert_equal :space, result[:char_type]
    assert_equal true, result[:is_positive]
  end

  def test_char_type_non_space
    result = parse('\S')
    assert_equal :char_type, result[:type]
    assert_equal :space, result[:char_type]
    assert_equal false, result[:is_positive]
  end

  def test_char_type_hex_digit
    result = parse('\h')
    assert_equal :char_type, result[:type]
    assert_equal :hex_digit, result[:char_type]
    assert_equal true, result[:is_positive]
  end

  def test_char_type_non_hex_digit
    result = parse('\H')
    assert_equal :char_type, result[:type]
    assert_equal :hex_digit, result[:char_type]
    assert_equal false, result[:is_positive]
  end

  def test_char_type_ascii_only_option
    result = parse('\d', char_type_is_ascii_only: true)
    assert_equal :char_type, result[:type]
    assert_equal true, result[:is_ascii_only]
  end

  def test_char_type_ignore_case_option
    result = parse('\w', is_ignore_case: true)
    assert_equal :char_type, result[:type]
    assert_equal true, result[:is_ignore_case]
  end

  # ========================================================================
  #
  # Unicode escapes:
  #
  # ========================================================================

  def test_unicode_escape_fixed
    result = parse('\u0061')
    assert_equal :literal, result[:type]
    assert_equal 'a', result[:buf]

    result = parse('\u3042')
    assert_equal :literal, result[:type]
    assert_equal 'あ', result[:buf]
  end

  def test_unicode_escape_variable
    result = parse('\u{61}')
    assert_equal :literal, result[:type]
    assert_equal 'a', result[:buf]

    result = parse('\u{3042}')
    assert_equal :literal, result[:type]
    assert_equal 'あ', result[:buf]

    result = parse('\u{1F308}')
    assert_equal :literal, result[:type]
    assert_equal "\u{1F308}", result[:buf]
  end

  def test_unicode_escape_multiple
    result = parse('\u{61 62 63}')
    assert_equal :literal, result[:type]
    assert_equal 'abc', result[:buf]

    result = parse('\u{3042 3044}')
    assert_equal :literal, result[:type]
    assert_equal 'あい', result[:buf]
  end

  def test_unicode_escape_whitespace
    result = parse('\u{  61  }')
    assert_equal :literal, result[:type]
    assert_equal 'a', result[:buf]

    result = parse("\\u{61\t62}")
    assert_equal :literal, result[:type]
    assert_equal 'ab', result[:buf]
  end

  def test_unicode_escape_large_code_point
    # U+10FFFF is the maximum valid Unicode code point.
    result = parse('\u{10FFFF}')
    assert_equal :literal, result[:type]
    assert_equal "\u{10FFFF}", result[:buf]

    # U+110000 is out of range for UTF-8.
    assert_parse_error('\u{110000}', 'code point is out of range', offset: 3, length: 6)
    # Too many hex digits in a single code point must not be split into multiple code points.
    assert_parse_error('\u{10FFFFF}', 'code point is out of range', offset: 3, length: 7)
    assert_parse_error('\u{11FFFF}', 'code point is out of range', offset: 3, length: 6)
  end

  def test_unicode_escape_surrogate
    # Surrogate code points are invalid in UTF-8.
    assert_parse_error('\u{D800}', 'invalid code point', offset: 3, length: 4)
    assert_parse_error('\u{DFFF}', 'invalid code point', offset: 3, length: 4)
  end

  def test_unicode_escape_encoding_constraint
    # An encoding without the codes of Unicode takes the ones up to 0x7F, its
    # ASCII characters.
    assert_equal 'A', parse('\u0041', encoding: Naraku::Encoding::US_ASCII)[:buf].b
    assert_equal "\x7F", parse('\u{7F}', encoding: Naraku::Encoding::SHIFT_JIS)[:buf].b
    assert_parse_error('\u0080', 'non-ASCII Unicode escape sequence in non-Unicode encoding', offset: 2, length: 4, encoding: Naraku::Encoding::US_ASCII)
    assert_parse_error('\u{80}', 'non-ASCII Unicode escape sequence in non-Unicode encoding', offset: 3, length: 2, encoding: Naraku::Encoding::US_ASCII)
    assert_parse_error('\u{41 3042}', 'non-ASCII Unicode escape sequence in non-Unicode encoding', offset: 6, length: 4, encoding: Naraku::Encoding::SHIFT_JIS)
  end

  def test_unicode_escape_errors
    # Trailing \u
    assert_parse_error('\u', 'incomplete Unicode escape sequence', offset: 0, length: 2)
    # Too short fixed escape
    assert_parse_error('\u123', 'incomplete Unicode escape sequence', offset: 0, length: 5)
    # Invalid hex digit
    assert_parse_error('\u123G', 'incomplete Unicode escape sequence', offset: 0, length: 5)
    # Unclosed brace: the span is the opening `\u{`
    assert_parse_error('\u{61', 'unterminated escape sequence of codes', offset: 0, length: 3)
    assert_parse_error('a\u{61 62', 'unterminated escape sequence of codes', offset: 1, length: 3)
    assert_parse_error('\u{61 \\', 'invalid hexadecimal digit in escape sequence', offset: 6, length: 1)
    # Invalid hex in brace
    assert_parse_error('\u{G}', 'invalid hexadecimal digit in escape sequence', offset: 3, length: 1)
    # Empty brace
    assert_parse_error('\u{}', 'empty braces of escape sequence', offset: 0, length: 4)
  end

  # ========================================================================
  #
  # Strings under `(*string_escapes)`:
  #
  # ========================================================================

  def spans_of(*exprs) = exprs.map { it.values_at(:span_offset, :span_length) }

  # The codes of one `\u{...}` or `\x{...}` are one literal, which a quantifier
  # repeats as a whole.
  def test_string_escape_is_one_literal
    result = parse('(*string_escapes)\u{61 62}+')
    assert_equal [:quantifier, 1, nil], result.values_at(:type, :min, :max)
    assert_equal [:literal, 'ab', 17, 9], result[:child].values_at(:type, :buf, :span_offset, :span_length)
    assert_equal 'ab', parse('(*string_escapes)\x{61 62}{2}')[:child][:buf]
    assert_equal 'ab', parse('\u{61 62}+', string_escapes: true)[:child][:buf]
    assert_equal 'あい', parse('(*string_escapes)\u{3042 3044}?')[:child][:buf]
    # Without a quantifier, it joins the literals next to it.
    result = parse('(*string_escapes)s\u{73 73}t')
    assert_equal [:literal, 'ssst', 17, 11], result.values_at(:type, :buf, :span_offset, :span_length)
    # One code is a character.
    result = parse('(*string_escapes)a\u{ 62 }+')
    assert_equal %w[a b], [result[:children][0][:buf], result[:children][1][:child][:buf]]
    # Without the switch, a quantifier repeats the last code.
    children = parse('(*string_escapes)(?:(*string_escapes=off)\u{61 62}+)')[:child][:children]
    assert_equal([[:literal, 'a'], [:quantifier, 'b']], children.map { [it[:type], it[:buf] || it[:child][:buf]] })
  end

  def test_string_escape_errors
    # The error of a code is at the code.
    assert_parse_error('(*string_escapes)\u{61 D800}+', 'invalid code point', offset: 23, length: 4)
    assert_parse_error('(*string_escapes)\x{61 110000}+', 'code point is out of range', offset: 23, length: 6)
    assert_parse_error('(*string_escapes)\u{61 62', 'unterminated escape sequence of codes', offset: 17, length: 3)
    assert_parse_error('(*string_escapes)\u{61 G}', 'invalid hexadecimal digit in escape sequence', offset: 23, length: 1)
    assert_parse_error('(*string_escapes)[\u{61 D800}]', 'invalid code point', offset: 24, length: 4)
    assert_parse_error('(*string_escapes)[\q{\x{61 110000}}]', 'code point is out of range', offset: 27, length: 6)
  end

  # In a class, the codes of one `\u{...}` or `\x{...}` are a string of
  # them, each spanning its part of the escape.
  def test_string_items_in_char_class
    assert_equal [:union, 'a', [:string, 'a', 'b']], class_sexp(parse('(*string_escapes)[a\u{61 62}]'))
    expr = parse('(*string_escapes)[\u{61 62}]')[:expr]
    assert_equal [:string, 'a', 'b'], class_sexp(expr)
    assert_equal [[18, 9], [18, 6], [24, 3]], spans_of(expr, *expr[:children])
    assert_equal [:union, [:string, 'a', 'b', 'c'], [:string, 'a', 'b']],
                 class_sexp(parse('(*string_escapes)[\x{61 62 63}\u{61 62}]'))
    assert_equal [:string, 'a', 'b'], class_sexp(parse('[\u{61 62}]', string_escapes: true))
    # One code is a character.
    assert_equal 'a', class_sexp(parse('(*string_escapes)[\u{ 61 }]'))
    # Without the switch, each code is an item.
    assert_equal [:union, 'a', [:range, 'b', 'z']], class_sexp(parse('[\u{61 62}-z]'))
    # The negation and the operations are left to the meaning of the matching.
    assert_equal [:complement, [:string, 'a', 'b']], class_sexp(parse('(*string_escapes)[^\u{61 62}]'))
    assert_equal [:intersection, [:string, 'a', 'b'], 'c'], class_sexp(parse('(*string_escapes)[\u{61 62}&&c]'))
    # A named character sequence is a name.
    assert_equal [:union, 'a', [:char_name, 'KEYCAP NUMBER SIGN']],
                 class_sexp(parse('(*character_names)(*string_escapes)[a\N{KEYCAP NUMBER SIGN}]'))
  end

  # `\q{...}` is the union of its alternatives, each a string of its
  # characters (a character if it has one).
  def test_string_disjunction
    expr = parse('(*string_escapes)[\q{ab|c|}]')[:expr]
    assert_equal [:union, [:string, 'a', 'b'], 'c', [:string]], class_sexp(expr)
    assert_equal [[18, 9], [21, 2], [24, 1], [26, 0]], spans_of(expr, *expr[:children])
    # An alternative alone is itself, spanning `\q{...}`.
    assert_equal([['a', 18, 5]], [parse('(*string_escapes)[\q{a}]')[:expr]].map { [class_sexp(it), *spans_of(it)[0]] })
    assert_equal([[[:string], 18, 4]], [parse('(*string_escapes)[\q{}]')[:expr]].map { [class_sexp(it), *spans_of(it)[0]] })
    assert_equal([[[:string, 'a', 'b'], 18, 6]],
                 [parse('(*string_escapes)[\q{ab}]')[:expr]].map { [class_sexp(it), *spans_of(it)[0]] })
    assert_equal [:union, 'x', [:union, [:string], 'a']], class_sexp(parse('(*string_escapes)[x\q{|a}]'))
    # The characters but `\`, `|` and `}` are themselves.
    assert_equal [:string, '[', 'a', '-', ']', ' ', '&', '&'], class_sexp(parse('(*string_escapes)[\q{[a-] &&}]'))
    assert_equal [:string, 'a', ' ', 'b'], class_sexp(parse('(*string_escapes)[\q{a b}]', is_extended_mode: true))
    # The escapes of characters, also of `|`, `}` and `\`.
    assert_equal [:union, [:string, 'a', '|', 'b'], '}', '\\'], class_sexp(parse('(*string_escapes)[\q{a\|b|\}|\\\\}]'))
    assert_equal [:union, [:string, 'a', 'b', 'c'], 'A'], class_sexp(parse('(*string_escapes)[\q{\u{61 62}c|\x41}]'))
    assert_equal [:string, 'a', 'b'], class_sexp(parse("(*string_escapes)[\\q{a\\\nb}]"))
    assert_equal [:string, [:char_name, 'KEYCAP NUMBER SIGN'], '!'],
                 class_sexp(parse('(*character_names)(*string_escapes)[\q{\N{KEYCAP NUMBER SIGN}!}]'))
    # In the operations and the negation.
    assert_equal [:intersection, [:union, [:string, 'a', 'b'], 'c'], [:union, [:string, 'a', 'b'], 'd']],
                 class_sexp(parse('(*string_escapes)[\q{ab|c}&&\q{ab|d}]'))
    assert_equal [:complement, [:string]], class_sexp(parse('(*string_escapes)[^\q{}]'))
    # Not an unknown escape under `(*strict_escapes)`.
    assert_equal [:string, 'a', 'b'], class_sexp(parse('(*strict_escapes)(*string_escapes)[\q{ab}]'))
  end

  # `\q` is an unknown escape outside a class, in a class without the switch,
  # and without `{`.
  def test_unknown_escape_q
    assert_equal 'q{ab}', parse('(*string_escapes)\q{ab}')[:buf]
    assert_equal [:union, 'q', '{', 'a', 'b', '}'], class_sexp(parse('[\q{ab}]'))
    assert_equal 'q', class_sexp(parse('(*string_escapes)[\q]'))
    assert_equal [:union, 'q', 'a'], class_sexp(parse('(*string_escapes)[\qa]'))
    assert_equal [:string, 'a', 'q'], class_sexp(parse('(*string_escapes)[\q{a\q}]'))
    assert_parse_error('(*strict_escapes)(*string_escapes)\q{ab}', 'unknown escape sequence', offset: 34, length: 2)
    assert_parse_error('(*strict_escapes)[\q{ab}]', 'unknown escape sequence', offset: 18, length: 2)
    assert_parse_error('(*strict_escapes)(*string_escapes)[\q]', 'unknown escape sequence', offset: 35, length: 2)
  end

  # A string is not an end of a range, nor is `\q{...}` of one character. What
  # a name is, is decided after parsing.
  def test_strings_are_not_range_ends
    message = 'invalid character class range'
    assert_parse_error('(*string_escapes)[\u{61 62}-z]', message, offset: 18, length: 9)
    assert_parse_error('(*string_escapes)[a-\u{61 62}]', message, offset: 20, length: 9)
    assert_parse_error('(*string_escapes)[\q{ab}-z]', message, offset: 18, length: 6)
    assert_parse_error('(*string_escapes)[\q{a}-z]', message, offset: 18, length: 5)
    assert_parse_error('(*string_escapes)[a-\q{b}]', message, offset: 20, length: 5)
    assert_equal [:range, 'KEYCAP NUMBER SIGN', 'z'],
                 class_sexp(parse('(*character_names)(*string_escapes)[\N{KEYCAP NUMBER SIGN}-z]'))
  end

  def test_string_disjunction_errors
    unterminated = 'unterminated string disjunction \q{...}'
    assert_parse_error('(*string_escapes)[\q{ab]', unterminated, offset: 18, length: 3)
    assert_parse_error('(*string_escapes)[a\q{', unterminated, offset: 19, length: 3)
    set = 'escape of a set in string disjunction \q{...}'
    assert_parse_error('(*string_escapes)[\q{a\d}]', set, offset: 22, length: 2)
    assert_parse_error('(*string_escapes)[\q{\p{L}}]', set, offset: 21, length: 5)
    assert_parse_error('(*string_escapes)[\q{a\q{b}}]', set, offset: 22, length: 3)
    assert_parse_error('(*string_escapes)[\q{a\\', 'incomplete escape sequence', offset: 22, length: 1)
  end

  def test_light_parser_reads_on_in_string_disjunction
    set = 'escape of a set in string disjunction \q{...}'
    assert_equal [[set, '\d'], [set, '\p{L}']], light_errors('(*string_escapes)[\q{\d|a\p{L}}]')
    assert_equal [[set, '\q{'], ['invalid character class range', '\q{a}']],
                 light_errors('(*string_escapes)[\q{\q{b}}\q{a}-z]')
    # In the order of their places.
    assert_equal [['invalid character class range', '\u{D800 62}'], ['invalid code point', 'D800']],
                 light_errors('(*string_escapes)[\u{D800 62}-z]')
  end

  # ========================================================================
  #
  # Escape sequences:
  #
  # ========================================================================

  def test_trailing_backslash
    assert_parse_error('\\', 'incomplete escape sequence', offset: 0, length: 1)
  end

  def test_backslash_and_newline
    result = parse("\\\n")
    assert_equal :concat, result[:type]
    assert_equal 0, result[:children].size

    result = parse("\\\r\n")
    assert_equal :concat, result[:type]
    assert_equal 0, result[:children].size
  end

  def test_hex_escape
    result = parse('\x61')
    assert_equal :literal, result[:type]
    assert_equal 'a', result[:buf]

    # Single hex digit
    result = parse('\x1')
    assert_equal :literal, result[:type]
    assert_equal "\x01", result[:buf]

    result = parse('\x7F')
    assert_equal :literal, result[:type]
    assert_equal "\x7F", result[:buf]
  end

  def test_octal_escape
    result = parse('\0')
    assert_equal :literal, result[:type]
    assert_equal "\0", result[:buf]

    result = parse('\012')
    assert_equal :literal, result[:type]
    assert_equal "\n", result[:buf]

    result = parse('\123')
    assert_equal :literal, result[:type]
    assert_equal 'S', result[:buf]

    # \07 is octal
    result = parse('\07')
    assert_equal :literal, result[:type]
    assert_equal "\a", result[:buf]
  end

  # In a name, `\` followed by a character that is not printable ASCII is
  # read as outside a name: the character itself.
  def test_escape_of_non_printable_character_in_name
    assert_equal 'aあ', parse('\p{a\あ}')[:name]
    assert_equal "a\x01", parse("\\p{a\\\x01}")[:name]
    assert_equal 'aあ', parse('\N{a\あ}', character_names: true)[:name]
    # The same name as written without `\`.
    result = parse('(?<a\あ>x)\k<aあ>')
    assert_equal [1], result[:children][1][:resolved_capture_nums]
  end

  # After `\M-\` and `\c\`, only an ASCII character (as after `\M-` and `\c`).
  def test_escape_of_non_ascii_character_after_meta_and_control
    assert_parse_error('\M-\あ', 'invalid code in \M- escape sequence', offset: 0, length: 7)
    assert_parse_error('\c\あ', 'invalid code in \c/\C- escape sequence', offset: 0, length: 6)
    # An escaped byte that begins a character is followed by escaped bytes.
    assert_parse_error('\xE3\あ', 'incomplete escaped byte sequence', offset: 0, length: 4)
  end

  def test_octal_escape_above_a_byte
    assert_parse_error('\400', 'too large octal escape sequence', offset: 0, length: 4)
    assert_parse_error('\777', 'too large octal escape sequence', offset: 0, length: 4)
    assert_parse_error('[\400]', 'too large octal escape sequence', offset: 1, length: 4)

    # An octal escape takes at most three digits.
    result = parse('\0400')
    assert_equal :literal, result[:type]
    assert_equal ' 0', result[:buf]
  end

  def test_comment_group
    result = parse('a(?#comment)b')
    assert_equal :literal, result[:type]
    assert_equal 'ab', result[:buf]

    # A backslash escapes the next character in a comment.
    result = parse('a(?#x\)y)b')
    assert_equal :literal, result[:type]
    assert_equal 'ab', result[:buf]

    assert_parse_error('a(?#abc', 'unterminated group', offset: 1, length: 3)
    assert_parse_error('a(?#abc\)', 'unterminated group', offset: 1, length: 3)
  end

  def test_meta_control_escape
    result = parse('\M-a', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result[:type]
    assert_equal [0xE1], result[:buf].bytes

    result = parse('\C-a', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result[:type]
    assert_equal "\x01", result[:buf]

    result = parse('\ca', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result[:type]
    assert_equal "\x01", result[:buf]

    result = parse('\C-?', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result[:type]
    assert_equal "\x7F", result[:buf]

    result = parse('\c?', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result[:type]
    assert_equal "\x7F", result[:buf]

    result = parse('\C-\q', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result[:type]
    assert_equal "\x11", result[:buf]

    result = parse('\c\q', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result[:type]
    assert_equal "\x11", result[:buf]

    result = parse('\M-\C-a', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result[:type]
    assert_equal [0x81], result[:buf].bytes

    result = parse('\M-\ca', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result[:type]
    assert_equal [0x81], result[:buf].bytes
  end

  # The values are those of Ruby's literals: `\C-x` and `\cx` are `x & 0x9F`
  # (`\C-?` is 0x7F), and `\M-x` is `x | 0x80`.
  def test_meta_control_escape_of_bytes_with_the_high_bit
    {
      '\C-\xE1' => 0x81, '\c\xE1' => 0x81, '\C-\M-a' => 0x81, '\c\M-a' => 0x81, '\M-\C-a' => 0x81,
      '\C-\M-?' => 0x9F, '\M-\C-?' => 0xFF, '\C-\x41' => 0x01, '\M-\x41' => 0xC1, '\C-\\\\' => 0x1C
    }.each do |pattern, byte|
      result = parse(pattern, encoding: Naraku::Encoding::ASCII_8BIT)
      assert_equal [:literal, [byte]], [result[:type], result[:buf].bytes], pattern
    end
  end

  def test_standard_escapes
    assert_equal "\n", parse('\n')[:buf]
    assert_equal "\t", parse('\t')[:buf]
    assert_equal "\r", parse('\r')[:buf]
    assert_equal "\f", parse('\f')[:buf]
    assert_equal "\v", parse('\v')[:buf]
    assert_equal "\a", parse('\a')[:buf]
    assert_equal "\e", parse('\e')[:buf]
  end

  def test_multibyte_escaped_sequence
    # UTF-8 encoded 'あ'
    result = parse('\xe3\x81\x82')
    assert_equal :literal, result[:type]
    assert_equal 'あ', result[:buf]

    result = parse('\343\201\202')
    assert_equal :literal, result[:type]
    assert_equal 'あ', result[:buf]
  end

  def test_escape_errors
    # Missing hex digits
    assert_parse_error('\x', 'incomplete \x escape sequence', offset: 0, length: 2)
    # Invalid hex digit
    assert_parse_error('\xG', 'incomplete \x escape sequence', offset: 0, length: 2)
    # Missing meta character
    assert_parse_error('\M', 'incomplete \M- escape sequence', offset: 0, length: 2)
    assert_parse_error('\M-', 'incomplete \M- escape sequence', offset: 0, length: 3)
    assert_parse_error('\c', 'incomplete \c/\C- escape sequence', offset: 0, length: 2)
    assert_parse_error('\C-', 'incomplete \c/\C- escape sequence', offset: 0, length: 3)
    # Duplicate prefixes
    assert_parse_error('\M-\M-a', 'duplicate \M- escape sequence', offset: 0, length: 5)
    assert_parse_error('\C-\C-a', 'duplicate \c/\C- escape sequence', offset: 0, length: 5)
    # Invalid control/meta character
    assert_parse_error('\C-あ', 'invalid code in \c/\C- escape sequence', offset: 0, length: 6)
    assert_parse_error('\cあ', 'invalid code in \c/\C- escape sequence', offset: 0, length: 5)
    assert_parse_error('\M-あ', 'invalid code in \M- escape sequence', offset: 0, length: 6)
    assert_parse_error('\xE3\C-あ', 'invalid code in \c/\C- escape sequence', offset: 4, length: 6)
    # Incomplete multibyte sequence (only first byte of 'あ')
    assert_parse_error('\xe3', 'incomplete escaped byte sequence', offset: 0, length: 4)
    assert_parse_error('\xe3\x81', 'incomplete escaped byte sequence', offset: 0, length: 8)
    assert_parse_error('\xe3a', 'incomplete escaped byte sequence', offset: 0, length: 4)
    # Invalid multibyte sequence (surrogate code point)
    assert_parse_error('\xED\xA0\x80', 'invalid escaped byte sequence', offset: 0, length: 12)
  end

  WIDE_ENCODINGS = { Naraku::Encoding::UTF_16LE => 'UTF-16LE', Naraku::Encoding::UTF_32LE => 'UTF-32LE' }.freeze

  # The escapes of the control characters and of the other characters (e.g.,
  # `\\`) are characters, not bytes: in UTF-16LE, `\n` is U+000A (0A 00), not
  # a byte 0x0A that needs one more.
  def test_control_escapes_are_characters_in_wide_encodings
    escapes = {
      '\a' => "\a", '\t' => "\t", '\n' => "\n", '\v' => "\v", '\f' => "\f", '\r' => "\r", '\e' => "\e",
      '\\\\' => '\\', '\.' => '.', '\-' => '-'
    }
    WIDE_ENCODINGS.each do |encoding, name|
      escapes.each do |pattern, char|
        result = parse(pattern.encode(name).b, encoding:)
        assert_equal [:literal, char.encode(name).b], [result[:type], result[:buf].b], "#{pattern} in #{name}"
      end

      # In a class, also as the ends of a range, and in a string disjunction.
      assert_equal "\n", class_sexp(parse('[\n]'.encode(name).b, encoding:))
      assert_equal "\b", class_sexp(parse('[\b]'.encode(name).b, encoding:))
      assert_equal [:range, "\t", "\r"], class_sexp(parse('[\t-\r]'.encode(name).b, encoding:))
      assert_equal [:string, "\n", "\t"],
                   class_sexp(parse('(*string_escapes)[\q{\n\t}]'.encode(name).b, encoding:))

      # In a name.
      result = parse('(?<a\tb>x)\k<a\tb>'.encode(name).b, encoding:)
      assert_equal "a\tb".encode(name).b, result[:children][0][:name].b
      assert_equal [1], result[:children][1][:resolved_capture_nums]
      assert_equal 'a-b'.encode(name).b, parse('\p{a\-b}'.encode(name).b, encoding:)[:name].b
    end
  end

  # As the `X` of `\cX`, `\C-X` and `\M-X`, the escapes of the control
  # characters and of `\` are bytes, which begin a run of bytes.
  def test_control_escapes_after_meta_and_control_are_bytes
    { '\M-\n' => 0x8A, '\c\\\\' => 0x1C, '\C-\t' => 0x09, '\M-\C-\e' => 0x9B }.each do |pattern, byte|
      result = parse(pattern, encoding: Naraku::Encoding::ASCII_8BIT)
      assert_equal [:literal, [byte]], [result[:type], result[:buf].bytes], pattern
    end

    utf16 = Naraku::Encoding::UTF_16LE
    assert_equal "\u008A\u001C".encode('UTF-16LE').b,
                 parse('\M-\n\x00\c\\\\\x00'.encode('UTF-16LE').b, encoding: utf16)[:buf].b
    assert_parse_error('\M-\n'.encode('UTF-16LE').b, 'incomplete escaped byte sequence',
                       offset: 0, length: 10, encoding: utf16)
  end

  # A run of escapes of bytes ends at an escape of a character: an incomplete
  # character before it is an error.
  def test_control_escape_ends_run_of_byte_escapes
    assert_equal "あ\n", parse('\xE3\x81\x82\n')[:buf]
    assert_parse_error('\xE3\x81\n', 'incomplete escaped byte sequence', offset: 0, length: 8)
    assert_parse_error('\xE3\\\\', 'incomplete escaped byte sequence', offset: 0, length: 4)
    assert_parse_error('\xE3\x{81}', 'incomplete escaped byte sequence', offset: 0, length: 4)

    utf16 = Naraku::Encoding::UTF_16LE
    assert_equal "A\n".encode('UTF-16LE').b, parse('\x41\x00\n'.encode('UTF-16LE').b, encoding: utf16)[:buf].b
    assert_parse_error('\x41\n'.encode('UTF-16LE').b, 'incomplete escaped byte sequence',
                       offset: 0, length: 8, encoding: utf16)
    assert_parse_error('[\x41\n]'.encode('UTF-16LE').b, 'incomplete escaped byte sequence',
                       offset: 2, length: 8, encoding: utf16)
  end

  # `\\` is not a byte either: in Windows-31J, it is not the second byte 0x5C
  # of `表` (0x95 0x5C).
  def test_escaped_backslash_ends_run_of_byte_escapes
    w31j = Naraku::Encoding::WINDOWS_31J
    assert_equal '表'.encode('Windows-31J').b, parse('\x95\x5C'.b, encoding: w31j)[:buf].b
    assert_parse_error('\x95\\\\'.b, 'incomplete escaped byte sequence', offset: 0, length: 4, encoding: w31j)
  end

  # Outside a class, the digits after `\` that are a back reference alone
  # (`\1`..`\9`, and a larger number when as many groups are before it) are a
  # back reference also after an escape of a byte, which ends the run there;
  # the others are an octal escape.
  def test_back_reference_ends_run_of_byte_escapes
    utf16 = Naraku::Encoding::UTF_16LE
    to_utf16 = ->(s) { s.encode('UTF-16LE').b }
    assert_parse_error(to_utf16['(a)\x41\1'], 'incomplete escaped byte sequence',
                       offset: 6, length: 8, encoding: utf16)
    assert_parse_error(to_utf16['\x41\1'], 'incomplete escaped byte sequence', offset: 0, length: 8, encoding: utf16)
    assert_parse_error(to_utf16["#{'(a)' * 12}\\x41\\12"], 'incomplete escaped byte sequence',
                       offset: 72, length: 8, encoding: utf16)
    assert_parse_error('(a)\xE3\1', 'incomplete escaped byte sequence', offset: 3, length: 4)
    # Not a back reference: an octal escape (41 0A, 41 41).
    assert_equal 0x0A41.chr(Encoding::UTF_16LE).b,
                 parse(to_utf16["#{'(a)' * 11}\\x41\\12"], encoding: utf16)[:children].last[:buf].b
    assert_equal 0x4141.chr(Encoding::UTF_16LE).b, parse(to_utf16['\x41\101'], encoding: utf16)[:buf].b

    # In a class and in a name, the digits are an octal escape (41 01).
    assert_equal 0x0141.chr(Encoding::UTF_8), class_sexp(parse(to_utf16['(a)[\x41\1]'], encoding: utf16)[:children][1])
    assert_equal to_utf16['a'] + 0x0141.chr(Encoding::UTF_16LE).b,
                 parse(to_utf16['(?<a\x41\1>x)'], encoding: utf16)[:name].b
  end

  UNKNOWN_ESCAPES = {
    '\\p' => [0, 2], '\\pL' => [0, 2], '\\P' => [0, 2], '\\k' => [0, 2], '\\ka' => [0, 2], '\\g' => [0, 2],
    '\\ga' => [0, 2], '\\i' => [0, 2], '\\N' => [0, 2], '\\O' => [0, 2], '\\o{101}' => [0, 2], '\\Q' => [0, 2],
    '\\E' => [0, 2], '\\80' => [0, 2], '\\91' => [0, 2], '\\y' => [0, 2], '\\Y' => [0, 2], '\\N{A}' => [0, 2],
    '[\\R]' => [1, 2], '[\\X]' => [1, 2], '[\\G]' => [1, 2], '[\\A]' => [1, 2], '[\\K]' => [1, 2], '[\\y]' => [1, 2],
    '[\\k]' => [1, 2], '[\\8]' => [1, 2], '[\\pL]' => [1, 2], '[\\N{A}]' => [1, 2]
  }.freeze

  def test_warning_for_unknown_escapes
    UNKNOWN_ESCAPES.each do |pattern, (offset, length)|
      warnings = collect_parse_warnings(pattern)
      assert_equal [{ message: 'unknown escape sequence', offset:, length: }],
                   warnings.map { it.slice(:message, :offset, :length) }, pattern
    end
  end

  def test_unknown_escape_is_the_letter_itself
    assert_equal({ type: :literal, buf: 'pL', is_ignore_case: false, case_fold: Naraku::CaseFold::DEFAULT },
                 parse('\\pL').slice(:type, :buf, :is_ignore_case, :case_fold))
    assert_equal 'i', parse('\\i')[:buf]
  end

  def test_error_unknown_escape_under_strict_escapes
    UNKNOWN_ESCAPES.each do |pattern, (offset, length)|
      assert_parse_error("(*strict_escapes)#{pattern}", 'unknown escape sequence', offset: offset + 17, length:)
      assert_parse_error(pattern, 'unknown escape sequence', offset:, length:, strict_escapes: true)
    end
  end

  def test_escapes_of_other_characters_have_no_warning
    ['\\!', '\\-', '\\_', "\\\u3042", '[\\!]', '(a)\\1', '\\12', '[\\1]', '\\x41', '[\\b]'].each do |pattern|
      assert_equal [], collect_parse_warnings(pattern), pattern
      parse(pattern, strict_escapes: true)
    end
  end

  def test_strict_escapes_off_and_scope
    assert_equal 1, collect_parse_warnings('(*strict_escapes=off)\\i', strict_escapes: true).length
    assert_equal 1, collect_parse_warnings('(?:(*strict_escapes)a)\\i').length
    assert_parse_error('(?:(*strict_escapes)\\i)', 'unknown escape sequence', offset: 20, length: 2)
  end

  def test_warning_for_literal_right_bracket_outside_char_class
    warnings = collect_parse_warnings(']')
    assert_equal 1, warnings.length
    assert_equal 'literal `]` outside character class', warnings[0][:message]
    assert_equal 0, warnings[0][:offset]
    assert_equal 1, warnings[0][:length]
  end

  # ========================================================================
  #
  # Line continuations:
  #
  # ========================================================================

  # `\` followed by a newline (`\n` or `\r\n`) is dropped, as if it were not
  # written.
  def test_line_continuation_is_dropped
    assert_equal 'ab', parse("a\\\nb")[:buf]
    assert_equal 'ab', parse("a\\\r\nb")[:buf]
    assert_equal 'ab', parse("a\\\n\\\r\n\\\nb")[:buf]
    # At the end of the pattern.
    result = parse("a\\\n")
    assert_equal [:literal, 'a', 0, 1], result.values_at(:type, :buf, :span_offset, :span_length)
    assert_equal [:concat, []], parse("\\\r\n").values_at(:type, :children)
    # A line continuation after `\\`.
    assert_equal 'a\\b', parse("a\\\\\\\nb")[:buf]
  end

  # The second `\` of `\\` begins no line continuation: the newline stays.
  def test_escaped_backslash_followed_by_newline_is_not_a_line_continuation
    assert_equal "a\\\nb", parse("a\\\\\nb")[:buf]
    assert_equal [:union, '\\', "\n"], class_sexp(parse("[\\\\\n]"))
    assert_equal 'ab', parse("a#c\\\\\nb", is_extended_mode: true)[:buf]
    assert_equal 'ab', parse("a(?#c\\\\\n)b")[:buf]
  end

  # `\` followed by `\r` alone is `\r`, as before.
  def test_backslash_followed_by_lone_carriage_return
    assert_equal "a\rb", parse("a\\\rb")[:buf]
    assert_equal "\r", parse("\\\r")[:buf]
    assert_equal "\r", class_sexp(parse("[\\\r]"))
  end

  # A line continuation in a name is dropped; the span of the name is the name
  # as written, with it.
  def test_line_continuation_in_names
    result = parse("(?<a\\\nb>x)")
    assert_equal ['ab', 3, 4], result.values_at(:name, :name_offset, :name_length)
    result = parse("(?'a\\\r\nb'x)")
    assert_equal ['ab', 3, 5], result.values_at(:name, :name_offset, :name_length)
    _, back_ref = parse("(?<ab>x)\\k<a\\\nb>")[:children]
    assert_equal [:back_ref, 'ab', [1]], back_ref.values_at(:type, :name, :resolved_capture_nums)
    _, back_ref = parse("(?<ab>x)\\k'a\\\nb'")[:children]
    assert_equal [:back_ref, 'ab', [1]], back_ref.values_at(:type, :name, :resolved_capture_nums)
    _, back_ref = parse("(x)\\k<\\\n1>")[:children]
    assert_equal [:back_ref, 1], back_ref.values_at(:type, :capture_num)
    _, back_ref = parse("(?<ab>x)\\k<ab+\\\n0>")[:children]
    assert_equal [:back_ref, 'ab', true, 0], back_ref.values_at(:type, :name, :has_depth, :depth)
    _, back_ref = parse("(?<ab>x)\\k<a\\\nb-1>")[:children]
    assert_equal [:back_ref, 'ab', true, -1], back_ref.values_at(:type, :name, :has_depth, :depth)
    _, call = parse("(?<n>x)\\g<\\\nn>")[:children]
    assert_equal [:call, 'n', 1], call.values_at(:type, :name, :resolved_capture_num)
    call, = parse("\\g<+\\\n1>(x)")[:children]
    assert_equal [:call, 1], call.values_at(:type, :capture_num)
    _, conditional = parse("(?<ab>x)(?(<a\\\nb>)y|z)")[:children]
    assert_equal [:conditional, 'ab', [1]], conditional.values_at(:type, :name, :resolved_capture_nums)
    _, conditional = parse("(?<ab>x)(?('a\\\nb')y|z)")[:children]
    assert_equal [:conditional, 'ab', [1]], conditional.values_at(:type, :name, :resolved_capture_nums)
    _, conditional = parse("(x)(?(\\\n1)y|z)")[:children]
    assert_equal [:conditional, 1], conditional.values_at(:type, :capture_num)
    result = parse("\\p{L\\\nu}")
    assert_equal ['Lu', true, 3, 4], result.values_at(:name, :is_positive, :name_offset, :name_length)
    result = parse("\\p{\\\n^Lu}")
    assert_equal ['Lu', false, 6, 2], result.values_at(:name, :is_positive, :name_offset, :name_length)
    result = parse("\\N{LATIN SMALL\\\n LETTER A}", character_names: true)
    assert_equal ['LATIN SMALL LETTER A', 3, 22], result.values_at(:name, :name_offset, :name_length)
    expr = parse("[\\N{LATIN SMALL LETTER A}-\\N{LATIN SMALL\\\n LETTER Z}]", character_names: true)[:expr]
    assert_equal [:range, 'LATIN SMALL LETTER Z', 29, 22], expr.values_at(:type, :end_name, :end_name_offset, :end_name_length)
    assert_equal [:posix_class, :alpha, true], class_sexp(parse("[[:al\\\npha:]]"))
    # A number after a line continuation is not a name of a group.
    assert_parse_error("(?<\\\n1>x)", 'invalid group name', offset: 3, length: 3)
  end

  # A line continuation in the middle of a quantifier, a group's head, a
  # switch or an escape is dropped.
  def test_line_continuation_in_constructs
    result = parse("a{2,\\\n3}")
    assert_equal [:quantifier, 2, 3, 0, 8], result.values_at(:type, :min, :max, :span_offset, :span_length)
    assert_equal [:quantifier, 0, 3], parse("a{\\\n,3}").values_at(:type, :min, :max)
    assert_equal %i[quantifier reluctant], parse("a*\\\n?").values_at(:type, :quantifier_type)
    result = parse("(?i\\\nm:a)")
    assert_equal [:group, true], [result[:type], result[:child][:is_ignore_case]]
    assert_equal :group, parse("(?\\\n:a)")[:type]
    assert_equal :group, parse("(\\\n?:a)")[:type]
    assert_equal :positive_lookbehind, parse("(?<\\\n=a)")[:assertion_type]
    assert_equal 'ab', parse("a(?\\\n#c)b")[:buf]
    assert_equal Naraku::CaseFold.new(mode: :simple), case_fold_of("(*case_fold\\\n=simple)a")
    assert_parse_error("(*strict\\\n_escapes)\\i", 'unknown escape sequence', offset: 19, length: 2)
    assert_parse_error("(\\\n*strict_escapes)\\i", 'unknown escape sequence', offset: 19, length: 2)
    assert_equal 'a', parse("\\u{61\\\n}")[:buf]
    assert_equal 'ab', parse("\\u{61 \\\n62}")[:buf]
    assert_equal 'a', parse("\\u00\\\n61")[:buf]
    assert_equal 'A', parse("\\x{4\\\n1}")[:buf]
    assert_equal 'A', parse("\\x4\\\n1")[:buf]
    assert_equal "\n", parse("\\0\\\n12")[:buf]
    assert_equal [:char_prop, 'Lu'], parse("\\p\\\n{Lu}").values_at(:type, :name)
    _, back_ref = parse("(?<ab>x)\\k\\\n<ab>")[:children]
    assert_equal [:back_ref, 'ab'], back_ref.values_at(:type, :name)
    # Also right after the letter of an escape, which is read as if the line
    # continuation were not there.
    assert_equal 'A', parse("\\x\\\n41")[:buf]
    assert_equal "\x01", parse("\\c\\\nA")[:buf]
    assert_equal 'aA', parse("(?<a\\x\\\n41>x)")[:name]
  end

  def test_line_continuation_in_char_classes
    assert_equal [:range, 'a', 'c'], class_sexp(parse("[a\\\n-c]"))
    assert_equal [:intersection, 'a', 'b'], class_sexp(parse("[a&\\\n&b]"))
    assert_equal [:complement, 'a'], class_sexp(parse("[\\\n^a]"))
    assert_equal 'a', class_sexp(parse("[a\\\r\n]"))
    assert_equal [:string, 'a', 'b'], class_sexp(parse("(*string_escapes)[\\q\\\n{ab}]"))
    assert_equal [:string, 'a', 'b'], class_sexp(parse("(*string_escapes)[\\q{a\\\r\nb}]"))
  end

  # A comment goes on after a line continuation (`(?#...)`, and `#` under `x`
  # up to a newline, which takes in what follows).
  def test_line_continuation_in_comments
    assert_equal 'ab', parse("a(?#c\\\n)b")[:buf]
    assert_equal 'a', parse("a#c\\\nb", is_extended_mode: true)[:buf]
    assert_equal 'ab', parse("a#c\\\nd\nb", is_extended_mode: true)[:buf]
    assert_equal 'a', parse("a#c\\\r\nb", is_extended_mode: true)[:buf]
  end

  # A token does not take in a line continuation after it, also where it looks
  # ahead (e.g., for `?` after `*`).
  def test_line_continuation_spans
    quantifier, literal = parse("a*\\\nb")[:children]
    assert_equal [[0, 2], [4, 1]], spans_of(quantifier, literal)
    quantifier, = parse("a{2}\\\nb")[:children]
    assert_equal [0, 4], quantifier.values_at(:span_offset, :span_length)
    back_ref, = parse("\\1\\\na(x)")[:children]
    assert_equal [0, 2], back_ref.values_at(:span_offset, :span_length)
    warnings = collect_parse_warnings("\\k\\\na").map { it.slice(:message, :offset, :length) }
    assert_equal [{ message: 'unknown escape sequence', offset: 0, length: 2 }], warnings
    assert_parse_error("*\\\n", 'nothing to repeat', offset: 0, length: 1)
    assert_parse_error("(?i\\\nz)", 'undefined group option', offset: 5, length: 1)
  end

  # In Shift_JIS, a byte 0x5C after the first byte of a character is not `\`:
  # the newline after it stays.
  def test_line_continuation_in_shift_jis
    sjis = Naraku::Encoding::SHIFT_JIS
    so = 'ソ'.encode('Shift_JIS').b
    assert_equal "\x83\x5C".b, so
    assert_equal "#{so}\nb".b, parse("#{so}\nb".b, encoding: sjis)[:buf].b
    assert_equal "#{so}b".b, parse("#{so}\\\nb".b, encoding: sjis)[:buf].b
    assert_equal "#{so}\n".b, parse("(?<#{so}\n>x)".b, encoding: sjis)[:name].b
  end

  def test_line_continuation_in_utf16le
    utf16 = Naraku::Encoding::UTF_16LE
    ab = 'ab'.encode('UTF-16LE').b
    assert_equal ab, parse("a\\\nb".encode('UTF-16LE').b, encoding: utf16)[:buf].b
    assert_equal ab, parse("(?<a\\\r\nb>x)".encode('UTF-16LE').b, encoding: utf16)[:name].b
  end

  # ========================================================================
  #
  # Unicode properties:
  #
  # ========================================================================

  # The names of `\p{...}` are left as they are written: the parser does not
  # look them up.
  def test_char_prop
    [['\p{Lu}', 'Lu', true], ['\p{L}', 'L', true], ['\P{Lu}', 'Lu', false], ['\P{Digit}', 'Digit', false],
     ['\p{^Lu}', 'Lu', false], ['\P{^Digit}', 'Digit', true]].each do |pattern, name, is_positive|
      result = parse(pattern)
      assert_equal [:char_prop, name, is_positive], [result[:type], result[:name], result[:is_positive]], pattern
      refute result.key?(:char_prop), pattern
    end

    # Unicode escapes in the names.
    assert_equal 'Lu', parse('\p{\u004c\u0075}')[:name]
    assert_equal 'Lu', parse('\p{\u{4c 75}}')[:name]
    assert_equal 'Lu', parse('\p{\u{4c}u}')[:name]

    # The span of the name as written in the braces (after `^`).
    result = parse('\p{Lu}')
    assert_equal [3, 2], [result[:name_offset], result[:name_length]]
    result = parse('\p{^Lu}')
    assert_equal [4, 2], [result[:name_offset], result[:name_length]]
    result = parse('\p{\x4c\x75}')
    assert_equal ['Lu', 3, 8], [result[:name], result[:name_offset], result[:name_length]]
    expr = parse('[a\p{Lu}]')[:expr][:children][1]
    assert_equal [:char_prop, 5, 2], [expr[:type], expr[:name_offset], expr[:name_length]]
  end

  # What a name names (or whether it names anything) is not decided by the
  # parser.
  def test_char_prop_names_are_not_looked_up
    assert_equal 'Foo', parse('\p{Foo}')[:name]
    assert_equal 'Newline', parse('\p{Newline}')[:name]
    # The properties of strings, also without `(*string_escapes)` and
    # `(*class_sets)`, and negated.
    result = parse('\p{RGI_Emoji}')
    assert_equal [:char_prop, 'RGI_Emoji', true, false, false],
                 [result[:type], result[:name], result[:is_positive], result[:string_escapes], result[:class_sets]]
    result = parse('(*string_escapes)(*class_sets)\P{RGI_Emoji}')
    assert_equal [:char_prop, 'RGI_Emoji', false, true, true],
                 [result[:type], result[:name], result[:is_positive], result[:string_escapes], result[:class_sets]]
    result = parse('(*class_sets)\p{RGI_Emoji}')
    assert_equal [false, true], [result[:string_escapes], result[:class_sets]]
    assert_equal [:char_prop, 'RGI_Emoji', true], class_sexp(parse('[\p{RGI_Emoji}a]'))[1]
    assert_equal [:complement, [:char_prop, 'RGI_Emoji', true]], class_sexp(parse('[^\p{RGI_Emoji}]', class_sets: true))
    # In an encoding whose compat charset does not have the property.
    assert_equal 'Greek', parse('\p{Greek}', encoding: Naraku::Encoding::ISO_8859_1)[:name]
  end

  # `\N{...}` writes a character by its name, left as it is written.
  def test_char_name
    result = parse('\N{LATIN SMALL LETTER A}', character_names: true)
    assert_equal [:char_name, 'LATIN SMALL LETTER A', false], [result[:type], result[:name], result[:string_escapes]]
    assert_equal [0, 24], [result[:span_offset], result[:span_length]]
    # A name of hexadecimal digits is a name.
    assert_equal 'BED', parse('\N{BED}', character_names: true)[:name]
    # Spaces are a part of the name also under `x`.
    assert_equal 'LATIN SMALL LETTER A', parse('(?x)\N{LATIN SMALL LETTER A}', character_names: true)[:child][:name]
    # Not joined to the literals next to it.
    result = parse('a\N{LATIN SMALL LETTER B}c', character_names: true)
    assert_equal(%i[literal char_name literal], result[:children].map { it[:type] })
    result = parse('a\N{LATIN SMALL LETTER B}*', character_names: true)
    assert_equal :char_name, result[:children][1][:child][:type]
  end

  # What a name names (or whether it names anything) is not decided by the
  # parser.
  def test_char_names_are_not_looked_up
    assert_equal 'NO SUCH NAME', parse('\N{NO SUCH NAME}', character_names: true)[:name]
    assert_equal '41', parse('\N{41}', character_names: true)[:name]
    # A named character sequence, also without `(*string_escapes)`.
    assert_equal 'KEYCAP DIGIT ONE', parse('\N{KEYCAP DIGIT ONE}', character_names: true)[:name]
    result = parse('(*string_escapes)\N{KEYCAP DIGIT ONE}', character_names: true)
    assert_equal ['KEYCAP DIGIT ONE', true], [result[:name], result[:string_escapes]]
    assert_equal [:char_name, 'KEYCAP DIGIT ONE'], class_sexp(parse('[\N{KEYCAP DIGIT ONE}]', character_names: true))
    # In an encoding without the mapping to Unicode.
    assert_equal 'LATIN SMALL LETTER A', parse('\N{LATIN SMALL LETTER A}', encoding: Naraku::Encoding::SHIFT_JIS, character_names: true)[:name]
  end

  # A name keeps its span as written in the braces, also where the item's span
  # is wider (a single alternative of `\q{...}`) and in the ends of a range.
  def test_char_name_spans
    result = parse('\N{LATIN SMALL LETTER A}', character_names: true)
    assert_equal [3, 20], [result[:name_offset], result[:name_length]]
    result = parse('\N{LATIN\x20SMALL LETTER A}', character_names: true)
    assert_equal ['LATIN SMALL LETTER A', 3, 23], [result[:name], result[:name_offset], result[:name_length]]
    expr = parse('[\N{LATIN SMALL LETTER A}]', character_names: true)[:expr]
    assert_equal [4, 20], [expr[:name_offset], expr[:name_length]]
    expr = parse('(*string_escapes)[\q{\N{KEYCAP NUMBER SIGN}}]', character_names: true)[:expr]
    assert_equal [:char_name, 18, 26, 24, 18],
                 [expr[:type], expr[:span_offset], expr[:span_length], expr[:name_offset], expr[:name_length]]
    expr = parse('[\N{LATIN SMALL LETTER A}-\N{LATIN SMALL LETTER Z}]', character_names: true)[:expr]
    assert_equal [4, 20, 29, 20],
                 [expr[:begin_name_offset], expr[:begin_name_length], expr[:end_name_offset], expr[:end_name_length]]
  end

  def test_char_name_in_char_class
    assert_equal [:char_name, 'LATIN SMALL LETTER A'], class_sexp(parse('[\N{LATIN SMALL LETTER A}]', character_names: true))
    # A range with an end of a name keeps the name; the order of the ends is
    # not decided by the parser.
    assert_equal [:range, 'LATIN SMALL LETTER A', 'LATIN SMALL LETTER Z'],
                 class_sexp(parse('[\N{LATIN SMALL LETTER A}-\N{LATIN SMALL LETTER Z}]', character_names: true))
    assert_equal [:range, 'a', 'LATIN SMALL LETTER Z'], class_sexp(parse('[a-\N{LATIN SMALL LETTER Z}]', character_names: true))
    assert_equal [:range, 'LATIN SMALL LETTER Z', 'a'], class_sexp(parse('[\N{LATIN SMALL LETTER Z}-a]', character_names: true))
    assert_equal [:range, 'KEYCAP DIGIT ONE', 'z'], class_sexp(parse('[\N{KEYCAP DIGIT ONE}-z]', character_names: true))
  end

  def test_char_name_errors
    assert_parse_error('\N{LATIN', 'unterminated character name', offset: 0, length: 3, character_names: true)
    assert_parse_error('\N{}', 'empty character name', offset: 0, length: 4, character_names: true)
  end

  # `\N` without `{` is an unknown escape.
  def test_n_without_brace
    result = parse('\N')
    assert_equal [:literal, 'N'], [result[:type], result[:buf]]
    result = parse('\N', character_names: true)
    assert_equal [:literal, 'N'], [result[:type], result[:buf]]
  end

  # Without `(*character_names)`, `\N` is an unknown escape also before `{`,
  # and what follows it is read as after any other character.
  def test_char_name_escape_without_character_names
    result = parse('\N{LATIN SMALL LETTER A}')
    assert_equal [:literal, 'N{LATIN SMALL LETTER A}'], [result[:type], result[:buf]]
    result = parse('\N{3}')
    assert_equal [:quantifier, 3, 3, 'N'], [result[:type], result[:min], result[:max], result[:child][:buf]]
    assert_equal :char_class, parse('[\N{A}]')[:type]
    assert_parse_error('[\N{LATIN SMALL LETTER A}-\N{LATIN SMALL LETTER C}]',
                       'character class range out of order', offset: 24, length: 4)
    assert_parse_error('(*strict_escapes)\N{A}', 'unknown escape sequence', offset: 17, length: 2)
    # The switch where `\N` is decides.
    assert_equal :char_name, parse('(?:(*character_names)\N{A})')[:child][:type]
    assert_equal :literal, parse('(*character_names=off)\N{A}', character_names: true)[:type]
  end

  # `\x{...}` writes characters by their codes of the encoding, separated by
  # spaces as `\u{...}`.
  def test_hex_escape_brace
    result = parse('\x{41}')
    assert_equal [:literal, 'A', 0, 6], [result[:type], result[:buf], result[:span_offset], result[:span_length]]
    assert_equal 'AB', parse('\x{41 42}')[:buf]
    assert_equal 'AB', parse('\x{ 41  42 }')[:buf]
    assert_equal 'A', parse('(?x)\x{ 41 }')[:child][:buf]
    assert_equal "\u3042", parse('\x{3042}')[:buf]
    # A code of the encoding, not of Unicode.
    assert_equal '藤'.encode('Shift_JIS').b, parse('\x{93A1}', encoding: Naraku::Encoding::SHIFT_JIS)[:buf].b
    assert_equal "\xFF".b, parse('\x{FF}', encoding: Naraku::Encoding::ASCII_8BIT)[:buf].b
    # In a class, also as an end of a range.
    assert_equal [:range, 'A', 'Z'], class_sexp(parse('[\x{41}-\x{5A}]'))
    # In a name.
    assert_equal 'Lu', parse('\p{\x{4C 75}}')[:name]
    # `\x` without `{` is a byte.
    assert_equal 'A', parse('\x41')[:buf]
  end

  def test_hex_escape_brace_errors
    # In a name, as outside it.
    assert_parse_error('\\p{\\x{110000}L}', 'code point is out of range', offset: 6, length: 6)
    assert_parse_error('(?<a\\u{110000}>.)', 'code point is out of range', offset: 7, length: 6)
    assert_parse_error('(?<a\\x{FFFF}>.)', 'invalid code point', offset: 7, length: 4, encoding: Naraku::Encoding::SHIFT_JIS)
    assert_parse_error('\x{}', 'empty braces of escape sequence', offset: 0, length: 4)
    assert_parse_error('\x{41', 'unterminated escape sequence of codes', offset: 0, length: 3)
    assert_parse_error('a\x{41 42', 'unterminated escape sequence of codes', offset: 1, length: 3)
    assert_parse_error('\x{4G}', 'invalid hexadecimal digit in escape sequence', offset: 4, length: 1)
    assert_parse_error('\x{123456789}', 'code point is out of range', offset: 3, length: 9)
    assert_parse_error('\x{FFFF}', 'invalid code point', offset: 3, length: 4, encoding: Naraku::Encoding::SHIFT_JIS)
    assert_parse_error('\x{100}', 'code point is out of range', offset: 3, length: 3, encoding: Naraku::Encoding::ASCII_8BIT)
  end

  def test_char_prop_missing_brace
    result = parse('\p')
    assert_equal :literal, result[:type]
    assert_equal 'p', result[:buf]

    result = parse('\P')
    assert_equal :literal, result[:type]
    assert_equal 'P', result[:buf]
  end

  def test_char_prop_errors
    # Unclosed brace
    assert_parse_error('\p{Lu', 'unterminated character property', offset: 0, length: 3)
    # Empty property name
    assert_parse_error('\p{}', 'empty character property name', offset: 0, length: 4)
  end

  # ========================================================================
  #
  # Special nodes: grapheme cluster, keep, newline
  #
  # ========================================================================

  def test_grapheme_cluster
    result = parse('\X')
    assert_equal :grapheme_cluster, result[:type]
  end

  def test_keep
    result = parse('\K')
    assert_equal :keep, result[:type]
  end

  KEEP_IN_LOOKAROUND_MESSAGE = '\K cannot be used in a look-around, even through a call'

  # `\K` written in a look-around of any of the four kinds, with the span of
  # `\K`.
  def test_error_keep_in_lookaround
    assert_parse_error('(?=a\\K)b', KEEP_IN_LOOKAROUND_MESSAGE, offset: 4, length: 2)
    assert_parse_error('(?!a\\K)b', KEEP_IN_LOOKAROUND_MESSAGE, offset: 4, length: 2)
    assert_parse_error('(?<=a\\Kb)', KEEP_IN_LOOKAROUND_MESSAGE, offset: 5, length: 2)
    assert_parse_error('(?<!a\\K)b', KEEP_IN_LOOKAROUND_MESSAGE, offset: 5, length: 2)
    assert_parse_error('(?=a|\\K)', KEEP_IN_LOOKAROUND_MESSAGE, offset: 5, length: 2)
  end

  # `\K` in a group or a look-around in a look-around.
  def test_error_keep_in_nested_lookaround
    assert_parse_error('(?=a(?<=\\K))', KEEP_IN_LOOKAROUND_MESSAGE, offset: 8, length: 2)
    assert_parse_error('(?<!a(?=\\K))', KEEP_IN_LOOKAROUND_MESSAGE, offset: 8, length: 2)
    assert_parse_error('(?=(?:a|(b\\K)))', KEEP_IN_LOOKAROUND_MESSAGE, offset: 10, length: 2)
    assert_parse_error('(?<=(?<n>a\\K))', KEEP_IN_LOOKAROUND_MESSAGE, offset: 10, length: 2)
    assert_parse_error('(?!(?>(?i:\\K)))', KEEP_IN_LOOKAROUND_MESSAGE, offset: 10, length: 2)
    assert_parse_error('(?=(?i)a\\K)', KEEP_IN_LOOKAROUND_MESSAGE, offset: 8, length: 2)
    # After the inner look-around is closed, `\K` is still in the outer one.
    assert_parse_error('(?=(?=a)\\K)', KEEP_IN_LOOKAROUND_MESSAGE, offset: 8, length: 2)
  end

  def test_keep_outside_lookaround
    ['a\\Kb', '(?=a)\\Kb', '(?<=a)\\Kb', '(?!a)b\\K', '(?<!a)(?:b\\K)', '(a\\K)(?=b)', '(?>\\K)(?~\\K)'].each do |pattern|
      parse(pattern)
    end
  end

  def test_newline
    result = parse('\R')
    assert_equal :newline, result[:type]
  end

  # ========================================================================
  #
  # Quantifiers:
  #
  # ========================================================================

  # Greedy quantifiers:

  def test_quantifier_star_greedy
    result = parse('a*')
    assert_equal :quantifier, result[:type]
    assert_equal 0, result[:min]
    assert_equal false, result[:has_max]
    assert_nil result[:max]
    assert_equal :greedy, result[:quantifier_type]
    assert_equal :literal, result[:child][:type]
    assert_equal 'a', result[:child][:buf]
  end

  def test_quantifier_plus_greedy
    result = parse('a+')
    assert_equal :quantifier, result[:type]
    assert_equal 1, result[:min]
    assert_equal false, result[:has_max]
    assert_nil result[:max]
    assert_equal :greedy, result[:quantifier_type]
  end

  def test_quantifier_question_greedy
    result = parse('a?')
    assert_equal :quantifier, result[:type]
    assert_equal 0, result[:min]
    assert_equal true, result[:has_max]
    assert_equal 1, result[:max]
    assert_equal :greedy, result[:quantifier_type]
  end

  # Reluctant quantifiers:

  def test_quantifier_star_reluctant
    result = parse('a*?')
    assert_equal :quantifier, result[:type]
    assert_equal 0, result[:min]
    assert_equal false, result[:has_max]
    assert_nil result[:max]
    assert_equal :reluctant, result[:quantifier_type]
  end

  def test_quantifier_plus_reluctant
    result = parse('a+?')
    assert_equal :quantifier, result[:type]
    assert_equal 1, result[:min]
    assert_equal false, result[:has_max]
    assert_nil result[:max]
    assert_equal :reluctant, result[:quantifier_type]
  end

  def test_quantifier_question_reluctant
    result = parse('a??')
    assert_equal :quantifier, result[:type]
    assert_equal 0, result[:min]
    assert_equal true, result[:has_max]
    assert_equal 1, result[:max]
    assert_equal :reluctant, result[:quantifier_type]
  end

  # Possessive quantifiers:

  def test_quantifier_star_possessive
    result = parse('a*+')
    assert_equal :quantifier, result[:type]
    assert_equal 0, result[:min]
    assert_equal false, result[:has_max]
    assert_nil result[:max]
    assert_equal :possessive, result[:quantifier_type]
  end

  def test_quantifier_plus_possessive
    result = parse('a++')
    assert_equal :quantifier, result[:type]
    assert_equal 1, result[:min]
    assert_equal false, result[:has_max]
    assert_nil result[:max]
    assert_equal :possessive, result[:quantifier_type]
  end

  def test_quantifier_question_possessive
    result = parse('a?+')
    assert_equal :quantifier, result[:type]
    assert_equal 0, result[:min]
    assert_equal true, result[:has_max]
    assert_equal 1, result[:max]
    assert_equal :possessive, result[:quantifier_type]
  end

  # Intervals:

  def test_quantifier_interval_exact
    result = parse('a{3}')
    assert_equal :quantifier, result[:type]
    assert_equal 3, result[:min]
    assert_equal true, result[:has_max]
    assert_equal 3, result[:max]
    assert_equal :greedy, result[:quantifier_type]
  end

  def test_quantifier_interval_min_max
    result = parse('a{2,5}')
    assert_equal :quantifier, result[:type]
    assert_equal 2, result[:min]
    assert_equal true, result[:has_max]
    assert_equal 5, result[:max]
    assert_equal :greedy, result[:quantifier_type]
  end

  def test_quantifier_interval_min_only
    result = parse('a{2,}')
    assert_equal :quantifier, result[:type]
    assert_equal 2, result[:min]
    assert_equal false, result[:has_max]
    assert_nil result[:max]
    assert_equal :greedy, result[:quantifier_type]
  end

  def test_quantifier_interval_max_only
    result = parse('a{,5}')
    assert_equal :quantifier, result[:type]
    assert_equal 0, result[:min]
    assert_equal true, result[:has_max]
    assert_equal 5, result[:max]
    assert_equal :greedy, result[:quantifier_type]
  end

  def test_quantifier_interval_reluctant
    result = parse('a{2,5}?')
    assert_equal :quantifier, result[:type]
    assert_equal 2, result[:min]
    assert_equal true, result[:has_max]
    assert_equal 5, result[:max]
    assert_equal :reluctant, result[:quantifier_type]
  end

  # A `+` after an interval repeats the interval again, as in Ruby: it is a
  # possessive mark only under `(*possessive_intervals)`.
  def test_quantifier_interval_plus_repeats
    result = parse('a{2,5}+')
    assert_equal :quantifier, result[:type]
    assert_equal 1, result[:min]
    assert_equal false, result[:has_max]
    assert_equal :greedy, result[:quantifier_type]
    child = result[:child]
    assert_equal :quantifier, child[:type]
    assert_equal 2, child[:min]
    assert_equal 5, child[:max]
    assert_equal :greedy, child[:quantifier_type]

    # The `?` and `+` after that `+` are the marks of its kind.
    assert_equal :reluctant, parse('a{2,5}+?')[:quantifier_type]
    assert_equal :possessive, parse('a{2}++')[:quantifier_type]
    assert_equal :greedy, parse('a{2}++')[:child][:quantifier_type]
  end

  def test_quantifier_interval_possessive
    [
      parse('a{2,5}+', possessive_intervals: true),
      parse('(*possessive_intervals)a{2,5}+'),
    ].each do |result|
      assert_equal :quantifier, result[:type]
      assert_equal 2, result[:min]
      assert_equal true, result[:has_max]
      assert_equal 5, result[:max]
      assert_equal :possessive, result[:quantifier_type]
    end
    %w[a{2}+ a{2,}+ a{,5}+].each do |pattern|
      assert_equal :possessive, parse(pattern, possessive_intervals: true)[:quantifier_type], pattern
    end

    # The switch where the interval is written decides.
    assert_equal :greedy, parse('(*possessive_intervals=off)a{2,5}+', possessive_intervals: true)[:quantifier_type]
    assert_equal :greedy, parse('(?:(*possessive_intervals)a)a{2,5}+')[:children][1][:quantifier_type]
  end

  def test_quantifier_interval_exact_not_reluctant
    # `{n}` does not allow reluctant modifier, so `?` becomes a separate quantifier.
    result = parse('a{3}?')
    assert_equal :quantifier, result[:type]
    assert_equal 0, result[:min]
    assert_equal true, result[:has_max]
    assert_equal 1, result[:max]
    child = result[:child]
    assert_equal :quantifier, child[:type]
    assert_equal 3, child[:min]
    assert_equal true, child[:has_max]
    assert_equal 3, child[:max]
  end

  # Incomplete intervals (treated as literals):

  def test_incomplete_interval_brace_only
    result = parse('a{')
    assert_equal :literal, result[:type]
    assert_equal 'a{', result[:buf]
  end

  def test_incomplete_interval_no_closing_brace
    result = parse('a{3')
    assert_equal :literal, result[:type]
    assert_equal 'a{3', result[:buf]
  end

  def test_incomplete_interval_comma_no_close
    result = parse('a{2,5')
    assert_equal :literal, result[:type]
    assert_equal 'a{2,5', result[:buf]
  end

  def test_incomplete_interval_with_numbers_out_of_order
    # Without the closing brace, it is not a quantifier, so the order of the
    # numbers does not matter.
    result = parse('a{2,1x')
    assert_equal :literal, result[:type]
    assert_equal 'a{2,1x', result[:buf]

    result = parse('a{2,1')
    assert_equal :literal, result[:type]
    assert_equal 'a{2,1', result[:buf]
  end

  # Quantifier on non-literal:

  def test_quantifier_on_dot
    result = parse('.*')
    assert_equal :quantifier, result[:type]
    assert_equal :dot, result[:child][:type]
  end

  def test_quantifier_on_char_type
    result = parse('\d+')
    assert_equal :quantifier, result[:type]
    assert_equal :char_type, result[:child][:type]
    assert_equal :digit, result[:child][:char_type]
  end

  def test_quantifier_nothing_to_repeat
    assert_parse_error('*', 'nothing to repeat', offset: 0, length: 1)
    assert_parse_error('+', 'nothing to repeat', offset: 0, length: 1)
    assert_parse_error('?', 'nothing to repeat', offset: 0, length: 1)
    assert_parse_error('{1}', 'nothing to repeat', offset: 0, length: 3)
  end

  # An anchor or a lookaround can be repeated, except under
  # `(*strict_assertion_quantifiers)`.
  def test_quantifier_on_assertion
    ['^*', '$?', '\\b+', '\\A{2}', '(?=a)*', '(?<!a)+', '(?:^)*', '(?=(a))?', '^**'].each do |pattern|
      assert_equal :quantifier, parse(pattern)[:type], pattern
    end
    assert_equal :assertion, parse('(?=(a))?')[:child][:type]
  end

  def test_quantifier_on_assertion_under_strict_assertion_quantifiers
    msg = 'an anchor or a look-around cannot be repeated'
    assert_parse_error('^*', msg, offset: 1, length: 1, strict_assertion_quantifiers: true)
    assert_parse_error('$?', msg, offset: 1, length: 1, strict_assertion_quantifiers: true)
    assert_parse_error('\\b+', msg, offset: 2, length: 1, strict_assertion_quantifiers: true)
    assert_parse_error('\\A{2}', msg, offset: 2, length: 3, strict_assertion_quantifiers: true)
    assert_parse_error('(?=a)*', msg, offset: 5, length: 1, strict_assertion_quantifiers: true)
    assert_parse_error('(?<!a)+', msg, offset: 6, length: 1, strict_assertion_quantifiers: true)
    assert_parse_error('(*strict_assertion_quantifiers)^*', msg, offset: 32, length: 1)
    # Only the first quantifier is on the assertion.
    assert_parse_error('^**', msg, offset: 1, length: 1, strict_assertion_quantifiers: true)

    # A non-capturing group around an assertion does not change it.
    assert_parse_error('(?:^)*', msg, offset: 5, length: 1, strict_assertion_quantifiers: true)
    assert_parse_error('(?:(?i:^))?', msg, offset: 10, length: 1, strict_assertion_quantifiers: true)

    # A group containing more than an assertion can be repeated.
    assert_equal :quantifier, parse('(?:^a)*', strict_assertion_quantifiers: true)[:type]
    assert_equal :quantifier, parse('(^)*', strict_assertion_quantifiers: true)[:type]

    # The switch where the quantifier is decides.
    assert_equal :quantifier, parse('(?:(*strict_assertion_quantifiers)^)*')[:type]
    assert_equal :quantifier, parse('(*strict_assertion_quantifiers=off)^*', strict_assertion_quantifiers: true)[:type]
    assert_parse_error('(?:(*strict_assertion_quantifiers)^*)', msg, offset: 35, length: 1)
  end

  def test_warning_for_redundant_nested_quantifiers
    # The quantifier on the quantifier (`offset` and `length`), in non-capturing
    # groups or not.
    {
      'a?*' => [2, 1],
      '(?:a?)?' => [6, 1],
      '(?:a+)?' => [6, 1],
      '(?:a*)*' => [6, 1],
      '(?:a?)*' => [6, 1],
      '(?:a??)*' => [7, 1],
      '(?:a*?)*' => [7, 1],
      '(?:a+?)+?' => [7, 2],
      '(?:a*)??' => [6, 2],
      '(?:(?:a?))*' => [10, 1],
      '(?i:a?)*' => [7, 1],
      '(?:(*strict_escapes)a?)*' => [23, 1],
      'a{0,1}+' => [6, 1],
      'a{,1}{1,}' => [5, 4],
      '(?:a{0,1}){0,1}' => [10, 5],
      '(?:a?)++' => [6, 2],
      '(?:a?)*+' => [6, 2],
    }.each do |pattern, (offset, length)|
      warnings = collect_parse_warnings(pattern)
      assert_equal [{ message: 'redundant nested repeat operator', offset:, length: }],
                   warnings.map { it.slice(:message, :offset, :length) }, pattern
    end
    assert_equal 2, collect_parse_warnings('a?**').length

    # The five pairs that try the matches in an order no quantifier does.
    %w[(?:a?)+? (?:a+)?? (?:a+?)? (?:a+?)* (?:a+?)+].each do |pattern|
      assert_equal [], collect_parse_warnings(pattern), pattern
    end
    # The other quantifiers, the groups between, and more than a quantifier.
    ['(?:a?){2}', '(?:a{2})*', '(?:a*){2,3}', '(a?)?', '(?<n>a?)*', '(?>a?)?', '(?=a?)*',
     '(?:a?+)*', 'a?+*', '(?:a?|b)*', '(?:a?b)*', '(?:a?)', '(*possessive_intervals)a{0,1}+'].each do |pattern|
      assert_equal [], collect_parse_warnings(pattern), pattern
    end
  end

  def test_quantifier_error_too_large_number
    # The limit itself is accepted, as in Onigmo.
    result = parse('a{100000}')
    assert_equal :quantifier, result[:type]
    assert_equal 100_000, result[:min]
    assert_equal 100_000, result[:max]
    assert_parse_error('a{100001}', 'number in quantifier is too large', offset: 2, length: 6)
    # The span is all the digits, also after the place where the number overflows.
    assert_parse_error('a{99999999999}', 'number in quantifier is too large', offset: 2, length: 11)
    assert_parse_error('a{1,99999999999}', 'number in quantifier is too large', offset: 4, length: 11)
  end

  def test_quantifier_error_too_large_number_with_custom_limit
    assert_parse_error(
      'a{11}',
      'number in quantifier is too large',
      offset: 2,
      length: 2,
      max_interval_bound_limit: 10
    )
  end

  def test_quantifier_error_numbers_out_of_order
    assert_parse_error('a{2,1}', 'numbers in quantifier are out of order', offset: 1, length: 5)
  end

  # ========================================================================
  #
  # Concatenation:
  #
  # ========================================================================

  def test_concat_two_elements
    result = parse('a.')
    assert_equal :concat, result[:type]
    assert_equal 2, result[:children].length
    assert_equal :literal, result[:children][0][:type]
    assert_equal 'a', result[:children][0][:buf]
    assert_equal :dot, result[:children][1][:type]
  end

  def test_concat_three_elements
    result = parse('a.b')
    assert_equal :concat, result[:type]
    assert_equal 3, result[:children].length
    assert_equal :literal, result[:children][0][:type]
    assert_equal 'a', result[:children][0][:buf]
    assert_equal :dot, result[:children][1][:type]
    assert_equal :literal, result[:children][2][:type]
    assert_equal 'b', result[:children][2][:buf]
  end

  def test_concat_literal_merging
    result = parse('ab.cd')
    assert_equal :concat, result[:type]
    assert_equal 3, result[:children].length
    assert_equal :literal, result[:children][0][:type]
    assert_equal 'ab', result[:children][0][:buf]
    assert_equal :dot, result[:children][1][:type]
    assert_equal :literal, result[:children][2][:type]
    assert_equal 'cd', result[:children][2][:buf]
  end

  def test_concat_with_quantifier
    result = parse('ab*c')
    assert_equal :concat, result[:type]
    assert_equal 3, result[:children].length
    assert_equal :literal, result[:children][0][:type]
    assert_equal 'a', result[:children][0][:buf]
    assert_equal :quantifier, result[:children][1][:type]
    assert_equal :literal, result[:children][2][:type]
    assert_equal 'c', result[:children][2][:buf]
  end

  # ========================================================================
  #
  # Alternation:
  #
  # ========================================================================

  def test_alt_two_branches
    result = parse('a|b')
    assert_equal :alt, result[:type]
    assert_equal 2, result[:children].length
    assert_equal :literal, result[:children][0][:type]
    assert_equal 'a', result[:children][0][:buf]
    assert_equal :literal, result[:children][1][:type]
    assert_equal 'b', result[:children][1][:buf]
  end

  def test_alt_three_branches
    result = parse('a|b|c')
    assert_equal :alt, result[:type]
    assert_equal 3, result[:children].length
    assert_equal :literal, result[:children][0][:type]
    assert_equal :literal, result[:children][1][:type]
    assert_equal :literal, result[:children][2][:type]
  end

  def test_alt_with_empty_left
    result = parse('|a')
    assert_equal :alt, result[:type]
    assert_equal 2, result[:children].length
    assert_equal :concat, result[:children][0][:type]
    assert_equal [], result[:children][0][:children]
    assert_equal :literal, result[:children][1][:type]
  end

  def test_alt_with_empty_right
    result = parse('a|')
    assert_equal :alt, result[:type]
    assert_equal 2, result[:children].length
    assert_equal :literal, result[:children][0][:type]
    assert_equal :concat, result[:children][1][:type]
    assert_equal [], result[:children][1][:children]
  end

  def test_alt_both_empty
    result = parse('|')
    assert_equal :alt, result[:type]
    assert_equal 2, result[:children].length
    assert_equal :concat, result[:children][0][:type]
    assert_equal :concat, result[:children][1][:type]
  end

  def test_alt_with_concat
    result = parse('ab|cd')
    assert_equal :alt, result[:type]
    assert_equal 2, result[:children].length
    assert_equal :literal, result[:children][0][:type]
    assert_equal 'ab', result[:children][0][:buf]
    assert_equal :literal, result[:children][1][:type]
    assert_equal 'cd', result[:children][1][:buf]
  end

  def test_node_span_for_alt
    result = parse('a|bc')
    assert_equal :alt, result[:type]
    assert_equal 0, result[:span_offset]
    assert_equal 4, result[:span_length]

    left = result[:children][0]
    assert_equal 0, left[:span_offset]
    assert_equal 1, left[:span_length]

    right = result[:children][1]
    assert_equal 2, right[:span_offset]
    assert_equal 2, right[:span_length]
  end

  # ========================================================================
  #
  # Extended mode:
  #
  # ========================================================================

  def test_extended_mode_ignores_spaces
    result = parse('a b', is_extended_mode: true)
    assert_equal :literal, result[:type]
    assert_equal 'ab', result[:buf]
  end

  def test_extended_mode_ignores_tabs
    result = parse("a\tb", is_extended_mode: true)
    assert_equal :literal, result[:type]
    assert_equal 'ab', result[:buf]
  end

  def test_extended_mode_ignores_newlines
    result = parse("a\nb", is_extended_mode: true)
    assert_equal :literal, result[:type]
    assert_equal 'ab', result[:buf]
  end

  def test_extended_mode_ignores_comments
    result = parse("a# comment\nb", is_extended_mode: true)
    assert_equal :literal, result[:type]
    assert_equal 'ab', result[:buf]
  end

  def test_non_extended_mode_preserves_spaces
    result = parse('a b')
    assert_equal :literal, result[:type]
    assert_equal 'a b', result[:buf]
  end

  def test_non_extended_mode_hash_is_literal
    result = parse('a#b')
    assert_equal :literal, result[:type]
    assert_equal 'a#b', result[:buf]
  end

  # ========================================================================
  #
  # Parser options:
  #
  # ========================================================================

  def test_ignore_case_flag_on_literal
    result = parse('a', is_ignore_case: true)
    assert_equal :literal, result[:type]
    assert_equal true, result[:is_ignore_case]
  end

  def test_ignore_case_flag_off_on_literal
    result = parse('a')
    assert_equal :literal, result[:type]
    assert_equal false, result[:is_ignore_case]
  end

  def test_dot_allows_newline_flag
    result = parse('.', dot_allows_newline: true)
    assert_equal :dot, result[:type]
    assert_equal true, result[:allows_newline]
  end

  def test_dot_disallows_newline_flag
    result = parse('.')
    assert_equal :dot, result[:type]
    assert_equal false, result[:allows_newline]
  end

  # ========================================================================
  #
  # Groups:
  #
  # ========================================================================

  def test_group_capturing
    result = parse('(a)')
    assert_equal :capture, result[:type]
    assert_equal 1, result[:capture_num]
    assert_equal :literal, result[:child][:type]
    assert_equal 'a', result[:child][:buf]
  end

  def test_group_nested
    result = parse('(a(b))')
    assert_equal :capture, result[:type]
    assert_equal 1, result[:capture_num]

    child = result[:child]
    assert_equal :concat, child[:type]
    assert_equal 2, child[:children].length
    assert_equal :literal, child[:children][0][:type]
    assert_equal 'a', child[:children][0][:buf]

    inner_group = child[:children][1]
    assert_equal :capture, inner_group[:type]
    assert_equal 2, inner_group[:capture_num]
    assert_equal 'b', inner_group[:child][:buf]
  end

  def test_group_non_capturing
    result = parse('(?:a)')
    assert_equal :group, result[:type]
    assert_equal :literal, result[:child][:type]
    assert_equal 'a', result[:child][:buf]
  end

  def test_group_inline_options
    result = parse('(?i:a)a')
    assert_equal :concat, result[:type]
    assert_equal 2, result[:children].length

    group = result[:children][0]
    assert_equal :group, group[:type]
    assert_equal :literal, group[:child][:type]
    assert_equal true, group[:child][:is_ignore_case]

    literal = result[:children][1]
    assert_equal :literal, literal[:type]
    assert_equal 'a', literal[:buf]
    assert_equal false, literal[:is_ignore_case]
  end

  def test_group_inline_option_v_and_capital_i_are_removed
    assert_parse_error('(?v:a)', 'undefined group option', offset: 2, length: 1)
    assert_parse_error('(?I:a)', 'undefined group option', offset: 2, length: 1)
    assert_parse_error('(?i-v:a)', 'undefined group option', offset: 4, length: 1)
  end

  def case_fold_of(pattern, **) = parse(pattern, **)[:case_fold]

  def test_case_fold_switch_selects_mode
    assert_equal Naraku::CaseFold.new(mode: :simple), case_fold_of('(*case_fold=simple)a')
    assert_equal Naraku::CaseFold::DEFAULT, case_fold_of('(*case_fold=full)a')
    assert_equal Naraku::CaseFold::DEFAULT, case_fold_of('(*case_fold=simple)(*case_fold=full)a')
  end

  def test_case_fold_locale_switch_selects_locale
    assert_equal :turkic, case_fold_of('(*case_fold_locale=tr)a').locale
    assert_equal :turkic, case_fold_of('(*case_fold_locale=az)a').locale
    assert_equal :lithuanian, case_fold_of('(*case_fold_locale=lt)a').locale
    assert_equal :ascii, case_fold_of('(*case_fold_locale=ascii)a').locale
    assert_equal :none, case_fold_of('(*case_fold_locale=tr)(*case_fold_locale=none)a').locale
    assert_equal Naraku::CaseFold.new(mode: :simple, locale: :ascii),
                 case_fold_of('(*case_fold=simple)(*case_fold_locale=ascii)a')
  end

  # The switches of a group replace the outer ones until its end.
  def test_case_fold_switches_of_inner_group_replace_outer
    result = parse('(*case_fold_locale=tr)(?:(*case_fold_locale=ascii)(*case_fold=simple)a)b')
    assert_equal Naraku::CaseFold.new(mode: :simple, locale: :ascii), result[:children][0][:child][:case_fold]
    assert_equal Naraku::CaseFold.new(locale: :turkic), result[:children][1][:case_fold]
  end

  # A switch in the pattern overrides the option.
  def test_case_fold_switches_override_option
    simple_turkic = Naraku::CaseFold.new(mode: :simple, locale: :turkic)
    assert_equal simple_turkic, case_fold_of('a', case_fold: simple_turkic)
    assert_equal Naraku::CaseFold.new(locale: :turkic), case_fold_of('(*case_fold=full)a', case_fold: simple_turkic)
    assert_equal Naraku::CaseFold.new(mode: :simple), case_fold_of('(*case_fold_locale=none)a', case_fold: simple_turkic)
  end

  def test_case_fold_letters_are_not_group_options
    %w[S F A T L D].each do |letter|
      assert_parse_error("(?i#{letter}:a)", 'undefined group option', offset: 3, length: 1)
      assert_parse_error("(?-#{letter}:a)", 'undefined group option', offset: 3, length: 1)
    end
  end

  def test_error_invalid_case_fold_switch_value
    assert_parse_error('(*case_fold)', 'invalid switch value', offset: 2, length: 9)
    assert_parse_error('(*case_fold=off)', 'invalid switch value', offset: 12, length: 3)
    assert_parse_error('(*case_fold=Simple)', 'invalid switch value', offset: 12, length: 6)
    assert_parse_error('(*case_fold=none)', 'invalid switch value', offset: 12, length: 4)
    assert_parse_error('(*case_fold_locale)', 'invalid switch value', offset: 2, length: 16)
    assert_parse_error('(*case_fold_locale=off)', 'invalid switch value', offset: 19, length: 3)
    assert_parse_error('(*case_fold_locale=turkic)', 'invalid switch value', offset: 19, length: 6)
    assert_parse_error('(*case_fold_locale=)', 'invalid switch value', offset: 19, length: 0)
    assert_parse_error('(*class_sets=simple)', 'invalid switch value', offset: 13, length: 6)
  end

  # The Lithuanian locale of the case folding is the same as no locale.
  def test_case_fold_locale_lithuanian_folds_by_default
    utf8 = Naraku::Encoding::UTF_8
    simple = Naraku::CaseFold.new(mode: :simple)
    simple_lithuanian = Naraku::CaseFold.new(mode: :simple, locale: :lithuanian)
    lithuanian = Naraku::CaseFold.new(locale: :lithuanian)
    assert_equal utf8.fold(0x49, simple), utf8.fold(0x49, simple_lithuanian)
    assert_equal utf8.unfold([0x69], simple), utf8.unfold([0x69], simple_lithuanian)
    assert_equal utf8.fold(0x49), utf8.fold(0x49, lithuanian)
    assert_equal utf8.unfold([0x69]), utf8.unfold([0x69], lithuanian)
  end

  # A name of `\p{...}` is looked up (after parsing) by the charset of its
  # place: in Shift_JIS, `\p{Lu}` names a property only with the consistent
  # charset.
  def test_consistent_charset_switch_allows_more_properties
    sjis = Naraku::Encoding::SHIFT_JIS
    allowed = lambda do |pattern, **options|
      node = parse(pattern, encoding: sjis, **options)
      node = node[:children].last if node[:type] == :concat
      node = node[:child] if node[:type] == :group
      mode = Naraku::Encoding::MODES.fetch(node[:charset_mode])
      err, = Naraku::Internal.lookup_prop_name(sjis, mode, false, false, node[:name])
      err == Naraku::C::SUCCESS
    end
    assert allowed.call('(*unicode_consistent)\\p{Lu}')
    assert allowed.call('(?:(*unicode_consistent)\\p{Hiragana})')
    assert allowed.call('\\p{Lu}', unicode_consistent: true)
    refute allowed.call('\\p{Lu}')
    refute allowed.call('(?:(*unicode_consistent)a)\\p{Lu}')
    refute allowed.call('(*unicode_consistent=off)\\p{Lu}', unicode_consistent: true)
  end

  # The nodes that read characters have the charset of their position.
  def test_unicode_consistent_charset_mode_of_nodes
    ['a', '[a]', '\\w', '\\p{Alpha}', '\\X', '\\b', '(*grapheme_cluster_boundaries)\\y'].each do |atom|
      assert_equal :compat, parse(atom)[:charset_mode], atom
      assert_equal :consistent, parse("(*unicode_consistent)#{atom}")[:charset_mode], atom
      assert_equal :consistent, parse(atom, unicode_consistent: true)[:charset_mode], atom
    end
    result = parse('(a)(?:(*unicode_consistent)\\1)\\1')
    assert_equal %i[consistent compat], [result[:children][1][:child][:charset_mode], result[:children][2][:charset_mode]]
  end

  def test_switch_at_head_of_pattern
    result = parse('(*class_sets)[a]')
    assert_equal :char_class, result[:type]
    assert_equal true, result[:class_sets]
    assert_equal false, parse('[a]')[:class_sets]
    assert_equal true, parse('[a]', class_sets: true)[:class_sets]
    assert_equal false, parse('(*class_sets=off)[a]', class_sets: true)[:class_sets]
  end

  # `(*string_escapes)` is a switch as `(*class_sets)`, of the character
  # classes, the properties and the names of characters, at the head of the
  # pattern or of a group, and an option.
  def test_switch_string_escapes
    assert_equal [false, false], parse('[a]').values_at(:string_escapes, :class_sets)
    assert_equal [true, false], parse('(*string_escapes)[a]').values_at(:string_escapes, :class_sets)
    assert_equal true, parse('[a]', string_escapes: true)[:string_escapes]
    assert_equal false, parse('(*string_escapes=off)[a]', string_escapes: true)[:string_escapes]
    assert_equal true, parse('(*string_escapes)\p{L}')[:string_escapes]
    assert_equal true, parse('(*character_names)(*string_escapes)\N{LATIN SMALL LETTER A}')[:string_escapes]
    result = parse('(*string_escapes)(?:(*string_escapes=off)[a])[b]')
    assert_equal([false, true], result[:children].map { (it[:child] || it)[:string_escapes] })
    assert_parse_error('a(*string_escapes)', MISPLACED_SWITCH, offset: 1, length: 17)
    assert_parse_error('(*string_escapes=on)', 'invalid switch value', offset: 17, length: 2)
    assert_parse_error('(**string_escapes)', 'switch in the wrong form: `(*name)` for the specification, ' \
                                             '`(**name)` for the implementation', offset: 3, length: 14)
  end

  def test_switches_in_a_row
    result = parse('(*class_sets)(*strict_escapes)(*unicode_consistent)[a]')
    assert_equal true, result[:class_sets]
    result = parse('(*class_sets)(*class_sets=off)[a]')
    assert_equal false, result[:class_sets]
  end

  def test_switch_at_head_of_group_lasts_until_its_end
    result = parse('a(?:(*class_sets)[b]|[c])[d]')
    group = result[:children][1]
    alt = group[:child]
    assert_equal :alt, alt[:type]
    assert_equal([true, true], alt[:children].map { it[:class_sets] })
    assert_equal false, result[:children][2][:class_sets]
  end

  def test_switch_at_head_of_any_group
    %w[( (?: (?<n> (?= (?! (?<= (?<! (?> (?~ (?i: (?(1)].each do |open|
      prefix = open.start_with?('(?(') ? '(x)' : ''
      pattern = "#{prefix}#{open}(*class_sets)[a])[b]"
      result = parse(pattern)
      assert_equal false, result[:children].last[:class_sets], pattern
    end
  end

  def test_switch_in_conditional_covers_both_branches
    result = parse('(x)(?(1)(*class_sets)[a]|[b])')
    conditional = result[:children][1]
    assert_equal true, conditional[:yes_child][:class_sets]
    assert_equal true, conditional[:no_child][:class_sets]
  end

  def test_switch_before_standalone_option
    result = parse('(*class_sets)(?i)[a]')
    assert_equal true, result[:child][:class_sets]
    assert_equal true, result[:child][:is_ignore_case]
  end

  def test_switch_after_ignored_spaces_and_comments_under_x
    result = parse("\n  (*class_sets)  # comment\n  [a]\n", is_extended_mode: true)
    assert_equal true, result[:class_sets]
    assert_equal true, parse('(?x: (?#c) (*class_sets) [a])')[:child][:class_sets]
  end

  MISPLACED_SWITCH = 'misplaced switch: a feature switch goes at the head of the pattern or a group; ' \
                     'a limit or a `(**name)` setting only at the head of the whole pattern'

  def test_error_misplaced_switch
    assert_parse_error('a(*class_sets)', MISPLACED_SWITCH, offset: 1, length: 13)
    assert_parse_error('(?:b|(*class_sets)c)', MISPLACED_SWITCH, offset: 5, length: 13)
    assert_parse_error('b|(*class_sets)c', MISPLACED_SWITCH, offset: 2, length: 13)
    assert_parse_error('(?i)(*class_sets)a', MISPLACED_SWITCH, offset: 4, length: 13)
    assert_parse_error('(x)(?(1)a|(*class_sets)b)', MISPLACED_SWITCH, offset: 10, length: 13)
  end

  def test_space_inside_switch_open_is_not_a_switch
    assert_parse_error('( *class_sets)', 'nothing to repeat', offset: 2, length: 1, is_extended_mode: true)
  end

  def test_error_undefined_switch
    assert_parse_error('(*foo)', 'undefined switch', offset: 2, length: 3)
    assert_parse_error('(*UTF)', 'undefined switch', offset: 2, length: 3)
    assert_parse_error('(*CLASS_SETS)', 'undefined switch', offset: 2, length: 10)
    assert_parse_error('(*)', 'undefined switch', offset: 2, length: 0)
    assert_parse_error('(*foo=off)', 'undefined switch', offset: 2, length: 3)
  end

  def test_error_invalid_switch_value
    assert_parse_error('(*class_sets=on)', 'invalid switch value', offset: 13, length: 2)
    assert_parse_error('(*class_sets=)', 'invalid switch value', offset: 13, length: 0)
    assert_parse_error('(*class_sets=off=off)', 'invalid switch value', offset: 13, length: 7)
  end

  def test_error_unterminated_switch
    assert_parse_error('(*class_sets', 'unterminated switch', offset: 0, length: 2)
    assert_parse_error('(*', 'unterminated switch', offset: 0, length: 2)
  end

  # ========================================================================
  #
  # Execution settings:
  #
  # ========================================================================

  # The limits of reading a pattern and of the matchings, whose switches have
  # the names of their fields (but `(*timeout=...)` of `match_timeout_ns`):
  # the switches of the specification, `(*name=...)`, and the settings of the
  # implementation, `(**name=...)`; and the settings of the implementation
  # without a value.
  UINT32_LIMITS = %i[max_interval_bound max_parse_depth].freeze
  SIZE_LIMITS = %i[max_parse_arena_size max_parse_stack_size max_nfa_size max_match_stack_size max_memo_table_size
                   max_dfa_cache_size].freeze
  IMPLEMENTATION_FLAGS = %i[no_backtrack must_be_memoizable].freeze
  UINT32_MAX = (1 << 32) - 1
  SIZE_MAX = (1 << (8 * [0].pack('J').bytesize)) - 1

  # The switch of the limit `field` of `value`.
  def limit_switch(field, value)
    SIZE_LIMITS.include?(field) ? "(**#{field}=#{value})" : "(*#{field}=#{value})"
  end

  # The execution settings written at the head of `pattern` (by the names of
  # the fields). Also checks that the light parser decides the same.
  def execution_settings_of(pattern, **)
    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, pattern, **)
    parser.parse
    assert_light_parser_agrees(pattern, **)
    parser.execution_settings
  end

  def test_setting_switches_are_recorded
    assert_equal({}, execution_settings_of('a'))
    assert_equal({}, execution_settings_of('(*class_sets)a'))
    (UINT32_LIMITS + SIZE_LIMITS).each do |field|
      assert_equal({ field => 123_456 }, execution_settings_of("#{limit_switch(field, 123_456)}a"), field)
    end
    assert_equal({ match_timeout_ns: 2_000_000_000 }, execution_settings_of('(*timeout=2)a'))
    IMPLEMENTATION_FLAGS.each do |name|
      assert_equal({ name => true }, execution_settings_of("(**#{name})a"), name)

      # All the settings, with one of the flags (they cannot be used together).
      all = (UINT32_LIMITS + SIZE_LIMITS).to_h { [it, 1_000_000] }.merge(match_timeout_ns: 1_000_000_000)
      all.merge!(name => true, memo_table: :keep_all)
      head = (UINT32_LIMITS + SIZE_LIMITS).map { limit_switch(it, 1_000_000) }.join
      head += "(**#{name})(**memo_table=keep_all)"
      assert_equal all, execution_settings_of("#{head}(*timeout=1)a"), name
    end
  end

  # The value is decimal digits; 0 is a limit too (but not for the timeout).
  def test_limit_switch_values
    assert_equal({ max_parse_depth: 7 }, execution_settings_of('(*max_parse_depth=007)a'))
    assert_equal({ max_parse_depth: 0 }, execution_settings_of('(*max_parse_depth=0)ab*'))
    prefix = '(*max_parse_depth=0)'
    assert_parse_error("#{prefix}(a)", 'parse depth limit exceeded', offset: prefix.size, length: 1)
    prefix = '(*max_interval_bound=0)'
    assert_equal({ max_interval_bound: 0 }, execution_settings_of("#{prefix}a{0}"))
    assert_parse_error("#{prefix}a{1}", 'number in quantifier is too large', offset: prefix.size + 2, length: 1)
    assert_equal({ max_memo_table_size: 0 }, execution_settings_of('(**max_memo_table_size=0)a'))
  end

  # The values up to the largest of the type of the field.
  def test_limit_switch_values_within_types
    UINT32_LIMITS.each do |field|
      head = "(*#{field}="
      assert_equal({ field => UINT32_MAX }, execution_settings_of("#{head}#{UINT32_MAX})a"), field)
      assert_parse_error("#{head}#{UINT32_MAX + 1})a", 'invalid switch value', offset: head.size, length: 10)
    end
    SIZE_LIMITS.each do |field|
      head = "(**#{field}="
      assert_equal({ field => SIZE_MAX }, execution_settings_of("#{head}#{SIZE_MAX})a"), field)
      value = (SIZE_MAX + 1).to_s
      assert_parse_error("#{head}#{value})a", 'invalid switch value', offset: head.size, length: value.size)
    end
    # Any number of digits.
    head = '(*max_parse_depth='
    assert_parse_error("#{head}#{'9' * 100})a", 'invalid switch value', offset: head.size, length: 100)
  end

  def test_limit_switches_lower_limits_of_parsing
    prefix = '(*max_interval_bound=10)'
    assert_equal 10, parse("#{prefix}a{10}")[:min]
    assert_parse_error("#{prefix}a{11}", 'number in quantifier is too large', offset: prefix.size + 2, length: 2)
    prefix = '(*max_parse_depth=1)'
    assert_equal :concat, parse("#{prefix}a(b)")[:type]
    assert_parse_error("#{prefix}a(b(c))", 'parse depth limit exceeded', offset: prefix.size + 3, length: 1)
  end

  # The stack counts from where parsing begins, also without a limit of the
  # host. The light parser makes no tree, which the arena limits.
  def test_limit_switches_lower_limits_of_stack_and_arena
    nested = ('(' * 100) + (')' * 100)
    pattern = "(**max_parse_stack_size=1000)#{nested}"
    %i[parse parse_light].each do |method|
      parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, pattern)
      error = assert_raises(Naraku::ParseError) { parser.public_send(method) }
      assert_match(/\Astack limit exceeded/, error.message, method)
      assert_equal '(', pattern.byteslice(error.offset, error.length), method
    end
    assert_equal :capture, parse("(**max_parse_stack_size=1000000)#{nested}")[:type]

    alts = "#{'a|' * 1000}a"
    error = assert_raises(Naraku::ParseError) do
      Naraku::Parser.new(Naraku::Encoding::UTF_8, "(**max_parse_arena_size=4096)#{alts}").parse
    end
    assert_match(/\Amemory limit exceeded/, error.message)
    assert_equal :alt, parse("(**max_parse_arena_size=1000000)#{alts}")[:type]
  end

  # A limit switch only lowers the limit of the host: a value larger than the
  # host's is not an error, and the host's stays.
  def test_limit_switches_do_not_raise_limits_of_host
    message = 'parse depth limit exceeded'
    prefix = '(*max_parse_depth=1)'
    assert_parse_error("#{prefix}a(b(c))", message, offset: prefix.size + 3, length: 1, max_parse_depth_limit: 5)
    prefix = '(*max_parse_depth=100)'
    assert_equal({ max_parse_depth: 100 }, execution_settings_of("#{prefix}a(b)", max_parse_depth_limit: 1))
    assert_parse_error("#{prefix}a(b(c))", message, offset: prefix.size + 3, length: 1, max_parse_depth_limit: 1)

    prefix = "(*max_interval_bound=#{UINT32_MAX})"
    assert_parse_error("#{prefix}a{100001}", 'number in quantifier is too large', offset: prefix.size + 2, length: 6)

    # The limit of compiling, which the parser only keeps, is recorded as
    # written, whether the host's is smaller or larger.
    [100, 1 << 30].each do |limit|
      settings = execution_settings_of('(**max_nfa_size=4096)a', max_nfa_size_limit: limit)
      assert_equal({ max_nfa_size: 4096 }, settings, limit)
    end
  end

  # The limits that the parser keeps (`#limits`): those of the host, each
  # lowered by the one written at the head of the pattern; the limit of
  # compiling too, for the compiler.
  def test_limits_kept_by_the_parser
    defaults = {
      max_interval_bound: Naraku::Parser::DEFAULT_MAX_INTERVAL_BOUND,
      max_parse_depth: Naraku::Parser::DEFAULT_MAX_PARSE_DEPTH,
      max_parse_arena_size: Naraku::Parser::DEFAULT_MAX_PARSE_ARENA_SIZE,
      max_parse_stack_size: nil,
      max_nfa_size: Naraku::Parser::DEFAULT_MAX_NFA_SIZE,
    }
    assert_equal defaults, limits_of('a')
    assert_equal defaults.merge(max_parse_depth: 5, max_nfa_size: 100),
                 limits_of('a', max_parse_depth_limit: 5, max_nfa_size_limit: 100)
    head = '(*max_interval_bound=10)(*max_parse_depth=20)(**max_parse_arena_size=1000000)' \
           '(**max_parse_stack_size=1000000)(**max_nfa_size=4096)'
    lowered = { max_interval_bound: 10, max_parse_depth: 20, max_parse_arena_size: 1_000_000,
                max_parse_stack_size: 1_000_000, max_nfa_size: 4096 }
    assert_equal lowered, limits_of("#{head}a")
    # Not raised above the host's.
    assert_equal lowered.merge(max_parse_depth: 5, max_nfa_size: 100),
                 limits_of("#{head}a", max_parse_depth_limit: 5, max_nfa_size_limit: 100)
    # The light parser leaves them empty.
    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, "#{head}a")
    parser.parse_light
    assert_equal({}, parser.limits)
  end

  # The limits that the parser keeps after parsing `pattern`.
  def limits_of(pattern, **)
    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, pattern, **)
    parser.parse
    parser.limits
  end

  # The execution settings and the limits of `pattern` whose parse raises an
  # error, with the message of the error.
  def settings_and_limits_at_error(pattern)
    parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, pattern)
    error = assert_raises(Naraku::ParseError) { parser.parse }
    [error.message.lines.first.chomp, parser.execution_settings, parser.limits]
  end

  # When `#parse` raises, it keeps the execution settings and the limits read
  # up to the error, as C reads them after it.
  def test_settings_and_limits_read_up_to_error
    defaults = limits_of('a')

    # An error in the body, or of resolving the references: the whole head.
    message, settings, limits = settings_and_limits_at_error('(*max_parse_depth=20)(**no_backtrack)a)')
    assert_equal 'unmatched close parenthesis (at span 38...39)', message
    assert_equal({ max_parse_depth: 20, no_backtrack: true }, settings)
    assert_equal defaults.merge(max_parse_depth: 20), limits
    message, settings, limits = settings_and_limits_at_error('(*max_parse_depth=20)\\k<1>')
    assert_equal 'undefined group (at span 21...26)', message
    assert_equal({ max_parse_depth: 20 }, settings)
    assert_equal defaults.merge(max_parse_depth: 20), limits

    # An error in the head: the settings before it.
    message, settings, limits = settings_and_limits_at_error('(*max_interval_bound=10)(*max_parse_depth=x)a')
    assert_equal 'invalid switch value (at span 42...43)', message
    assert_equal({ max_interval_bound: 10 }, settings)
    assert_equal defaults.merge(max_interval_bound: 10), limits
    message, settings, limits =
      settings_and_limits_at_error('(*max_interval_bound=10)(*max_parse_depth=1)(*max_parse_depth=2)a')
    assert_equal 'duplicate execution setting (at span 44...64)', message
    assert_equal({ max_interval_bound: 10, max_parse_depth: 1 }, settings)
    assert_equal defaults.merge(max_interval_bound: 10, max_parse_depth: 1), limits
  end

  # In the switches at the head of the pattern, the switches of the execution
  # settings and the feature switches are in any order.
  def test_setting_switches_mixed_with_feature_switches
    ['(*class_sets)(*max_parse_depth=3)(**no_backtrack)', '(*max_parse_depth=3)(*class_sets)(**no_backtrack)',
     '(**no_backtrack)(*max_parse_depth=3)(**foo)(*class_sets)'].each do |head|
      pattern = "#{head}[a]"
      assert_equal true, parse(pattern)[:class_sets], pattern
      assert_equal({ max_parse_depth: 3, no_backtrack: true }, execution_settings_of(pattern), pattern)
    end
    pattern = "\n  (*max_parse_depth=3)  # comment\n  (**no_backtrack) (*class_sets) [a]\n"
    settings = { max_parse_depth: 3, no_backtrack: true }
    assert_equal settings, execution_settings_of(pattern, is_extended_mode: true)
  end

  # A switch of an execution setting is only at the head of the pattern: not
  # at the head of a group, where a feature switch can be (also of the group
  # that Ruby makes of an embedded pattern, `x(?-mix:...)`). So is a setting
  # of the implementation of an unknown name.
  def test_error_misplaced_setting_switch
    ['(*max_parse_depth=10)', '(*timeout=1)', '(**max_memo_table_size=1)', '(**max_nfa_size=1)', '(**no_backtrack)',
     '(**foo=1)'].each do |switch|
      {
        "a#{switch}" => 1,
        "a|#{switch}b" => 2,
        "(?i)#{switch}a" => 4,
        "(*max_interval_bound=10)(?i)#{switch}a" => 28,
        "(#{switch}a)" => 1,
        "(?:#{switch}a)" => 3,
        "(?i:#{switch}a)" => 4,
        "(?:(*class_sets)#{switch}a)" => 16,
        "(x)(?(1)#{switch}a)" => 8,
        "x(?-mix:#{switch}a)" => 8,
      }.each do |pattern, offset|
        assert_parse_error(pattern, MISPLACED_SWITCH, offset:, length: switch.size)
      end
    end
  end

  def test_error_duplicate_execution_setting
    message = 'duplicate execution setting'
    first = '(*max_parse_depth=1)'
    assert_parse_error("#{first}(*max_parse_depth=1)a", message, offset: 20, length: 20)
    assert_parse_error("#{first}(*max_parse_depth=2)a", message, offset: 20, length: 20)
    assert_parse_error("#{first}(*class_sets)(*max_parse_depth=2)a", message, offset: 33, length: 20)
    assert_parse_error('(*timeout=1)(*timeout=0.5)a', message, offset: 12, length: 14)
    assert_parse_error('(**max_memo_table_size=1)(**max_memo_table_size=1)a', message, offset: 25, length: 25)
    assert_parse_error('(**max_nfa_size=1)(**max_nfa_size=2)a', message, offset: 18, length: 18)
    assert_parse_error('(**no_backtrack)(*class_sets)(**no_backtrack)a', message, offset: 29, length: 16)
    # Each setting once.
    settings = { max_parse_depth: 1, max_interval_bound: 1 }
    assert_equal settings, execution_settings_of("#{first}(*max_interval_bound=1)a")
    settings = { no_backtrack: true, memo_table: :none }
    assert_equal settings, execution_settings_of('(**no_backtrack)(**memo_table=none)a')
  end

  # `(**no_backtrack)` and `(**must_be_memoizable)` cannot be used together
  # (the span is the second one), but each can with the other settings.
  def test_error_conflicting_execution_settings
    message = '(**no_backtrack) and (**must_be_memoizable) cannot be used together'
    assert_parse_error('(**no_backtrack)(**must_be_memoizable)a', message, offset: 16, length: 22)
    assert_parse_error('(**must_be_memoizable)(**no_backtrack)a', message, offset: 22, length: 16)
    assert_parse_error('(**no_backtrack)(*class_sets)(**foo)(**must_be_memoizable)[a]', message, offset: 36, length: 22)
    # Before the errors after it.
    assert_parse_error('(**no_backtrack)(**must_be_memoizable)(*max_parse_depth=x)a', message, offset: 16, length: 22)
    assert_parse_error('(**no_backtrack)(**must_be_memoizable)(', message, offset: 16, length: 22)
    # After the errors before it.
    message = 'duplicate execution setting'
    assert_parse_error('(**no_backtrack)(**no_backtrack)(**must_be_memoizable)a', message, offset: 16, length: 16)
    pattern = '(**no_backtrack)(?:(**must_be_memoizable)a)'
    assert_parse_error(pattern, MISPLACED_SWITCH, offset: 19, length: 22)

    settings = { must_be_memoizable: true, memo_table: :none }
    assert_equal settings, execution_settings_of('(**must_be_memoizable)(**memo_table=none)a')
    settings = { must_be_memoizable: true, max_memo_table_size: 0 }
    assert_equal settings, execution_settings_of('(**max_memo_table_size=0)(**must_be_memoizable)a')
  end

  def test_error_invalid_limit_switch_value
    # Without a value, the span is the name.
    assert_parse_error('(*max_parse_depth)a', 'invalid switch value', offset: 2, length: 15)
    assert_parse_error('(**max_memo_table_size)a', 'invalid switch value', offset: 3, length: 19)
    assert_parse_error('(**max_nfa_size)a', 'invalid switch value', offset: 3, length: 12)
    head = '(*max_parse_depth='
    ['', 'off', 'abc', '-1', '+1', ' 1', '1 ', '1_000', '1,000', '1e3', '0x10', '1.0', '1.', '.5', '１'].each do |value|
      assert_parse_error("#{head}#{value})a", 'invalid switch value', offset: head.size, length: value.bytesize)
    end
    %w[(**max_memo_table_size= (**max_nfa_size=].each do |head|
      ['', 'off', '-1', '1.0', '1MB'].each do |value|
        assert_parse_error("#{head}#{value})a", 'invalid switch value', offset: head.size, length: value.bytesize)
      end
    end
  end

  # A setting of the implementation without a value takes none.
  def test_error_value_of_implementation_flag
    IMPLEMENTATION_FLAGS.each do |name|
      head = "(**#{name}="
      ['1', '0', 'on', 'off', ''].each do |value|
        assert_parse_error("#{head}#{value})a", 'invalid switch value', offset: head.size, length: value.bytesize)
      end
    end
  end

  # `(**memo_table=...)` takes the name of a strategy.
  def test_memo_table_setting
    %i[auto keep_all evict none].each do |strategy|
      settings = execution_settings_of("(**memo_table=#{strategy})a")
      assert_equal({ memo_table: strategy }, settings, strategy)
    end
    assert_parse_error('(**memo_table)a', 'invalid switch value', offset: 3, length: 10)
    head = '(**memo_table='
    ['', 'off', 'Auto', 'keep-all', 'keep_alll', 'keep_al', 'evict ', '0', 'fast'].each do |value|
      assert_parse_error("#{head}#{value})a", 'invalid switch value', offset: head.size, length: value.bytesize)
    end
    message = 'duplicate execution setting'
    pattern = '(**memo_table=none)(**memo_table=none)a'
    assert_parse_error(pattern, message, offset: 19, length: 19)
    message = 'switch in the wrong form: `(*name)` for the specification, `(**name)` for the implementation'
    assert_parse_error('(*memo_table=auto)a', message, offset: 2, length: 10)
    pattern = '(?:(**memo_table=auto)a)'
    assert_parse_error(pattern, MISPLACED_SWITCH, offset: 3, length: 19)
  end

  # `(*timeout=...)` takes seconds, with up to 9 digits after `.`, and writes
  # them as nanoseconds.
  def test_timeout_switch_takes_seconds
    {
      '1' => 1_000_000_000,
      '30' => 30_000_000_000,
      '0.5' => 500_000_000,
      '1.25' => 1_250_000_000,
      '00.5' => 500_000_000,
      '0.000000001' => 1,
      '0.123456789' => 123_456_789,
      '1.000000000' => 1_000_000_000,
      '18446744073.709551615' => (1 << 64) - 1,
    }.each do |value, nanoseconds|
      assert_equal({ match_timeout_ns: nanoseconds }, execution_settings_of("(*timeout=#{value})a"), value)
    end
  end

  def test_error_invalid_timeout_switch_value
    assert_parse_error('(*timeout)a', 'invalid switch value', offset: 2, length: 7)
    head = '(*timeout='
    # Zero; more than 9 digits after `.`; not a number of digits with one `.`
    # between digits; more nanoseconds than 64 bits.
    ['0', '00', '0.0', '0.000000000',
     '0.0000000001', '1.0000000000', '0.1234567891',
     '', '.5', '5.', '1.2.3', '-1', '+1', '1e9', '1s', '0x10', ' 1', '1,5', '１',
     '18446744073.709551616', '18446744074', '9' * 100].each do |value|
      assert_parse_error("#{head}#{value})a", 'invalid switch value', offset: head.size, length: value.bytesize)
    end
    # The name of the field is not a switch.
    assert_parse_error('(*match_timeout_ns=1)a', 'undefined switch', offset: 2, length: 16)
  end

  # A name of a switch of the specification written as a setting of the
  # implementation, or the other way, is an error (the span is the name), so
  # that a switch of the specification is never ignored.
  def test_error_wrong_switch_form
    message = 'switch in the wrong form: `(*name)` for the specification, `(**name)` for the implementation'
    {
      '(**max_parse_depth=1)' => [3, 15],
      '(**max_parse_depth=x)' => [3, 15],
      '(**max_interval_bound=1)' => [3, 18],
      '(**timeout=1)' => [3, 7],
      '(**class_sets)' => [3, 10],
      '(**case_fold=simple)' => [3, 9],
      '(*max_memo_table_size=1)' => [2, 19],
      '(*max_parse_stack_size=1)' => [2, 20],
      '(*max_nfa_size=1)' => [2, 12],
      '(*no_backtrack)' => [2, 12],
      '(*must_be_memoizable)' => [2, 18],
    }.each do |switch, (offset, length)|
      assert_parse_error("#{switch}a", message, offset:, length:)
      # The form is checked before the place.
      assert_parse_error("(?:#{switch}a)", message, offset: offset + 3, length:)
    end
  end

  # A setting of the implementation of an unknown name, with any value until
  # `)`, is ignored with a warning (the span is the switch).
  def test_warning_for_unknown_implementation_setting
    ['(**foo)', '(**foo=1)', '(**foo=bar baz)', '(**foo=)', '(**foo==(*)', '(**foo=日本語)', '(**FOO_2)', '(**_)',
     '(**9)', '(**max_parse_depthx=1)', '(**Max_parse_depth=1)', '(**max_capture_num=1)'].each do |switch|
      warnings = collect_parse_warnings("#{switch}a")
      assert_equal [{ message: 'unknown implementation setting ignored', offset: 0, length: switch.bytesize }],
                   warnings.map { it.slice(:message, :offset, :length) }, switch
      assert_equal({}, execution_settings_of("#{switch}a"), switch)
      assert_equal :literal, parse("#{switch}a")[:type], switch
    end
    # Each one, also written again.
    assert_equal 2, collect_parse_warnings('(**foo)(*class_sets)(**foo)a').length
    assert_equal({ no_backtrack: true }, execution_settings_of('(**foo)(**no_backtrack)(**bar=1)a'))
    # The former names of `(**must_be_memoizable)`,
    # `(**max_parse_stack_size=...)` and `(**memo_table=...)` are unknown
    # names, too.
    assert_equal(['unknown implementation setting ignored'], collect_parse_warnings('(**enforce_memoizable)a').map { it[:message] })
    assert_equal(['unknown implementation setting ignored'], collect_parse_warnings('(**max_stack_size=1)a').map { it[:message] })
    assert_equal(['unknown implementation setting ignored'], collect_parse_warnings('(**memo_table_strategy=none)a').map { it[:message] })
    # A switch of the specification of an unknown name is still an error.
    assert_parse_error('(*foo)a', 'undefined switch', offset: 2, length: 3)
    assert_parse_error('(*max_capture_num=1)a', 'undefined switch', offset: 2, length: 15)
    # So is the former name of `(*max_interval_bound=...)`.
    assert_parse_error('(*range_quantifier_max_repetition=1)a', 'undefined switch', offset: 2, length: 31)
    assert_parse_error('(**foo', 'unterminated switch', offset: 0, length: 3)
    assert_parse_error('(**', 'unterminated switch', offset: 0, length: 3)
  end

  # The name of a setting of the implementation is ASCII letters, digits and
  # `_`, at least one. One that is not a name is an error, the same as after
  # `(*` (the span is the name).
  def test_error_implementation_setting_without_name
    ['', '=1', '*foo', '*', 'foo bar', 'fo-o', 'foo.bar=1', '日本語=値', 'ｆｏｏ'].each do |name|
      length = name[/\A[^=]*/].bytesize
      assert_parse_error("(*#{name})a", 'undefined switch', offset: 2, length:) unless name.start_with?('*')
      assert_parse_error("(**#{name})a", 'undefined switch', offset: 3, length:)
      # Not at the head of the pattern, also an error of the name.
      assert_parse_error("(?:(**#{name})a)", 'undefined switch', offset: 6, length:)
    end
  end

  def test_undefined_group_option
    assert_parse_error('(?z)', 'undefined group option', offset: 2, length: 1)
  end

  def test_non_boolean_group_option_in_negative_mode
    assert_parse_error('(?-a:a)', 'group option is not boolean', offset: 3, length: 1)
    assert_parse_error('(?-d:a)', 'group option is not boolean', offset: 3, length: 1)
    assert_parse_error('(?-u:a)', 'group option is not boolean', offset: 3, length: 1)
  end

  def test_warning_for_redundant_minus_in_group_options
    warnings = collect_parse_warnings('(?--i)')
    assert_equal 1, warnings.length
    assert_equal "redundant '-' in group options", warnings[0][:message]
    assert_equal 3, warnings[0][:offset]
    assert_equal 1, warnings[0][:length]
  end

  def test_group_named
    result = parse('(?<name>a)')
    assert_equal :capture, result[:type]
    assert_equal true, result[:has_name]
    assert_equal 'name', result[:name]
    assert_equal 1, result[:capture_num]

    result = parse("(?'name'a)")
    assert_equal :capture, result[:type]
    assert_equal true, result[:has_name]
    assert_equal 'name', result[:name]
    assert_equal 1, result[:capture_num]
  end

  # Each group has the span of its name as written in it (with the escapes),
  # also a group of a name that an earlier group has.
  def test_group_name_span
    _, first, second = parse(%q(x(?'a\u0062'y)(?<ab>z)))[:children]
    assert_equal ['ab', 4, 7], first.values_at(:name, :name_offset, :name_length)
    assert_equal ['ab', 17, 2], second.values_at(:name, :name_offset, :name_length)

    assert_equal [nil, nil, nil], parse('(a)').values_at(:name, :name_offset, :name_length)
  end

  def test_error_invalid_group_name
    assert_parse_error('(?<-a>)', 'invalid group name', offset: 3, length: 2)
    assert_parse_error('(?<1>a)', 'invalid group name', offset: 3, length: 1)
    assert_parse_error("(?'1'a)", 'invalid group name', offset: 3, length: 1)
  end

  def test_error_empty_group_name
    assert_parse_error('(?<>)', 'empty group name', offset: 0, length: 4)
    assert_parse_error("(?'')", 'empty group name', offset: 0, length: 4)
  end

  def test_lookahead_positive
    result = parse('(?=a)')
    assert_equal :assertion, result[:type]
    assert_equal :positive_lookahead, result[:assertion_type]
    assert_equal :literal, result[:child][:type]
    assert_equal 'a', result[:child][:buf]
  end

  def test_lookahead_negative
    result = parse('(?!a)')
    assert_equal :assertion, result[:type]
    assert_equal :negative_lookahead, result[:assertion_type]
    assert_equal :literal, result[:child][:type]
    assert_equal 'a', result[:child][:buf]
  end

  def test_lookbehind_positive
    result = parse('(?<=a)')
    assert_equal :assertion, result[:type]
    assert_equal :positive_lookbehind, result[:assertion_type]
    assert_equal :literal, result[:child][:type]
    assert_equal 'a', result[:child][:buf]
  end

  def test_lookbehind_negative
    result = parse('(?<!a)')
    assert_equal :assertion, result[:type]
    assert_equal :negative_lookbehind, result[:assertion_type]
    assert_equal :literal, result[:child][:type]
    assert_equal 'a', result[:child][:buf]
  end

  def test_atomic_group
    result = parse('(?>a)')
    assert_equal :atomic, result[:type]
    assert_equal :literal, result[:child][:type]
    assert_equal 'a', result[:child][:buf]
  end

  def test_absence_group
    result = parse('(?~a)')
    assert_equal :absence, result[:type]
    assert_equal :literal, result[:child][:type]
    assert_equal 'a', result[:child][:buf]
  end

  def test_conditional
    result = parse('(x)(?(1)a|b)')[:children][1]
    assert_equal :conditional, result[:type]
    assert_equal :capture_num, result[:target_kind]
    assert_equal 1, result[:capture_num]
    assert_equal [1], result[:resolved_capture_nums]
    assert_equal :literal, result[:yes_child][:type]
    assert_equal 'a', result[:yes_child][:buf]
    assert_equal :literal, result[:no_child][:type]
    assert_equal 'b', result[:no_child][:buf]

    # Conditional with only true branch
    result = parse('(x)(?(1)a)')[:children][1]
    assert_equal :conditional, result[:type]
    assert_equal :capture_num, result[:target_kind]
    assert_equal 1, result[:capture_num]
    assert_equal :literal, result[:yes_child][:type]
    assert_equal 'a', result[:yes_child][:buf]
    assert_nil result[:no_child]
  end

  def test_conditional_with_depth
    result = parse('(x)(?(1+1)a|b)')[:children][1]
    assert_equal :conditional, result[:type]
    assert_equal :capture_num, result[:target_kind]
    assert_equal 1, result[:capture_num]
    assert_equal true, result[:has_depth]
    assert_equal 1, result[:depth]
    assert_equal :literal, result[:yes_child][:type]
    assert_equal 'a', result[:yes_child][:buf]
    assert_equal :literal, result[:no_child][:type]
    assert_equal 'b', result[:no_child][:buf]
  end

  def test_conditional_relative
    result = parse('(a)(?(-1)b|c)')
    assert_equal :conditional, result[:children][1][:type]
    assert_equal 1, result[:children][1][:capture_num]

    result = parse('(a)(?(+1)b|c)(d)')
    assert_equal :conditional, result[:children][1][:type]
    assert_equal 2, result[:children][1][:capture_num]
  end

  def test_conditional_named
    result = parse('(?<name>x)(?(<name>)a|b)')[:children][1]
    assert_equal :conditional, result[:type]
    assert_equal :name, result[:target_kind]
    assert_equal true, result[:has_name]
    assert_equal 'name', result[:name]
    assert_nil result[:capture_num]
    assert_equal [1], result[:resolved_capture_nums]
    assert_equal :literal, result[:yes_child][:type]
    assert_equal 'a', result[:yes_child][:buf]
    assert_equal :literal, result[:no_child][:type]
    assert_equal 'b', result[:no_child][:buf]

    result = parse("(?<name>x)(?('name')a|b)")[:children][1]
    assert_equal :conditional, result[:type]
    assert_equal :name, result[:target_kind]
    assert_equal true, result[:has_name]
    assert_equal 'name', result[:name]
    assert_nil result[:capture_num]
    assert_equal :literal, result[:yes_child][:type]
    assert_equal 'a', result[:yes_child][:buf]
    assert_equal :literal, result[:no_child][:type]
    assert_equal 'b', result[:no_child][:buf]
  end

  # The span of an unterminated group is its head, as far as it is written.
  def test_conditional_unterminated
    assert_parse_error('(?(', 'unterminated group', offset: 0, length: 3)
    assert_parse_error('(?(1', 'unterminated group', offset: 0, length: 4)
    assert_parse_error('(?(<a>', 'unterminated group', offset: 0, length: 6)
  end

  def test_conditional_group_zero
    assert_parse_error('(?(0)a|b)', 'invalid group number', offset: 3, length: 1)
    assert_parse_error('(a)(?(<0>)b)', 'invalid group number', offset: 7, length: 1)
  end

  def test_conditional_errors
    assert_parse_error('(?(<>)a|b)', 'empty group name', offset: 0, length: 5)
    assert_parse_error('(?(x)a|b)', 'invalid condition of conditional group', offset: 2, length: 2)
    assert_parse_error('(?(<name)a)', 'unterminated group name', offset: 0, length: 4)
    assert_parse_error('(?(1)a', 'unterminated group', offset: 0, length: 5)
    assert_parse_error('(?(1)a|b', 'unterminated group', offset: 0, length: 5)
    # The span is the condition up to the wrong character.
    assert_parse_error('(?(1x)a)', 'invalid condition of conditional group', offset: 2, length: 3)
    assert_parse_error('(?(<a>x)a)', 'invalid condition of conditional group', offset: 2, length: 5)
    # The span is the second `|`.
    assert_parse_error('(a)(?(1)b|c|d)', 'too many branches in conditional group', offset: 11, length: 1)
  end

  # The span of an unterminated group is its head.
  def test_unterminated_group
    assert_parse_error('(', 'unterminated group', offset: 0, length: 1)
    assert_parse_error('(abc', 'unterminated group', offset: 0, length: 1)
    assert_parse_error('a(?:b', 'unterminated group', offset: 1, length: 3)
    assert_parse_error('(?<n>b', 'unterminated group', offset: 0, length: 5)
    assert_parse_error('(a(b)', 'unterminated group', offset: 0, length: 1)
  end

  def test_unmatched_close_paren
    assert_parse_error(')', 'unmatched close parenthesis', offset: 0, length: 1)
    assert_parse_error('abc)', 'unmatched close parenthesis', offset: 3, length: 1)
  end

  # A group whose head is cut by the end of the pattern is not closed.
  def test_unterminated_group_head
    assert_parse_error('(?', 'unterminated group', offset: 0, length: 2)
    assert_parse_error('(?<', 'unterminated group', offset: 0, length: 3)
    assert_parse_error('(?i', 'unterminated group', offset: 0, length: 3)
    assert_parse_error('(?i-', 'unterminated group', offset: 0, length: 4)
    # The name is not closed: the span is the opening.
    assert_parse_error('(?<a', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error('(?<a)b', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error("(?'a", 'unterminated group name', offset: 0, length: 3)
    assert_parse_error('(?<a\\', 'unterminated group name', offset: 0, length: 3)
  end

  # An unescaped `)` ends a name of a group (it closes the group), so that
  # the name is not closed: the span is the opening.
  def test_close_paren_ends_group_name
    assert_parse_error('(?<a)b>x)', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error("(?'a)b'x)", 'unterminated group name', offset: 0, length: 3)
    assert_parse_error('(?<1)>x)', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error('(?<a>x)\k<a)b>', 'unterminated group name', offset: 7, length: 3)
    assert_parse_error('(?<a>x)\k<a+1)>', 'unterminated group name', offset: 7, length: 3)
    assert_parse_error('(a)\k<1)>', 'unterminated group name', offset: 3, length: 3)
    assert_parse_error('(?<a>x)\g<a)b>', 'unterminated group name', offset: 7, length: 3)
    assert_parse_error('(?<a>x)(?(<a)b>)y)', 'unterminated group name', offset: 7, length: 4)

    # An escaped `)` is a part of the name.
    result = parse('(?<a\\)b>x)\\k<a\\)b>')
    assert_equal 'a)b', result[:children][0][:name]
    assert_equal [1], result[:children][1][:resolved_capture_nums]
  end

  # A number is not a name of a group: the span is all of it.
  def test_error_number_as_group_name
    assert_parse_error('(?<1>a)', 'invalid group name', offset: 3, length: 1)
    assert_parse_error('(?<-1>a)', 'invalid group name', offset: 3, length: 2)
    assert_parse_error('(?<+1>a)', 'invalid group name', offset: 3, length: 2)
    assert_parse_error("(?'12'a)", 'invalid group name', offset: 3, length: 2)
  end

  # ========================================================================
  #
  # Character classes:
  #
  # ========================================================================

  def test_char_class
    result = parse('[abc]')
    assert_equal :char_class, result[:type]
    assert_equal [:union, 'a', 'b', 'c'], class_sexp(result)
    assert_equal 'a', class_sexp(parse('[a]'))
    assert_equal [:union, [:char_type, :digit, true], [:char_type, :word, true]], class_sexp(parse('[\\d\\w]'))
    assert_equal [:char_prop, 'Lu', true], class_sexp(parse('[\\p{Lu}]'))
    assert_equal [:char_prop, 'Lu', false], class_sexp(parse('[\\P{Lu}]'))
    assert_equal [:char_type, :word, false], class_sexp(parse('[\\W]'))
  end

  def test_char_class_backspace
    # `\b` is a backspace in a character class.
    assert_equal "\b", class_sexp(parse('[\b]'))
  end

  def test_char_class_negated
    assert_equal [:complement, [:union, 'a', 'b', 'c']], class_sexp(parse('[^abc]'))
    assert_equal [:complement, 'a'], class_sexp(parse('[^a]'))
    # The outer `^` covers the whole (`[^a&&b]` is NOT(a AND b)).
    assert_equal [:complement, [:intersection, 'a', 'b']], class_sexp(parse('[^a&&b]'))
    # `^` after `&&` is a character.
    assert_equal [:intersection, 'a', '^'], class_sexp(parse('[a&&^]'))
  end

  def test_char_class_range
    assert_equal [:range, 'a', 'z'], class_sexp(parse('[a-z]'))
    assert_equal [:union, [:range, 'a', 'z'], [:range, '0', '9']], class_sexp(parse('[a-z0-9]'))
    assert_equal [:union, '-', 'a'], class_sexp(parse('[-a]'))
    assert_equal [:union, 'a', '-'], class_sexp(parse('[a-]'))
    assert_equal [:range, '-', 'a'], class_sexp(parse('[--a]'))
    # A line continuation after `-` is dropped: what follows it decides the
    # hyphen.
    assert_equal [:union, 'a', '-'], class_sexp(parse("[a-\\\n]"))
    assert_equal [:union, 'a', '-'], class_sexp(parse("[a-\\\r\n\\\n]"))
    assert_equal [:range, 'a', 'b'], class_sexp(parse("[a-\\\nb]"))
  end

  def test_char_class_nested
    assert_equal [:union, 'a', 'b'], class_sexp(parse('[[ab]]'))
    assert_equal [:union, 'a', [:union, 'b', 'c']], class_sexp(parse('[a[bc]]'))
    assert_equal [:intersection, [:complement, 'a'], [:union, 'a', 'b']], class_sexp(parse('[[^a]&&[ab]]'))

    # A nested class spans its brackets.
    nested = parse('[a[bc]]')[:expr][:children][1]
    assert_equal [2, 4], [nested[:span_offset], nested[:span_length]]
    nested = parse('[a[b]]')[:expr][:children][1]
    assert_equal [:code, 2, 3], [nested[:type], nested[:span_offset], nested[:span_length]]
  end

  def test_char_class_nested_is_not_a_range_end
    assert_parse_error('[[a]-z]', 'invalid character class range', offset: 1, length: 3)
    assert_parse_error('[a-[z]]', 'invalid character class range', offset: 3, length: 3)
  end

  def test_char_class_intersection
    assert_equal [:intersection, 'a', 'b'], class_sexp(parse('[a&&b]'))
    assert_equal [:intersection, 'a', 'b', 'c'], class_sexp(parse('[a&&b&&c]'))
    # The items written in a row bind tighter than `&&`.
    assert_equal [:intersection, [:union, 'a', 'b'], [:union, 'c', 'd']], class_sexp(parse('[ab&&cd]'))
  end

  def test_char_class_intersection_with_empty_operand
    msg = 'empty operand in character class'
    assert_parse_error('[a&&]', msg, offset: 2, length: 2)
    assert_parse_error('[&&a]', msg, offset: 1, length: 2)
    assert_parse_error('[&&]', msg, offset: 1, length: 2)
    assert_parse_error('[^&&a]', msg, offset: 2, length: 2)
    assert_parse_error('[a&&&&b]', msg, offset: 2, length: 2)
  end

  # Without `(*class_sets)`, `--` and `~~` are characters and ranges, as in
  # the current Ruby.
  def test_char_class_difference_and_symmetric_difference_without_class_sets
    assert_equal [:union, [:range, '!', '-'], 'b'], class_sexp(parse('[!--b]'))
    assert_parse_error('[a--b]', 'character class range out of order', offset: 1, length: 3)
    assert_equal [:union, [:range, 'a', 'z'], [:range, '-', '-']], class_sexp(parse('[a-z---]'))
    assert_equal [:union, 'a', '~', '~', 'b'], class_sexp(parse('[a~~b]'))
  end

  def test_char_class_difference
    assert_equal [:difference, [:range, 'a', 'z'], [:union, 'a', 'e', 'i', 'o', 'u']],
                 class_sexp(parse('(*class_sets)[a-z--aeiou]'))
    assert_equal [:difference, 'a', 'b', 'c'], class_sexp(parse('[a--b--c]', class_sets: true))
    assert_equal [:difference, [:char_prop, 'L', true], [:complement, 'a']],
                 class_sexp(parse('[\\p{L}--[^a]]', class_sets: true))
  end

  def test_char_class_symmetric_difference
    assert_equal [:symmetric_difference, [:range, 'a', 'z'], [:range, 'x', '~']],
                 class_sexp(parse('[a-z~~[x-~]]', class_sets: true))
    assert_equal [:symmetric_difference, 'a', 'b', 'c'], class_sexp(parse('[a~~b~~c]', class_sets: true))
    # A single `~` is a character.
    assert_equal [:union, 'a', '~'], class_sexp(parse('[a~]', class_sets: true))
  end

  def test_char_class_operator_ends_a_range
    # `-` before an operator is not a range hyphen.
    assert_equal [:intersection, [:union, 'a', '-'], 'b'], class_sexp(parse('[a-&&b]'))
    assert_equal [:symmetric_difference, [:union, 'a', '-'], 'b'], class_sexp(parse('[a-~~b]', class_sets: true))
  end

  def test_char_class_mixed_operators
    msg = 'mixed operators in character class'
    assert_parse_error('[a--b&&c]', msg, offset: 5, length: 2, class_sets: true)
    assert_parse_error('[a&&b--c]', msg, offset: 5, length: 2, class_sets: true)
    assert_parse_error('[a~~b--c]', msg, offset: 5, length: 2, class_sets: true)
    assert_parse_error('[a--b--c~~d]', msg, offset: 8, length: 2, class_sets: true)
    # Brackets clarify it.
    assert_equal [:intersection, [:difference, 'a', 'b'], 'c'], class_sexp(parse('[[a--b]&&c]', class_sets: true))
  end

  def test_char_class_set_operators_with_empty_operand
    msg = 'empty operand in character class'
    assert_parse_error('[a--]', msg, offset: 2, length: 2, class_sets: true)
    assert_parse_error('[--a]', msg, offset: 1, length: 2, class_sets: true)
    assert_parse_error('[~~a]', msg, offset: 1, length: 2, class_sets: true)
    assert_parse_error('[a~~]', msg, offset: 2, length: 2, class_sets: true)
  end

  def test_char_class_posix
    assert_equal [:posix_class, :digit, true], class_sexp(parse('[[:digit:]]'))
    assert_equal [:posix_class, :digit, false], class_sexp(parse('[[:^digit:]]'))
    assert_equal [:posix_class, :ascii, true], class_sexp(parse('[[:ascii:]]'))
    assert_equal [:posix_class, :ascii, false], class_sexp(parse('[[:^ascii:]]'))
    assert_equal [:posix_class, :word, true], class_sexp(parse('[[:word:]]'))
  end

  def test_char_class_posix_collating_element_and_equivalence_class
    msg = 'unsupported POSIX bracket expression'
    assert_parse_error('[[.a.]]', msg, offset: 1, length: 5)
    assert_parse_error('[[=a=]]', msg, offset: 1, length: 5)
    assert_parse_error('[x[.ab.]y]', msg, offset: 2, length: 6)

    # Without the closing delimiter, it is a nested class.
    assert_equal '.', class_sexp(parse('[[.]]'))
  end

  def test_char_class_errors
    assert_parse_error('[', 'unterminated character class', offset: 0, length: 1)
    assert_parse_error('[-', 'unterminated character class', offset: 0, length: 1)
    assert_parse_error('[&', 'unterminated character class', offset: 0, length: 1)
    assert_parse_error('[]', 'empty character class', offset: 0, length: 2)
    assert_parse_error('[z-a]', 'character class range out of order', offset: 1, length: 3)
    assert_parse_error('[\\d-\\w]', 'invalid character class range', offset: 1, length: 2)
    assert_parse_error('[a-\\d]', 'invalid character class range', offset: 3, length: 2)
    assert_parse_error('[a-\\p{Lu}]', 'invalid character class range', offset: 3, length: 6)
    assert_parse_error('[[:digit:', 'unterminated character class', offset: 1, length: 1)
    assert_parse_error('[[:^:]]', 'empty POSIX character class name', offset: 1, length: 5)
    assert_parse_error('[[:foo:]]', 'invalid POSIX character class name', offset: 3, length: 3)
    assert_parse_error('[[:^foo:]]', 'invalid POSIX character class name', offset: 4, length: 3)
    assert_parse_error('[[:digitx:]]', 'invalid POSIX character class name', offset: 3, length: 6)
  end

  def test_char_class_warnings
    warnings = collect_parse_warnings('[a-b-c]')
    assert_equal 1, warnings.length
    assert_equal 'literal `-` in character class', warnings[0][:message]
    assert_equal 4, warnings[0][:offset]
    assert_equal 1, warnings[0][:length]

    warnings = collect_parse_warnings('[]a]')
    assert_equal 1, warnings.length
    assert_equal 'literal `]` in character class', warnings[0][:message]
    assert_equal 1, warnings[0][:offset]
    assert_equal 1, warnings[0][:length]

    warnings = collect_parse_warnings('[--a]')
    assert_equal 1, warnings.length
    assert_equal 'literal `-` at beginning of character class', warnings[0][:message]
    assert_equal 1, warnings[0][:offset]
    assert_equal 1, warnings[0][:length]

    warnings = collect_parse_warnings('[ --]')
    assert_equal 1, warnings.length
    assert_equal 'literal `-` at end of character class', warnings[0][:message]
    assert_equal 3, warnings[0][:offset]
    assert_equal 1, warnings[0][:length]

    assert_equal [], collect_parse_warnings('[-a-z]')
    assert_equal [], collect_parse_warnings('[a-z-]')
  end

  def test_char_class_span
    result = parse('[a-z]')
    assert_equal :char_class, result[:type]
    assert_equal 0, result[:span_offset]
    assert_equal 5, result[:span_length]

    expr = result[:expr]
    assert_equal :range, expr[:type]
    assert_equal 1, expr[:span_offset]
    assert_equal 3, expr[:span_length]

    union = parse('[ab&&c]')[:expr][:children][0]
    assert_equal [:union, 1, 2], [union[:type], union[:span_offset], union[:span_length]]

    complement = parse('x[^ab]')[:children][1][:expr]
    assert_equal [:complement, 1, 5], [complement[:type], complement[:span_offset], complement[:span_length]]
  end

  # ========================================================================
  #
  # Back references:
  #
  # ========================================================================

  # The tree is the one after the resolution of the references: a reference
  # needs its group.
  def test_back_ref_number
    result = parse('(a)\1')[:children][1]
    assert_equal :back_ref, result[:type]
    assert_equal :capture_num, result[:target_kind]
    assert_equal false, result[:has_name]
    assert_equal 1, result[:capture_num]
    assert_equal [1], result[:resolved_capture_nums]

    result = parse('(a)\k<1>')[:children][1]
    assert_equal :back_ref, result[:type]
    assert_equal :capture_num, result[:target_kind]
    assert_equal false, result[:has_name]
    assert_equal 1, result[:capture_num]

    # Relative back-reference
    result = parse('()\k<-1>')
    assert_equal :concat, result[:type]
    assert_equal 2, result[:children].length
    assert_equal :back_ref, result[:children][1][:type]
    assert_equal :capture_num, result[:children][1][:target_kind]
    assert_equal 1, result[:children][1][:capture_num]
  end

  def test_back_ref_named
    result = parse('(?<name>a)\k<name>')[:children][1]
    assert_equal :back_ref, result[:type]
    assert_equal :name, result[:target_kind]
    assert_equal true, result[:has_name]
    assert_equal 'name', result[:name]
    assert_nil result[:capture_num]
    assert_equal [1], result[:resolved_capture_nums]

    result = parse(%q((?<name>a)\k'name'))[:children][1]
    assert_equal :back_ref, result[:type]
    assert_equal :name, result[:target_kind]
    assert_equal true, result[:has_name]
    assert_equal 'name', result[:name]
    assert_nil result[:capture_num]

    # With depth
    result = parse('(?<name>a)\k<name+1>')[:children][1]
    assert_equal :back_ref, result[:type]
    assert_equal :name, result[:target_kind]
    assert_equal true, result[:has_name]
    assert_equal 'name', result[:name]
    assert_nil result[:capture_num]
    assert_equal true, result[:has_depth]
    assert_equal 1, result[:depth]

    result = parse('(?<name>a)\k<name-1>')[:children][1]
    assert_equal :back_ref, result[:type]
    assert_equal :name, result[:target_kind]
    assert_equal true, result[:has_name]
    assert_equal 'name', result[:name]
    assert_nil result[:capture_num]
    assert_equal true, result[:has_depth]
    assert_equal(-1, result[:depth])
  end

  def test_back_ref_named_with_sign_in_name
    # A sign is a depth only when it is followed only by digits up to the end.
    result = parse('(?<dec-octet>x)\k<dec-octet>')[:children][1]
    assert_equal 'dec-octet', result[:name]
    assert_equal false, result[:has_depth]

    result = parse('(?<a+b>x)\k<a+b>')[:children][1]
    assert_equal 'a+b', result[:name]
    assert_equal false, result[:has_depth]

    result = parse('(?<a->x)\k<a->')[:children][1]
    assert_equal 'a-', result[:name]
    assert_equal false, result[:has_depth]

    result = parse('(?<a-1>x)\k<a-1-2>')[:children][1]
    assert_equal 'a-1', result[:name]
    assert_equal true, result[:has_depth]
    assert_equal(-2, result[:depth])

    # An escaped sign is a part of the name.
    result = parse('(?<a-1>x)\k<a\\-1>')[:children][1]
    assert_equal 'a-1', result[:name]
    assert_equal false, result[:has_depth]

    result = parse('(?<dec-octet>x)(?(<dec-octet>)y)')
    assert_equal :conditional, result[:children][1][:type]
    assert_equal 'dec-octet', result[:children][1][:name]
    assert_equal false, result[:children][1][:has_depth]
  end

  def test_back_ref_relative
    result = parse('(a)\k<-1>')
    assert_equal :back_ref, result[:children][1][:type]
    assert_equal :capture_num, result[:children][1][:target_kind]
    assert_equal 1, result[:children][1][:capture_num]

    # `+n` refers to the n-th group opened after the reference.
    result = parse('(a)\k<+1>(b)')
    assert_equal :back_ref, result[:children][1][:type]
    assert_equal :capture_num, result[:children][1][:target_kind]
    assert_equal 2, result[:children][1][:capture_num]

    result = parse('(a)\k<-1+0>')
    assert_equal 1, result[:children][1][:capture_num]
    assert_equal true, result[:children][1][:has_depth]
    assert_equal 0, result[:children][1][:depth]
  end

  def test_error_relative_zero
    assert_parse_error('(a)\k<+0>', 'invalid group number', offset: 6, length: 2)
    assert_parse_error('(a)\k<-0>', 'invalid group number', offset: 6, length: 2)
    assert_parse_error('\g<+0>', 'invalid group number', offset: 3, length: 2)
    assert_parse_error('(a)\g<-0>', 'invalid group number', offset: 6, length: 2)
    assert_parse_error('(a)(?(-0)b)', 'invalid group number', offset: 6, length: 2)
  end

  def test_back_ref_literal
    result = parse('\k')
    assert_equal :literal, result[:type]
    assert_equal 'k', result[:buf]

    result = parse('\ka')
    assert_equal :literal, result[:type]
    assert_equal 'ka', result[:buf]
  end

  # A bare back reference takes a number up to 1000. A larger number is not a
  # back reference even when its group exists: it is read as an escape.
  def test_bare_back_ref_largest_number
    result = parse("#{'(a)' * 1000}\\1000")[:children].last
    assert_equal :back_ref, result[:type]
    assert_equal :capture_num, result[:target_kind]
    assert_equal 1000, result[:capture_num]
    assert_equal [1000], result[:resolved_capture_nums]

    # The octal escape `\100` (`@`), then the literal `1`.
    result = parse("#{'(a)' * 1001}\\1001")[:children].last
    assert_equal :literal, result[:type]
    assert_equal '@1', result[:buf]
  end

  def test_error_relative_number_before_the_first_group
    assert_parse_error('\k<-1>', 'undefined group', offset: 3, length: 2)
    assert_parse_error('\g<-1>', 'undefined group', offset: 3, length: 2)
  end

  def test_error_unterminated_back_ref_name
    assert_parse_error('\k<', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error('\k<name', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error(%q(\k'name), 'unterminated group name', offset: 0, length: 3)
    assert_parse_error('\k<name\\', 'unterminated group name', offset: 0, length: 3)
  end

  # What begins as a number but is not one is not a name either: the span is
  # all of it.
  def test_error_invalid_back_ref_name
    assert_parse_error('(a)\k<1x>', 'invalid group name', offset: 6, length: 2)
    assert_parse_error('(a)\k<-a>', 'invalid group name', offset: 6, length: 2)
    assert_parse_error('(a)\g<1x>', 'invalid group name', offset: 6, length: 2)
  end

  def test_error_unterminated_back_ref_with_sign
    # Without the terminator, the sign is not a depth.
    assert_parse_error('\k<name+', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error('\k<name-1', 'unterminated group name', offset: 0, length: 3)
  end

  # A level has no bound but its type, `int32_t`.
  def test_capture_depth_within_its_type
    {
      '(?<n>a)\k<n+1001>' => 1001,
      '(?<n>a)\k<n+2147483647>' => 2_147_483_647,
      '(?<n>a)\k<n-2147483648>' => -2_147_483_648,
      '(?<n>a)\k<n+0002147483647>' => 2_147_483_647,
    }.each do |pattern, depth|
      assert_equal depth, parse(pattern)[:children][1][:depth], pattern
    end
    assert_equal 2_147_483_647, parse('(?<n>a)(?(<n+2147483647>)b)')[:children][1][:depth]
  end

  def test_error_capture_depth_too_large
    assert_parse_error('\k<name+2147483648>', 'capture depth is too large', offset: 8, length: 10)
    assert_parse_error('\k<name-2147483649>', 'capture depth is too large', offset: 8, length: 10)
    assert_parse_error('\k<name+99999999999>', 'capture depth is too large', offset: 8, length: 11)
    assert_parse_error('(?(<name+2147483648>)a)', 'capture depth is too large', offset: 9, length: 10)
  end

  # A number in a reference is up to the most capture groups, 65535.
  def test_error_capture_number_too_large
    assert_parse_error('\k<65536>', 'capture number is too large', offset: 3, length: 5)
    assert_parse_error('\g<65536>', 'capture number is too large', offset: 3, length: 5)
    assert_parse_error('\k<99999999999>', 'capture number is too large', offset: 3, length: 11)
    assert_parse_error('(?(65536)a)', 'capture number is too large', offset: 3, length: 5)
    assert_parse_error('(?(99999999999)a)', 'capture number is too large', offset: 3, length: 11)
    assert_parse_error('(a)\g<+65535>', 'capture number is too large', offset: 6, length: 6)
  end

  def test_error_back_ref_to_group_zero
    assert_parse_error('\k<0>', 'invalid group number', offset: 3, length: 1)
  end

  # At most 65535 capture groups.
  def test_error_too_many_capture_groups
    assert_equal 65_535, parse('()' * 65_535)[:children].length
    assert_parse_error('()' * 65_536, 'too many capture groups', offset: 2 * 65_535, length: 1)
    assert_parse_error("#{'(?<n>)' * 65_535}(?<n>)", 'too many capture groups', offset: 6 * 65_535, length: 5)
  end

  # The stack is checked at each nesting; where it is exceeded depends on the
  # frames of each parser.
  def test_error_stack_limit_exceeded
    pattern = ('(' * 100) + (')' * 100)
    %i[parse parse_light].each do |method|
      parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, pattern, max_parse_stack_size_limit: 1000)
      error = assert_raises(Naraku::ParseError) { parser.public_send(method) }
      assert_match(/\Astack limit exceeded/, error.message, method)
      assert_equal '(', pattern.byteslice(error.offset, error.length), method
    end

    # Within the limit, and without it (the default).
    assert_equal :capture, parse(pattern, max_parse_stack_size_limit: 1_000_000)[:type]
    assert_equal :capture, parse(pattern)[:type]
  end

  def test_error_parse_depth_limit_exceeded
    # The depth is the nesting of groups and character classes; the span is the
    # opening that is too deep.
    assert_parse_error('a(b(c))', 'parse depth limit exceeded', offset: 3, length: 1, max_parse_depth_limit: 1)
    assert_parse_error('(?:(?<n>a))', 'parse depth limit exceeded', offset: 3, length: 5, max_parse_depth_limit: 1)
    assert_parse_error('[a[b[c]]]', 'parse depth limit exceeded', offset: 4, length: 1, max_parse_depth_limit: 2)
    assert_parse_error('((?(1)(a)|b))', 'parse depth limit exceeded', offset: 6, length: 1, max_parse_depth_limit: 2)
    # An option without a group nests the rest of its group.
    assert_parse_error('a(?i)b(?m)c', 'parse depth limit exceeded', offset: 6, length: 4, max_parse_depth_limit: 1)

    # What is not nested has no depth.
    assert_equal :concat, parse(('a' * 100) + ('*' * 3), max_parse_depth_limit: 0)[:type]
    assert_equal :alt, parse('(a)|(b)|[c]', max_parse_depth_limit: 1)[:type]
  end

  # ========================================================================
  #
  # Sub-expression calls:
  #
  # ========================================================================

  def test_subexp_call
    result = parse('(a)\g<1>')[:children][1]
    assert_equal :call, result[:type]
    assert_equal :capture_num, result[:target_kind]
    assert_equal false, result[:has_name]
    assert_equal 1, result[:capture_num]
    assert_equal 1, result[:resolved_capture_num]

    result = parse('\g<0>')
    assert_equal :call, result[:type]
    assert_equal :root, result[:target_kind]
    assert_equal false, result[:has_name]
    assert_nil result[:capture_num]

    result = parse('(?<name>a)\g<name>')[:children][1]
    assert_equal :call, result[:type]
    assert_equal :name, result[:target_kind]
    assert_equal true, result[:has_name]
    assert_equal 'name', result[:name]
    assert_nil result[:capture_num]
    assert_equal 1, result[:resolved_capture_num]

    result = parse(%q((?<name>a)\g'name'))[:children][1]
    assert_equal :call, result[:type]
    assert_equal :name, result[:target_kind]
    assert_equal true, result[:has_name]
    assert_equal 'name', result[:name]
    assert_nil result[:capture_num]

    # Relative call
    result = parse('()\g<-1>')
    assert_equal :concat, result[:type]
    assert_equal 2, result[:children].length
    assert_equal :call, result[:children][1][:type]
    assert_equal :capture_num, result[:children][1][:target_kind]
    assert_equal 1, result[:children][1][:capture_num]

    # `+n` calls the n-th group opened after the call.
    result = parse('(a)\g<+1>(b)')
    assert_equal :call, result[:children][1][:type]
    assert_equal :capture_num, result[:children][1][:target_kind]
    assert_equal 2, result[:children][1][:capture_num]
  end

  def test_subexp_call_literal
    result = parse('\g')
    assert_equal :literal, result[:type]
    assert_equal 'g', result[:buf]

    result = parse('\ga')
    assert_equal :literal, result[:type]
    assert_equal 'ga', result[:buf]
  end

  def test_error_unterminated_call_name
    assert_parse_error('\g<', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error('\g<name', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error(%q(\g'name), 'unterminated group name', offset: 0, length: 3)
  end

  # The errors of the light parser reading on after them, each with its span.
  def light_errors(pattern, encoding: Naraku::Encoding::UTF_8)
    parser = Naraku::Parser.new(encoding, pattern)
    begin
      parser.parse_light(true)
    rescue Naraku::ParseError
      nil
    end
    parser.errors.map { [Naraku.error_message(it[:error]), pattern.byteslice(it[:offset], it[:length])] }
  end

  def test_light_parser_reads_on_after_errors
    assert_equal [['unmatched close parenthesis', ')']] * 3, light_errors(')))')
    assert_equal [['empty operand in character class', '&&'], ['empty character class', '[]']], light_errors('[a&&]b[]')
    # Ends at an error that breaks the structure.
    assert_equal [['nothing to repeat', '*'], ['unterminated group', '(']], light_errors('*(a')
  end

  # `\K` in a look-around keeps the structure: the light parser reads on
  # after it.
  def test_light_parser_reads_on_after_keep_in_lookaround
    assert_equal [[KEEP_IN_LOOKAROUND_MESSAGE, '\K'], [KEEP_IN_LOOKAROUND_MESSAGE, '\K'],
                  ['unmatched close parenthesis', ')']],
                 light_errors('(?=\K)\K(?<!a(?:\K))\K)')
  end

  def test_light_parser_reads_on_after_errors_in_names
    # A group without its name.
    assert_equal [['empty group name', '(?<>'], ['character class range out of order', 'b-a']],
                 light_errors('(?<>a)[b-a]')
    assert_equal [['invalid group name', '1'], ['empty group name', '\\k<>']], light_errors('(?<1>a)\\k<>')
    # Still a named group, so a number refers to none.
    assert_equal [['empty group name', '(?<>'], ['group number in a pattern with named groups', '\\1']],
                 light_errors('(?<>a)\\1')
    # A reference without its target.
    assert_equal [['invalid group number', '0'], ['undefined group', '-1'], ['invalid group number', '+0']],
                 light_errors('\\k<0>\\k<-1>\\g<+0>')
    assert_equal [['capture depth is too large', '99999999999'], ['unmatched close parenthesis', ')']],
                 light_errors('(?<a>.)\\k<a+99999999999>)')
    # Ends at a name not terminated.
    assert_equal [['unterminated group name', '(?<']], light_errors('(?<a)b>)')
  end

  def test_light_parser_reads_on_after_errors_in_escapes
    assert_equal [['unknown escape sequence', '\\i'], ['unknown escape sequence', '\\o'], ['unmatched close parenthesis', ')']],
                 light_errors('(*strict_escapes)\\i\\o)')
    assert_equal [['empty character property name', '\\p{}'], ['empty character name', '\\N{}']], light_errors('(*character_names)\\p{}\\N{}')
  end

  # The code of an escape in error is given up.
  def test_light_parser_reads_on_after_errors_in_codes
    assert_equal [['incomplete \\x escape sequence', '\\x'], ['duplicate \\M- escape sequence', '\\c\\M-\\M'],
                  ['too large octal escape sequence', '\\400'], ['nothing to repeat', '*']],
                 light_errors('\\xZ\\c\\M-\\M-a\\400|*')
    assert_equal [['incomplete escaped byte sequence', '\\xE3\\x81'], ['nothing to repeat', '*']],
                 light_errors('\\xE3\\x81|*')
    # The escape that ends a run is read after it.
    assert_equal [['incomplete escaped byte sequence', '\\xE3'], ['code point is out of range', 'FFFFFFFF']],
                 light_errors('\\xE3\\x{FFFFFFFF}')
    # Not an end of a range to check.
    assert_equal [['code point is out of range', '110000'], ['nothing to repeat', '*']], light_errors('[\\x{110000}-a]|*')
    # Any code of 32 bits is a code, checked.
    assert_equal [['code point is out of range', 'FFFFFFFF'], ['invalid hexadecimal digit in escape sequence', 'g']],
                 light_errors('\\x{FFFFFFFF g}')
    # In the braces, a code too large is given up, and the codes after it are
    # read; the other errors give up the rest of them.
    assert_equal [['code point is out of range', '110000'], ['nothing to repeat', '*']],
                 light_errors('\\u{41 110000 42}|*')
    assert_equal [['empty braces of escape sequence', '\\u{}'], ['nothing to repeat', '*']], light_errors('\\u{}|*')
    assert_equal [['invalid hexadecimal digit in escape sequence', 'G'], ['nothing to repeat', '*']],
                 light_errors('\\u{4G 41}|*')
    # Ends at the braces not closed before `)`.
    assert_equal [['invalid hexadecimal digit in escape sequence', 'G']], light_errors('(\\u{G)|*')
    # In a name.
    assert_equal [['empty braces of escape sequence', '\\u{}']], light_errors('(?<a\\u{}b>.)\\k<ab>')
    assert_equal [['code point is out of range', '110000']], light_errors('(?<a\\u{110000}b>.)\\k<ab>')
    # In an encoding without the codes of Unicode, a code above 0x7F is given
    # up, and the codes after it are read.
    assert_equal [['non-ASCII Unicode escape sequence in non-Unicode encoding', '3042'], ['nothing to repeat', '*']],
                 light_errors('\\u{41 3042 42}|*', encoding: Naraku::Encoding::SHIFT_JIS)
  end

  def test_light_parser_reads_on_after_errors_in_options
    assert_equal [['undefined switch', 'foo'], ['invalid switch value', 'on']], light_errors('(*foo)(*class_sets=on)')
    # An option is skipped; an undefined one only if it is a letter.
    assert_equal [['undefined group option', 'z'], ['group option is not boolean', 'a'],
                  ['undefined group option', 'q'], ['group option is not boolean', 'u']],
                 light_errors('(?iz-a:b)(?q)(?-u)')
    assert_equal [['undefined group option', '+']], light_errors('(?i+a)')
  end

  def test_light_parser_reads_on_after_errors_in_posix_brackets
    assert_equal [['invalid POSIX character class name', 'foo'], ['empty POSIX character class name', '[::]'],
                  ['unsupported POSIX bracket expression', '[.a.]']],
                 light_errors('[[:foo:][::][[.a.]]]')
  end

  # A condition in error is skipped up to `)`, without its target.
  def test_light_parser_reads_on_after_errors_in_conditions
    assert_equal [['invalid condition of conditional group', '(x'], ['nothing to repeat', '*']],
                 light_errors('(a)(?(x)b|c)|*')
    assert_equal [['invalid condition of conditional group', '(<a>x'], ['nothing to repeat', '*']],
                 light_errors('(?<a>.)(?(<a>x)b|c)|*')
    assert_equal [['empty group name', '(?(<>'], ['nothing to repeat', '*']], light_errors('(a)(?(<>)b|c)|*')
    assert_equal [['invalid group number', '0'], ['nothing to repeat', '*']], light_errors('(a)(?(0)b|c)|*')
    assert_equal [['undefined group', '-5'], ['nothing to repeat', '*']], light_errors('(a)(?(-5)b)|*')
    # Ends at a condition not closed.
    assert_equal [['invalid condition of conditional group', '(x']], light_errors('(a)(?(x')
  end

  def test_light_parser_reads_on_after_errors_in_quantifiers
    assert_equal [['numbers in quantifier are out of order', '{3,2}'],
                  ['number in quantifier is too large', '99999999999'],
                  ['numbers in quantifier are out of order', '{2,1}']],
                 light_errors('a{3,2}b{99999999999}c{2,1}')
    assert_equal [['number in quantifier is too large', '99999999999']], light_errors('a{99999999999')
  end

  # A range has one error: the end is not checked after the beginning is wrong.
  def test_light_parser_reports_one_error_for_a_range
    assert_equal [['invalid character class range', '\w']], light_errors('[\w-\d]')
    assert_equal [['invalid character class range', '\d']], light_errors('[a-\d]')
    assert_equal [['invalid character class range', '\w'], ['invalid character class range', '\s']],
                 light_errors('[\w-\d][a-\s]')
  end

  # The errors are in the order of their places, though a group not closed is
  # found at the end, and the references are resolved after parsing. The
  # error of the parser is the first one found.
  def test_light_parser_reports_errors_in_order_of_places
    assert_equal [['undefined group', '\1'], ['unmatched close parenthesis', ')']], light_errors('\1)')
    assert_equal [['unmatched close parenthesis', ')'], ['undefined group', '\k<q>'],
                  ['unmatched close parenthesis', ')']],
                 light_errors('a)\k<q>(?<p>)b)')
    assert_equal [['unterminated group', '('], ['invalid character class range', '\w']], light_errors('(a[\w-\d]')
    assert_parse_error('\1)', 'unmatched close parenthesis', offset: 2, length: 1)
    assert_parse_error('(a[\w-\d]', 'invalid character class range', offset: 3, length: 2)
  end

  # ========================================================================
  #
  # Combined patterns:
  #
  # ========================================================================

  def test_combined_literal_quantifier_alt
    # `ab*|cd+` should parse as alt(concat(a, b*), concat(c, d+))
    result = parse('ab*|cd+')
    assert_equal :alt, result[:type]
    assert_equal 2, result[:children].length

    left = result[:children][0]
    assert_equal :concat, left[:type]
    assert_equal 2, left[:children].length
    assert_equal :literal, left[:children][0][:type]
    assert_equal 'a', left[:children][0][:buf]
    assert_equal :quantifier, left[:children][1][:type]

    right = result[:children][1]
    assert_equal :concat, right[:type]
    assert_equal 2, right[:children].length
    assert_equal :literal, right[:children][0][:type]
    assert_equal 'c', right[:children][0][:buf]
    assert_equal :quantifier, right[:children][1][:type]
  end

  def test_multiple_quantifiers
    result = parse('a*{2}')
    assert_equal :quantifier, result[:type]
    assert_equal 2, result[:min]
    assert_equal 2, result[:max]
    assert_equal :greedy, result[:quantifier_type]

    child = result[:child]
    assert_equal :quantifier, child[:type]
    assert_equal 0, child[:min]
    assert_equal false, child[:has_max]
    assert_nil child[:max]
    assert_equal :greedy, child[:quantifier_type]

    child = child[:child]
    assert_equal :literal, child[:type]
    assert_equal 'a', child[:buf]
  end

  def test_assertion_in_concat
    result = parse('^a$')
    assert_equal :concat, result[:type]
    assert_equal 3, result[:children].length
    assert_equal :assertion, result[:children][0][:type]
    assert_equal :begin_of_line, result[:children][0][:assertion_type]
    assert_equal :literal, result[:children][1][:type]
    assert_equal :assertion, result[:children][2][:type]
    assert_equal :end_of_line, result[:children][2][:assertion_type]
  end
end
