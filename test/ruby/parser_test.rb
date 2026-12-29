# frozen_string_literal: true

require_relative 'test_helper'

class ParserTest < Minitest::Test
  include NarakuLightParserCheck

  def limits(**) = Naraku::PatternLimits.new(**)

  def parse(pattern, encoding: Naraku::Encoding::UTF_8, **)
    result = Naraku.parse(pattern, encoding, **).tree
    assert_span_consistency(pattern, result)
    assert_light_parser_agrees(pattern, encoding:, **)
    result
  end

  def assert_parse_error(pattern, message, offset:, length:, encoding: Naraku::Encoding::UTF_8, **)
    assert_light_parser_agrees(pattern, encoding:, **)
    begin
      Naraku.parse(pattern, encoding, **)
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
      assert_equal pattern, e.pattern
      assert_same encoding, e.enc
      return
    end

    assert false, "Expected Naraku::ParseError to be raised for #{pattern.inspect}"
  end

  def collect_parse_warnings(pattern, encoding: Naraku::Encoding::UTF_8, **)
    result = Naraku.parse(pattern, encoding, **)
    assert_span_consistency(pattern, result.tree)
    assert_light_parser_agrees(pattern, encoding:, **)
    result.warnings
  end

  def message_of(warning) = Naraku::C.warning_message(warning.code)

  def places_of(warnings) = warnings.map { [message_of(it), it.offset, it.length] }

  def assert_span_consistency(pattern, root)
    pattern_len = pattern.bytesize
    assert_node_span(root, pattern_len, 0, pattern_len)
  end

  def assert_span_fields(obj, kind, pattern_len, parent_offset, parent_end)
    offset = obj.span_offset
    length = obj.span_length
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
    assert_kind_of Naraku::Node, node
    kind = "node(#{node.type})"
    offset, span_end = assert_span_fields(node, kind, pattern_len, parent_offset, parent_end)

    assert_class_expr_span(node.expr, pattern_len, offset, span_end) if node.type == :char_class
    node.child_nodes.each { assert_node_span(it, pattern_len, offset, span_end) }
  end

  def assert_class_expr_span(expr, pattern_len, parent_offset, parent_end)
    assert_kind_of Naraku::ClassExpr, expr
    offset, span_end = assert_span_fields(expr, "class_expr(#{expr.type})", pattern_len, parent_offset, parent_end)
    expr.child_exprs.each { assert_class_expr_span(it, pattern_len, offset, span_end) }
  end

  def class_sexp(expr)
    expr = expr.expr if expr.type == :char_class
    case expr.type
    when :code then expr.code.chr(Encoding::UTF_8)
    when :range
      [:range, expr.begin_name || expr.begin_code.chr(Encoding::UTF_8),
       expr.end_name || expr.end_code.chr(Encoding::UTF_8)]
    when :char_type then [:char_type, expr.char_type, expr.positive?]
    when :posix_bracket then [:posix_bracket, expr.posix_bracket, expr.positive?]
    when :char_prop then [:char_prop, expr.name, expr.positive?]
    when :char_name then [:char_name, expr.name]
    when :complement then [:complement, class_sexp(expr.child)]
    else [expr.type, *expr.children.map { class_sexp(it) }]
    end
  end

  # ========================================================================
  #
  # Empty pattern:
  #
  # ========================================================================

  def test_empty_pattern
    result = parse('')
    assert_equal :concat, result.type
    assert_equal [], result.children
  end

  def test_default_limits
    assert_equal 100_000, Naraku::PatternLimits::DEFAULT.max_interval_bound
    assert_equal 1_000, Naraku::PatternLimits::DEFAULT.max_parse_depth
    assert_equal 1 << 20, Naraku::PatternLimits::DEFAULT.max_nfa_size
    assert_equal Naraku::PatternLimits::DEFAULT, limits
  end

  # ========================================================================
  #
  # Literals:
  #
  # ========================================================================

  def test_single_literal
    result = parse('a')
    assert_equal :literal, result.type
    assert_equal 'a', result.buf
  end

  def test_multi_char_literal
    result = parse('abc')
    assert_equal :literal, result.type
    assert_equal 'abc', result.buf
  end

  def test_escaped_special_char_as_literal
    result = parse('\*')
    assert_equal :literal, result.type
    assert_equal '*', result.buf
  end

  def test_escaped_plus_as_literal
    result = parse('\+')
    assert_equal :literal, result.type
    assert_equal '+', result.buf
  end

  def test_escaped_question_as_literal
    result = parse('\?')
    assert_equal :literal, result.type
    assert_equal '?', result.buf
  end

  def test_escaped_dot_as_literal
    result = parse('\.')
    assert_equal :literal, result.type
    assert_equal '.', result.buf
  end

  def test_escaped_pipe_as_literal
    result = parse('\|')
    assert_equal :literal, result.type
    assert_equal '|', result.buf
  end

  def test_escaped_caret_as_literal
    result = parse('\^')
    assert_equal :literal, result.type
    assert_equal '^', result.buf
  end

  def test_escaped_dollar_as_literal
    result = parse('\$')
    assert_equal :literal, result.type
    assert_equal '$', result.buf
  end

  def test_escaped_backslash_as_literal
    result = parse('\\\\')
    assert_equal :literal, result.type
    assert_equal '\\', result.buf
  end

  def test_escaped_brace_as_literal
    result = parse('\{')
    assert_equal :literal, result.type
    assert_equal '{', result.buf
  end

  def test_multibyte_literal
    result = parse('あ')
    assert_equal :literal, result.type
    assert_equal 'あ', result.buf
  end

  def test_adjacent_literals_with_multibyte
    result = parse('aあb')
    assert_equal :literal, result.type
    assert_equal 'aあb', result.buf
  end

  def test_node_span_for_literal
    result = parse('abc')
    assert_equal 0, result.span_offset
    assert_equal 3, result.span_length
  end

  # ========================================================================
  #
  # Dot:
  #
  # ========================================================================

  def test_dot
    result = parse('.')
    assert_equal :dot, result.type
    assert_equal false, result.allows_newline?
  end

  def test_dot_allows_newline
    result = parse('.', dot_allows_newline: true)
    assert_equal :dot, result.type
    assert_equal true, result.allows_newline?
  end

  # ========================================================================
  #
  # Assertions:
  #
  # ========================================================================

  def test_assertion_begin_of_line
    result = parse('^')
    assert_equal :assertion, result.type
    assert_equal :begin_of_line, result.assertion_type
    assert_nil result.child
  end

  def test_assertion_end_of_line
    result = parse('$')
    assert_equal :assertion, result.type
    assert_equal :end_of_line, result.assertion_type
    assert_nil result.child
  end

  def test_assertion_word_boundary
    result = parse('\b')
    assert_equal :assertion, result.type
    assert_equal :word_boundary, result.assertion_type
  end

  def test_assertion_non_word_boundary
    result = parse('\B')
    assert_equal :assertion, result.type
    assert_equal :non_word_boundary, result.assertion_type
  end

  def test_assertion_ascii_word_boundary
    result = parse('\b', posix_bracket_is_ascii_only: true)
    assert_equal :assertion, result.type
    assert_equal :word_boundary, result.assertion_type
    assert_equal true, result.ascii_only?
    assert_equal false, parse('\b').ascii_only?
    assert_equal true, parse('(?a)\b').child.ascii_only?
  end

  def test_assertion_non_ascii_word_boundary
    result = parse('\B', posix_bracket_is_ascii_only: true)
    assert_equal :assertion, result.type
    assert_equal :non_word_boundary, result.assertion_type
    assert_equal true, result.ascii_only?
  end

  def test_assertion_grapheme_boundary
    result = parse('(*grapheme_cluster_boundaries)\\y')
    assert_equal :assertion, result.type
    assert_equal :grapheme_boundary, result.assertion_type

    result = parse('\\Y', grapheme_cluster_boundaries: true)
    assert_equal :assertion, result.type
    assert_equal :non_grapheme_boundary, result.assertion_type

    assert_equal [], collect_parse_warnings('(*grapheme_cluster_boundaries)\\y\\Y')
    assert_equal :grapheme_boundary, parse('(*grapheme_cluster_boundaries)(*strict_escapes)\\y').assertion_type

    assert_equal 'y', class_sexp(parse('(*grapheme_cluster_boundaries)[\\y]'))
  end

  def test_grapheme_boundary_escapes_are_unknown_escapes_by_default
    assert_equal 'y', parse('\\y').buf
    assert_equal 'Y', parse('\\Y').buf
    assert_equal 'y', parse('(*grapheme_cluster_boundaries=off)\\y', grapheme_cluster_boundaries: true).buf
    assert_equal :literal, parse('(?:(*grapheme_cluster_boundaries)a)\\y').children.last.type
  end

  def test_assertion_begin_of_string
    result = parse('\A')
    assert_equal :assertion, result.type
    assert_equal :begin_of_string, result.assertion_type
  end

  def test_assertion_end_of_string_strict
    result = parse('\z')
    assert_equal :assertion, result.type
    assert_equal :end_of_string_strict, result.assertion_type
  end

  def test_assertion_end_of_string_loose
    result = parse('\Z')
    assert_equal :assertion, result.type
    assert_equal :end_of_string_loose, result.assertion_type
  end

  def test_assertion_end_of_previous_match
    result = parse('\G')
    assert_equal :assertion, result.type
    assert_equal :end_of_previous_match, result.assertion_type
  end

  # ========================================================================
  #
  # Character types:
  #
  # ========================================================================

  def test_char_type_digit
    result = parse('\d')
    assert_equal :char_type, result.type
    assert_equal :digit, result.char_type
    assert_equal true, result.positive?
  end

  def test_char_type_non_digit
    result = parse('\D')
    assert_equal :char_type, result.type
    assert_equal :digit, result.char_type
    assert_equal false, result.positive?
  end

  def test_char_type_word
    result = parse('\w')
    assert_equal :char_type, result.type
    assert_equal :word, result.char_type
    assert_equal true, result.positive?
  end

  def test_char_type_non_word
    result = parse('\W')
    assert_equal :char_type, result.type
    assert_equal :word, result.char_type
    assert_equal false, result.positive?
  end

  def test_char_type_space
    result = parse('\s')
    assert_equal :char_type, result.type
    assert_equal :space, result.char_type
    assert_equal true, result.positive?
  end

  def test_char_type_non_space
    result = parse('\S')
    assert_equal :char_type, result.type
    assert_equal :space, result.char_type
    assert_equal false, result.positive?
  end

  def test_char_type_hex_digit
    result = parse('\h')
    assert_equal :char_type, result.type
    assert_equal :hex_digit, result.char_type
    assert_equal true, result.positive?
  end

  def test_char_type_non_hex_digit
    result = parse('\H')
    assert_equal :char_type, result.type
    assert_equal :hex_digit, result.char_type
    assert_equal false, result.positive?
  end

  def test_char_type_ascii_only_option
    result = parse('\d', char_type_is_ascii_only: true)
    assert_equal :char_type, result.type
    assert_equal true, result.ascii_only?
  end

  def test_char_type_ignore_case_option
    result = parse('\w', ignore_case: true)
    assert_equal :char_type, result.type
    assert_equal true, result.ignore_case?
  end

  # ========================================================================
  #
  # Unicode escapes:
  #
  # ========================================================================

  def test_unicode_escape_fixed
    result = parse('\u0061')
    assert_equal :literal, result.type
    assert_equal 'a', result.buf

    result = parse('\u3042')
    assert_equal :literal, result.type
    assert_equal 'あ', result.buf
  end

  def test_unicode_escape_variable
    result = parse('\u{61}')
    assert_equal :literal, result.type
    assert_equal 'a', result.buf

    result = parse('\u{3042}')
    assert_equal :literal, result.type
    assert_equal 'あ', result.buf

    result = parse('\u{1F308}')
    assert_equal :literal, result.type
    assert_equal "\u{1F308}", result.buf
  end

  def test_unicode_escape_multiple
    result = parse('\u{61 62 63}')
    assert_equal :literal, result.type
    assert_equal 'abc', result.buf

    result = parse('\u{3042 3044}')
    assert_equal :literal, result.type
    assert_equal 'あい', result.buf
  end

  def test_unicode_escape_whitespace
    result = parse('\u{  61  }')
    assert_equal :literal, result.type
    assert_equal 'a', result.buf

    result = parse("\\u{61\t62}")
    assert_equal :literal, result.type
    assert_equal 'ab', result.buf
  end

  def test_unicode_escape_large_code_point
    result = parse('\u{10FFFF}')
    assert_equal :literal, result.type
    assert_equal "\u{10FFFF}", result.buf

    assert_parse_error('\u{110000}', 'code point is out of range', offset: 3, length: 6)
    assert_parse_error('\u{10FFFFF}', 'code point is out of range', offset: 3, length: 7)
    assert_parse_error('\u{11FFFF}', 'code point is out of range', offset: 3, length: 6)
  end

  def test_unicode_escape_surrogate
    assert_parse_error('\u{D800}', 'invalid code point', offset: 3, length: 4)
    assert_parse_error('\u{DFFF}', 'invalid code point', offset: 3, length: 4)
  end

  def test_unicode_escape_encoding_constraint
    assert_equal 'A', parse('\u0041', encoding: Naraku::Encoding::US_ASCII).buf.b
    assert_equal "\x7F", parse('\u{7F}', encoding: Naraku::Encoding::SHIFT_JIS).buf.b
    assert_parse_error('\u0080', 'non-ASCII Unicode escape sequence in non-Unicode encoding', offset: 2, length: 4, encoding: Naraku::Encoding::US_ASCII)
    assert_parse_error('\u{80}', 'non-ASCII Unicode escape sequence in non-Unicode encoding', offset: 3, length: 2, encoding: Naraku::Encoding::US_ASCII)
    assert_parse_error('\u{41 3042}', 'non-ASCII Unicode escape sequence in non-Unicode encoding', offset: 6, length: 4, encoding: Naraku::Encoding::SHIFT_JIS)
  end

  def test_unicode_escape_errors
    assert_parse_error('\u', 'incomplete Unicode escape sequence', offset: 0, length: 2)
    assert_parse_error('\u123', 'incomplete Unicode escape sequence', offset: 0, length: 5)
    assert_parse_error('\u123G', 'incomplete Unicode escape sequence', offset: 0, length: 5)
    assert_parse_error('\u{61', 'unterminated escape sequence of codes', offset: 0, length: 3)
    assert_parse_error('a\u{61 62', 'unterminated escape sequence of codes', offset: 1, length: 3)
    assert_parse_error('\u{61 \\', 'invalid hexadecimal digit in escape sequence', offset: 6, length: 1)
    assert_parse_error('\u{G}', 'invalid hexadecimal digit in escape sequence', offset: 3, length: 1)
    assert_parse_error('\u{}', 'empty braces of escape sequence', offset: 0, length: 4)
  end

  # ========================================================================
  #
  # Strings under `(*string_escapes)`:
  #
  # ========================================================================

  def spans_of(*exprs) = exprs.map { [it.span_offset, it.span_length] }

  def test_string_escape_is_one_literal
    result = parse('(*string_escapes)\u{61 62}+')
    assert_pattern { result => Naraku::Node::Quantifier[min: 1, max: nil] }
    assert_pattern { result.child => Naraku::Node::Literal[buf: 'ab', span_offset: 17, span_length: 9] }
    assert_equal 'ab', parse('(*string_escapes)\x{61 62}{2}').child.buf
    assert_equal 'ab', parse('\u{61 62}+', string_escapes: true).child.buf
    assert_equal 'あい', parse('(*string_escapes)\u{3042 3044}?').child.buf
    result = parse('(*string_escapes)s\u{73 73}t')
    assert_pattern { result => Naraku::Node::Literal[buf: 'ssst', span_offset: 17, span_length: 11] }
    result = parse('(*string_escapes)a\u{ 62 }+')
    assert_equal %w[a b], [result.children[0].buf, result.children[1].child.buf]
    children = parse('(*string_escapes)(?:(*string_escapes=off)\u{61 62}+)').child.children
    assert_equal([[:literal, 'a'], [:quantifier, 'b']], children.map { [it.type, (it.type == :quantifier ? it.child : it).buf] })
  end

  def test_string_escape_errors
    assert_parse_error('(*string_escapes)\u{61 D800}+', 'invalid code point', offset: 23, length: 4)
    assert_parse_error('(*string_escapes)\x{61 110000}+', 'code point is out of range', offset: 23, length: 6)
    assert_parse_error('(*string_escapes)\u{61 62', 'unterminated escape sequence of codes', offset: 17, length: 3)
    assert_parse_error('(*string_escapes)\u{61 G}', 'invalid hexadecimal digit in escape sequence', offset: 23, length: 1)
    assert_parse_error('(*string_escapes)[\u{61 D800}]', 'invalid code point', offset: 24, length: 4)
    assert_parse_error('(*string_escapes)[\q{\x{61 110000}}]', 'code point is out of range', offset: 27, length: 6)
  end

  def test_string_items_in_char_class
    assert_equal [:union, 'a', [:string, 'a', 'b']], class_sexp(parse('(*string_escapes)[a\u{61 62}]'))
    expr = parse('(*string_escapes)[\u{61 62}]').expr
    assert_equal [:string, 'a', 'b'], class_sexp(expr)
    assert_equal [[18, 9], [18, 6], [24, 3]], spans_of(expr, *expr.children)
    assert_equal [:union, [:string, 'a', 'b', 'c'], [:string, 'a', 'b']],
                 class_sexp(parse('(*string_escapes)[\x{61 62 63}\u{61 62}]'))
    assert_equal [:string, 'a', 'b'], class_sexp(parse('[\u{61 62}]', string_escapes: true))
    assert_equal 'a', class_sexp(parse('(*string_escapes)[\u{ 61 }]'))
    assert_equal [:union, 'a', [:range, 'b', 'z']], class_sexp(parse('[\u{61 62}-z]'))
    assert_equal [:complement, [:string, 'a', 'b']], class_sexp(parse('(*string_escapes)[^\u{61 62}]'))
    assert_equal [:intersection, [:string, 'a', 'b'], 'c'], class_sexp(parse('(*string_escapes)[\u{61 62}&&c]'))
    assert_equal [:union, 'a', [:char_name, 'KEYCAP NUMBER SIGN']],
                 class_sexp(parse('(*character_names)(*string_escapes)[a\N{KEYCAP NUMBER SIGN}]'))
  end

  def test_string_disjunction
    expr = parse('(*string_escapes)[\q{ab|c|}]').expr
    assert_equal [:union, [:string, 'a', 'b'], 'c', [:string]], class_sexp(expr)
    assert_equal [[18, 9], [21, 2], [24, 1], [26, 0]], spans_of(expr, *expr.children)
    assert_equal([['a', 18, 5]], [parse('(*string_escapes)[\q{a}]').expr].map { [class_sexp(it), *spans_of(it)[0]] })
    assert_equal([[[:string], 18, 4]], [parse('(*string_escapes)[\q{}]').expr].map { [class_sexp(it), *spans_of(it)[0]] })
    assert_equal([[[:string, 'a', 'b'], 18, 6]],
                 [parse('(*string_escapes)[\q{ab}]').expr].map { [class_sexp(it), *spans_of(it)[0]] })
    assert_equal [:union, 'x', [:union, [:string], 'a']], class_sexp(parse('(*string_escapes)[x\q{|a}]'))
    assert_equal [:string, '[', 'a', '-', ']', ' ', '&', '&'], class_sexp(parse('(*string_escapes)[\q{[a-] &&}]'))
    assert_equal [:string, 'a', ' ', 'b'], class_sexp(parse('(*string_escapes)[\q{a b}]', extended_mode: true))
    assert_equal [:union, [:string, 'a', '|', 'b'], '}', '\\'], class_sexp(parse('(*string_escapes)[\q{a\|b|\}|\\\\}]'))
    assert_equal [:union, [:string, 'a', 'b', 'c'], 'A'], class_sexp(parse('(*string_escapes)[\q{\u{61 62}c|\x41}]'))
    assert_equal [:string, 'a', 'b'], class_sexp(parse("(*string_escapes)[\\q{a\\\nb}]"))
    assert_equal [:string, [:char_name, 'KEYCAP NUMBER SIGN'], '!'],
                 class_sexp(parse('(*character_names)(*string_escapes)[\q{\N{KEYCAP NUMBER SIGN}!}]'))
    assert_equal [:intersection, [:union, [:string, 'a', 'b'], 'c'], [:union, [:string, 'a', 'b'], 'd']],
                 class_sexp(parse('(*string_escapes)[\q{ab|c}&&\q{ab|d}]'))
    assert_equal [:complement, [:string]], class_sexp(parse('(*string_escapes)[^\q{}]'))
    assert_equal [:string, 'a', 'b'], class_sexp(parse('(*strict_escapes)(*string_escapes)[\q{ab}]'))
  end

  def test_unknown_escape_q
    assert_equal 'q{ab}', parse('(*string_escapes)\q{ab}').buf
    assert_equal [:union, 'q', '{', 'a', 'b', '}'], class_sexp(parse('[\q{ab}]'))
    assert_equal 'q', class_sexp(parse('(*string_escapes)[\q]'))
    assert_equal [:union, 'q', 'a'], class_sexp(parse('(*string_escapes)[\qa]'))
    assert_equal [:string, 'a', 'q'], class_sexp(parse('(*string_escapes)[\q{a\q}]'))
    assert_parse_error('(*strict_escapes)(*string_escapes)\q{ab}', 'unknown escape sequence', offset: 34, length: 2)
    assert_parse_error('(*strict_escapes)[\q{ab}]', 'unknown escape sequence', offset: 18, length: 2)
    assert_parse_error('(*strict_escapes)(*string_escapes)[\q]', 'unknown escape sequence', offset: 35, length: 2)
  end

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
    assert_equal :concat, result.type
    assert_equal 0, result.children.size

    result = parse("\\\r\n")
    assert_equal :concat, result.type
    assert_equal 0, result.children.size
  end

  def test_hex_escape
    result = parse('\x61')
    assert_equal :literal, result.type
    assert_equal 'a', result.buf

    result = parse('\x1')
    assert_equal :literal, result.type
    assert_equal "\x01", result.buf

    result = parse('\x7F')
    assert_equal :literal, result.type
    assert_equal "\x7F", result.buf
  end

  def test_octal_escape
    result = parse('\0')
    assert_equal :literal, result.type
    assert_equal "\0", result.buf

    result = parse('\012')
    assert_equal :literal, result.type
    assert_equal "\n", result.buf

    result = parse('\123')
    assert_equal :literal, result.type
    assert_equal 'S', result.buf

    result = parse('\07')
    assert_equal :literal, result.type
    assert_equal "\a", result.buf
  end

  def test_escape_of_non_printable_character_in_name
    assert_equal 'aあ', parse('\p{a\あ}').name
    assert_equal "a\x01", parse("\\p{a\\\x01}").name
    assert_equal 'aあ', parse('\N{a\あ}', character_names: true).name
    result = parse('(?<a\あ>x)\k<aあ>')
    assert_equal [1], result.children[1].resolved_capture_nums
  end

  def test_escape_of_non_ascii_character_after_meta_and_control
    assert_parse_error('\M-\あ', 'invalid code in \M- escape sequence', offset: 0, length: 7)
    assert_parse_error('\c\あ', 'invalid code in \c/\C- escape sequence', offset: 0, length: 6)
    assert_parse_error('\xE3\あ', 'incomplete escaped byte sequence', offset: 0, length: 4)
  end

  def test_octal_escape_above_a_byte
    assert_parse_error('\400', 'too large octal escape sequence', offset: 0, length: 4)
    assert_parse_error('\777', 'too large octal escape sequence', offset: 0, length: 4)
    assert_parse_error('[\400]', 'too large octal escape sequence', offset: 1, length: 4)

    result = parse('\0400')
    assert_equal :literal, result.type
    assert_equal ' 0', result.buf
  end

  def test_comment_group
    result = parse('a(?#comment)b')
    assert_equal :literal, result.type
    assert_equal 'ab', result.buf

    result = parse('a(?#x\)y)b')
    assert_equal :literal, result.type
    assert_equal 'ab', result.buf

    assert_parse_error('a(?#abc', 'unterminated group', offset: 1, length: 3)
    assert_parse_error('a(?#abc\)', 'unterminated group', offset: 1, length: 3)
  end

  def test_meta_control_escape
    result = parse('\M-a', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result.type
    assert_equal [0xE1], result.buf.bytes

    result = parse('\C-a', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result.type
    assert_equal "\x01", result.buf

    result = parse('\ca', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result.type
    assert_equal "\x01", result.buf

    result = parse('\C-?', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result.type
    assert_equal "\x7F", result.buf

    result = parse('\c?', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result.type
    assert_equal "\x7F", result.buf

    result = parse('\C-\q', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result.type
    assert_equal "\x11", result.buf

    result = parse('\c\q', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result.type
    assert_equal "\x11", result.buf

    result = parse('\M-\C-a', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result.type
    assert_equal [0x81], result.buf.bytes

    result = parse('\M-\ca', encoding: Naraku::Encoding::ASCII_8BIT)
    assert_equal :literal, result.type
    assert_equal [0x81], result.buf.bytes
  end

  # As in Ruby's literals: `\C-x` is `x & 0x9F`, and `\M-x` is `x | 0x80`.
  def test_meta_control_escape_of_bytes_with_the_high_bit
    {
      '\C-\xE1' => 0x81, '\c\xE1' => 0x81, '\C-\M-a' => 0x81, '\c\M-a' => 0x81, '\M-\C-a' => 0x81,
      '\C-\M-?' => 0x9F, '\M-\C-?' => 0xFF, '\C-\x41' => 0x01, '\M-\x41' => 0xC1, '\C-\\\\' => 0x1C
    }.each do |pattern, byte|
      result = parse(pattern, encoding: Naraku::Encoding::ASCII_8BIT)
      assert_equal [:literal, [byte]], [result.type, result.buf.bytes], pattern
    end
  end

  def test_standard_escapes
    assert_equal "\n", parse('\n').buf
    assert_equal "\t", parse('\t').buf
    assert_equal "\r", parse('\r').buf
    assert_equal "\f", parse('\f').buf
    assert_equal "\v", parse('\v').buf
    assert_equal "\a", parse('\a').buf
    assert_equal "\e", parse('\e').buf
  end

  def test_multibyte_escaped_sequence
    result = parse('\xe3\x81\x82')
    assert_equal :literal, result.type
    assert_equal 'あ', result.buf

    result = parse('\343\201\202')
    assert_equal :literal, result.type
    assert_equal 'あ', result.buf
  end

  def test_escape_errors
    assert_parse_error('\x', 'incomplete \x escape sequence', offset: 0, length: 2)
    assert_parse_error('\xG', 'incomplete \x escape sequence', offset: 0, length: 2)
    assert_parse_error('\M', 'incomplete \M- escape sequence', offset: 0, length: 2)
    assert_parse_error('\M-', 'incomplete \M- escape sequence', offset: 0, length: 3)
    assert_parse_error('\c', 'incomplete \c/\C- escape sequence', offset: 0, length: 2)
    assert_parse_error('\C-', 'incomplete \c/\C- escape sequence', offset: 0, length: 3)
    assert_parse_error('\M-\M-a', 'duplicate \M- escape sequence', offset: 0, length: 5)
    assert_parse_error('\C-\C-a', 'duplicate \c/\C- escape sequence', offset: 0, length: 5)
    assert_parse_error('\C-あ', 'invalid code in \c/\C- escape sequence', offset: 0, length: 6)
    assert_parse_error('\cあ', 'invalid code in \c/\C- escape sequence', offset: 0, length: 5)
    assert_parse_error('\M-あ', 'invalid code in \M- escape sequence', offset: 0, length: 6)
    assert_parse_error('\xE3\C-あ', 'invalid code in \c/\C- escape sequence', offset: 4, length: 6)
    assert_parse_error('\xe3', 'incomplete escaped byte sequence', offset: 0, length: 4)
    assert_parse_error('\xe3\x81', 'incomplete escaped byte sequence', offset: 0, length: 8)
    assert_parse_error('\xe3a', 'incomplete escaped byte sequence', offset: 0, length: 4)
    assert_parse_error('\xED\xA0\x80', 'invalid escaped byte sequence', offset: 0, length: 12)
  end

  WIDE_ENCODINGS = { Naraku::Encoding::UTF_16LE => 'UTF-16LE', Naraku::Encoding::UTF_32LE => 'UTF-32LE' }.freeze

  def test_control_escapes_are_characters_in_wide_encodings
    escapes = {
      '\a' => "\a", '\t' => "\t", '\n' => "\n", '\v' => "\v", '\f' => "\f", '\r' => "\r", '\e' => "\e",
      '\\\\' => '\\', '\.' => '.', '\-' => '-'
    }
    WIDE_ENCODINGS.each do |encoding, name|
      escapes.each do |pattern, char|
        result = parse(pattern.encode(name).b, encoding:)
        assert_equal [:literal, char.encode(name).b], [result.type, result.buf.b], "#{pattern} in #{name}"
      end

      assert_equal "\n", class_sexp(parse('[\n]'.encode(name).b, encoding:))
      assert_equal "\b", class_sexp(parse('[\b]'.encode(name).b, encoding:))
      assert_equal [:range, "\t", "\r"], class_sexp(parse('[\t-\r]'.encode(name).b, encoding:))
      assert_equal [:string, "\n", "\t"],
                   class_sexp(parse('(*string_escapes)[\q{\n\t}]'.encode(name).b, encoding:))

      result = parse('(?<a\tb>x)\k<a\tb>'.encode(name).b, encoding:)
      assert_equal "a\tb".encode(name).b, result.children[0].name.b
      assert_equal [1], result.children[1].resolved_capture_nums
      assert_equal 'a-b'.encode(name).b, parse('\p{a\-b}'.encode(name).b, encoding:).name.b
    end
  end

  def test_control_escapes_after_meta_and_control_are_bytes
    { '\M-\n' => 0x8A, '\c\\\\' => 0x1C, '\C-\t' => 0x09, '\M-\C-\e' => 0x9B }.each do |pattern, byte|
      result = parse(pattern, encoding: Naraku::Encoding::ASCII_8BIT)
      assert_equal [:literal, [byte]], [result.type, result.buf.bytes], pattern
    end

    utf16 = Naraku::Encoding::UTF_16LE
    assert_equal "\u008A\u001C".encode('UTF-16LE').b,
                 parse('\M-\n\x00\c\\\\\x00'.encode('UTF-16LE').b, encoding: utf16).buf.b
    assert_parse_error('\M-\n'.encode('UTF-16LE').b, 'incomplete escaped byte sequence',
                       offset: 0, length: 10, encoding: utf16)
  end

  def test_control_escape_ends_run_of_byte_escapes
    assert_equal "あ\n", parse('\xE3\x81\x82\n').buf
    assert_parse_error('\xE3\x81\n', 'incomplete escaped byte sequence', offset: 0, length: 8)
    assert_parse_error('\xE3\\\\', 'incomplete escaped byte sequence', offset: 0, length: 4)
    assert_parse_error('\xE3\x{81}', 'incomplete escaped byte sequence', offset: 0, length: 4)

    utf16 = Naraku::Encoding::UTF_16LE
    assert_equal "A\n".encode('UTF-16LE').b, parse('\x41\x00\n'.encode('UTF-16LE').b, encoding: utf16).buf.b
    assert_parse_error('\x41\n'.encode('UTF-16LE').b, 'incomplete escaped byte sequence',
                       offset: 0, length: 8, encoding: utf16)
    assert_parse_error('[\x41\n]'.encode('UTF-16LE').b, 'incomplete escaped byte sequence',
                       offset: 2, length: 8, encoding: utf16)
  end

  def test_escaped_backslash_ends_run_of_byte_escapes
    w31j = Naraku::Encoding::WINDOWS_31J
    assert_equal '表'.encode('Windows-31J').b, parse('\x95\x5C'.b, encoding: w31j).buf.b
    assert_parse_error('\x95\\\\'.b, 'incomplete escaped byte sequence', offset: 0, length: 4, encoding: w31j)
  end

  def test_back_reference_ends_run_of_byte_escapes
    utf16 = Naraku::Encoding::UTF_16LE
    to_utf16 = ->(s) { s.encode('UTF-16LE').b }
    assert_parse_error(to_utf16['(a)\x41\1'], 'incomplete escaped byte sequence',
                       offset: 6, length: 8, encoding: utf16)
    assert_parse_error(to_utf16['\x41\1'], 'incomplete escaped byte sequence', offset: 0, length: 8, encoding: utf16)
    assert_parse_error(to_utf16["#{'(a)' * 12}\\x41\\12"], 'incomplete escaped byte sequence',
                       offset: 72, length: 8, encoding: utf16)
    assert_parse_error('(a)\xE3\1', 'incomplete escaped byte sequence', offset: 3, length: 4)
    assert_equal 0x0A41.chr(Encoding::UTF_16LE).b,
                 parse(to_utf16["#{'(a)' * 11}\\x41\\12"], encoding: utf16).children.last.buf.b
    assert_equal 0x4141.chr(Encoding::UTF_16LE).b, parse(to_utf16['\x41\101'], encoding: utf16).buf.b

    assert_equal 0x0141.chr(Encoding::UTF_8), class_sexp(parse(to_utf16['(a)[\x41\1]'], encoding: utf16).children[1])
    assert_equal to_utf16['a'] + 0x0141.chr(Encoding::UTF_16LE).b,
                 parse(to_utf16['(?<a\x41\1>x)'], encoding: utf16).name.b
  end

  UNKNOWN_ESCAPES = {
    '\\p' => [0, 2], '\\pL' => [0, 2], '\\P' => [0, 2], '\\k' => [0, 2], '\\ka' => [0, 2], '\\g' => [0, 2],
    '\\ga' => [0, 2], '\\i' => [0, 2], '\\N' => [0, 2], '\\O' => [0, 2], '\\o{101}' => [0, 2], '\\Q' => [0, 2],
    '\\E' => [0, 2], '\\80' => [0, 2], '\\91' => [0, 2], '\\y' => [0, 2], '\\Y' => [0, 2], '\\N{A}' => [0, 2],
    '[\\R]' => [1, 2], '[\\X]' => [1, 2], '[\\G]' => [1, 2], '[\\A]' => [1, 2], '[\\K]' => [1, 2], '[\\y]' => [1, 2],
    '[\\k]' => [1, 2], '[\\8]' => [1, 2], '[\\pL]' => [1, 2], '[\\N{A}]' => [1, 2],
    '\\c\\i' => [0, 4], '\\C-\\8' => [0, 5], '\\c\\pL' => [0, 4], '[\\c\\R]' => [1, 4]
  }.freeze

  def test_warning_for_unknown_escapes
    UNKNOWN_ESCAPES.each do |pattern, (offset, length)|
      warnings = collect_parse_warnings(pattern)
      assert_equal [['unknown escape sequence', offset, length]], places_of(warnings), pattern
    end
  end

  def test_unknown_escape_is_the_letter_itself
    assert_pattern { parse('\\pL') => Naraku::Node::Literal[buf: 'pL', ignore_case?: false, case_fold: Naraku::CaseFold::DEFAULT] }
    assert_equal 'i', parse('\\i').buf
  end

  def test_error_unknown_escape_under_strict_escapes
    UNKNOWN_ESCAPES.each do |pattern, (offset, length)|
      assert_parse_error("(*strict_escapes)#{pattern}", 'unknown escape sequence', offset: offset + 17, length:)
      assert_parse_error(pattern, 'unknown escape sequence', offset:, length:, strict_escapes: true)
    end
  end

  def test_escapes_of_other_characters_have_no_warning
    ['\\!', '\\-', '\\_', "\\\u3042", '[\\!]', '(a)\\1', '\\12', '[\\1]', '\\x41', '[\\b]',
     '\\cd', '\\c\\n', '\\c\\s', '\\c\\b', '\\c\\.', '\\C-\\x41', '\\c\\101'].each do |pattern|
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
    assert_equal 'literal `]` outside character class', message_of(warnings[0])
    assert_equal 0, warnings[0].offset
    assert_equal 1, warnings[0].length
  end

  # ========================================================================
  #
  # Line continuations:
  #
  # ========================================================================

  def test_line_continuation_is_dropped
    assert_equal 'ab', parse("a\\\nb").buf
    assert_equal 'ab', parse("a\\\r\nb").buf
    assert_equal 'ab', parse("a\\\n\\\r\n\\\nb").buf
    result = parse("a\\\n")
    assert_pattern { result => Naraku::Node::Literal[buf: 'a', span_offset: 0, span_length: 1] }
    assert_pattern { parse("\\\r\n") => Naraku::Node::Concat[children: []] }
    assert_equal 'a\\b', parse("a\\\\\\\nb").buf
  end

  def test_escaped_backslash_followed_by_newline_is_not_a_line_continuation
    assert_equal "a\\\nb", parse("a\\\\\nb").buf
    assert_equal [:union, '\\', "\n"], class_sexp(parse("[\\\\\n]"))
    assert_equal 'ab', parse("a#c\\\\\nb", extended_mode: true).buf
    assert_equal 'ab', parse("a(?#c\\\\\n)b").buf
  end

  def test_backslash_followed_by_lone_carriage_return
    assert_equal "a\rb", parse("a\\\rb").buf
    assert_equal "\r", parse("\\\r").buf
    assert_equal "\r", class_sexp(parse("[\\\r]"))
  end

  def test_line_continuation_in_names
    result = parse("(?<a\\\nb>x)")
    assert_pattern { result => { name: 'ab', name_offset: 3, name_length: 4 } }
    result = parse("(?'a\\\r\nb'x)")
    assert_pattern { result => { name: 'ab', name_offset: 3, name_length: 5 } }
    _, back_ref = parse("(?<ab>x)\\k<a\\\nb>").children
    assert_pattern { back_ref => Naraku::Node::BackRef[name: 'ab', resolved_capture_nums: [1]] }
    _, back_ref = parse("(?<ab>x)\\k'a\\\nb'").children
    assert_pattern { back_ref => Naraku::Node::BackRef[name: 'ab', resolved_capture_nums: [1]] }
    _, back_ref = parse("(x)\\k<\\\n1>").children
    assert_pattern { back_ref => Naraku::Node::BackRef[capture_num: 1] }
    _, back_ref = parse("(?<ab>x)\\k<ab+\\\n0>").children
    assert_pattern { back_ref => Naraku::Node::BackRef[name: 'ab', has_depth?: true, depth: 0] }
    _, back_ref = parse("(?<ab>x)\\k<a\\\nb-1>").children
    assert_pattern { back_ref => Naraku::Node::BackRef[name: 'ab', has_depth?: true, depth: -1] }
    _, call = parse("(?<n>x)\\g<\\\nn>").children
    assert_pattern { call => Naraku::Node::Call[name: 'n', resolved_capture_num: 1] }
    call, = parse("\\g<+\\\n1>(x)").children
    assert_pattern { call => Naraku::Node::Call[capture_num: 1] }
    _, conditional = parse("(?<ab>x)(?(<a\\\nb>)y|z)").children
    assert_pattern { conditional => Naraku::Node::Conditional[name: 'ab', resolved_capture_nums: [1]] }
    _, conditional = parse("(?<ab>x)(?('a\\\nb')y|z)").children
    assert_pattern { conditional => Naraku::Node::Conditional[name: 'ab', resolved_capture_nums: [1]] }
    _, conditional = parse("(x)(?(\\\n1)y|z)").children
    assert_pattern { conditional => Naraku::Node::Conditional[capture_num: 1] }
    result = parse("\\p{L\\\nu}")
    assert_pattern { result => { name: 'Lu', positive?: true, name_offset: 3, name_length: 4 } }
    result = parse("\\p{\\\n^Lu}")
    assert_pattern { result => { name: 'Lu', positive?: false, name_offset: 6, name_length: 2 } }
    result = parse("\\N{LATIN SMALL\\\n LETTER A}", character_names: true)
    assert_pattern { result => { name: 'LATIN SMALL LETTER A', name_offset: 3, name_length: 22 } }
    expr = parse("[\\N{LATIN SMALL LETTER A}-\\N{LATIN SMALL\\\n LETTER Z}]", character_names: true).expr
    assert_pattern { expr => Naraku::ClassExpr::Range[end_name: 'LATIN SMALL LETTER Z', end_name_offset: 29, end_name_length: 22] }
    assert_equal [:posix_bracket, :alpha, true], class_sexp(parse("[[:al\\\npha:]]"))
    assert_parse_error("(?<\\\n1>x)", 'invalid group name', offset: 3, length: 3)
  end

  def test_line_continuation_in_constructs
    result = parse("a{2,\\\n3}")
    assert_pattern { result => Naraku::Node::Quantifier[min: 2, max: 3, span_offset: 0, span_length: 8] }
    assert_pattern { parse("a{\\\n,3}") => Naraku::Node::Quantifier[min: 0, max: 3] }
    assert_pattern { parse("a*\\\n?") => Naraku::Node::Quantifier[quantifier_type: :reluctant] }
    result = parse("(?i\\\nm:a)")
    assert_equal [:group, true], [result.type, result.child.ignore_case?]
    assert_equal :group, parse("(?\\\n:a)").type
    assert_equal :group, parse("(\\\n?:a)").type
    assert_equal :positive_lookbehind, parse("(?<\\\n=a)").assertion_type
    assert_equal 'ab', parse("a(?\\\n#c)b").buf
    assert_equal Naraku::CaseFold.new(kind: :simple), case_fold_of("(*case_fold\\\n=simple)a")
    assert_parse_error("(*strict\\\n_escapes)\\i", 'unknown escape sequence', offset: 19, length: 2)
    assert_parse_error("(\\\n*strict_escapes)\\i", 'unknown escape sequence', offset: 19, length: 2)
    assert_equal 'a', parse("\\u{61\\\n}").buf
    assert_equal 'ab', parse("\\u{61 \\\n62}").buf
    assert_equal 'a', parse("\\u00\\\n61").buf
    assert_equal 'A', parse("\\x{4\\\n1}").buf
    assert_equal 'A', parse("\\x4\\\n1").buf
    assert_equal "\n", parse("\\0\\\n12").buf
    assert_pattern { parse("\\p\\\n{Lu}") => Naraku::Node::CharProp[name: 'Lu'] }
    _, back_ref = parse("(?<ab>x)\\k\\\n<ab>").children
    assert_pattern { back_ref => Naraku::Node::BackRef[name: 'ab'] }
    assert_equal 'A', parse("\\x\\\n41").buf
    assert_equal "\x01", parse("\\c\\\nA").buf
    assert_equal 'aA', parse("(?<a\\x\\\n41>x)").name
  end

  def test_line_continuation_in_char_classes
    assert_equal [:range, 'a', 'c'], class_sexp(parse("[a\\\n-c]"))
    assert_equal [:intersection, 'a', 'b'], class_sexp(parse("[a&\\\n&b]"))
    assert_equal [:complement, 'a'], class_sexp(parse("[\\\n^a]"))
    assert_equal 'a', class_sexp(parse("[a\\\r\n]"))
    assert_equal [:string, 'a', 'b'], class_sexp(parse("(*string_escapes)[\\q\\\n{ab}]"))
    assert_equal [:string, 'a', 'b'], class_sexp(parse("(*string_escapes)[\\q{a\\\r\nb}]"))
  end

  def test_line_continuation_in_comments
    assert_equal 'ab', parse("a(?#c\\\n)b").buf
    assert_equal 'a', parse("a#c\\\nb", extended_mode: true).buf
    assert_equal 'ab', parse("a#c\\\nd\nb", extended_mode: true).buf
    assert_equal 'a', parse("a#c\\\r\nb", extended_mode: true).buf
  end

  def test_line_continuation_spans
    quantifier, literal = parse("a*\\\nb").children
    assert_equal [[0, 2], [4, 1]], spans_of(quantifier, literal)
    quantifier, = parse("a{2}\\\nb").children
    assert_pattern { quantifier => { span_offset: 0, span_length: 4 } }
    back_ref, = parse("\\1\\\na(x)").children
    assert_pattern { back_ref => { span_offset: 0, span_length: 2 } }
    assert_equal [['unknown escape sequence', 0, 2]], places_of(collect_parse_warnings("\\k\\\na"))
    assert_parse_error("*\\\n", 'nothing to repeat', offset: 0, length: 1)
    assert_parse_error("(?i\\\nz)", 'undefined inline flag', offset: 5, length: 1)
  end

  def test_line_continuation_in_shift_jis
    sjis = Naraku::Encoding::SHIFT_JIS
    so = 'ソ'.encode('Shift_JIS').b
    assert_equal "\x83\x5C".b, so
    assert_equal "#{so}\nb".b, parse("#{so}\nb".b, encoding: sjis).buf.b
    assert_equal "#{so}b".b, parse("#{so}\\\nb".b, encoding: sjis).buf.b
    assert_equal "#{so}\n".b, parse("(?<#{so}\n>x)".b, encoding: sjis).name.b
  end

  def test_line_continuation_in_utf16le
    utf16 = Naraku::Encoding::UTF_16LE
    ab = 'ab'.encode('UTF-16LE').b
    assert_equal ab, parse("a\\\nb".encode('UTF-16LE').b, encoding: utf16).buf.b
    assert_equal ab, parse("(?<a\\\r\nb>x)".encode('UTF-16LE').b, encoding: utf16).name.b
  end

  # ========================================================================
  #
  # Unicode properties:
  #
  # ========================================================================

  def test_char_prop
    [['\p{Lu}', 'Lu', true], ['\p{L}', 'L', true], ['\P{Lu}', 'Lu', false], ['\P{Digit}', 'Digit', false],
     ['\p{^Lu}', 'Lu', false], ['\P{^Digit}', 'Digit', true]].each do |pattern, name, is_positive|
      result = parse(pattern)
      assert_equal [:char_prop, name, is_positive], [result.type, result.name, result.positive?], pattern
      refute_respond_to result, :char_prop, pattern
    end

    assert_equal 'Lu', parse('\p{\u004c\u0075}').name
    assert_equal 'Lu', parse('\p{\u{4c 75}}').name
    assert_equal 'Lu', parse('\p{\u{4c}u}').name

    result = parse('\p{Lu}')
    assert_equal [3, 2], [result.name_offset, result.name_length]
    result = parse('\p{^Lu}')
    assert_equal [4, 2], [result.name_offset, result.name_length]
    result = parse('\p{\x4c\x75}')
    assert_equal ['Lu', 3, 8], [result.name, result.name_offset, result.name_length]
    expr = parse('[a\p{Lu}]').expr.children[1]
    assert_equal [:char_prop, 5, 2], [expr.type, expr.name_offset, expr.name_length]
  end

  def test_char_prop_names_are_not_looked_up
    assert_equal 'Foo', parse('\p{Foo}').name
    assert_equal 'Newline', parse('\p{Newline}').name
    result = parse('\p{RGI_Emoji}')
    assert_equal [:char_prop, 'RGI_Emoji', true, false, false],
                 [result.type, result.name, result.positive?, result.string_escapes?, result.class_sets?]
    result = parse('(*string_escapes)(*class_sets)\P{RGI_Emoji}')
    assert_equal [:char_prop, 'RGI_Emoji', false, true, true],
                 [result.type, result.name, result.positive?, result.string_escapes?, result.class_sets?]
    result = parse('(*class_sets)\p{RGI_Emoji}')
    assert_equal [false, true], [result.string_escapes?, result.class_sets?]
    assert_equal [:char_prop, 'RGI_Emoji', true], class_sexp(parse('[\p{RGI_Emoji}a]'))[1]
    assert_equal [:complement, [:char_prop, 'RGI_Emoji', true]], class_sexp(parse('[^\p{RGI_Emoji}]', class_sets: true))
    assert_equal 'Greek', parse('\p{Greek}', encoding: Naraku::Encoding::ISO_8859_1).name
  end

  def test_char_name
    result = parse('\N{LATIN SMALL LETTER A}', character_names: true)
    assert_equal [:char_name, 'LATIN SMALL LETTER A', false], [result.type, result.name, result.string_escapes?]
    assert_equal [0, 24], [result.span_offset, result.span_length]
    assert_equal 'BED', parse('\N{BED}', character_names: true).name
    assert_equal 'LATIN SMALL LETTER A', parse('(?x)\N{LATIN SMALL LETTER A}', character_names: true).child.name
    result = parse('a\N{LATIN SMALL LETTER B}c', character_names: true)
    assert_equal(%i[literal char_name literal], result.children.map(&:type))
    result = parse('a\N{LATIN SMALL LETTER B}*', character_names: true)
    assert_equal :char_name, result.children[1].child.type
  end

  def test_char_names_are_not_looked_up
    assert_equal 'NO SUCH NAME', parse('\N{NO SUCH NAME}', character_names: true).name
    assert_equal '41', parse('\N{41}', character_names: true).name
    assert_equal 'KEYCAP DIGIT ONE', parse('\N{KEYCAP DIGIT ONE}', character_names: true).name
    result = parse('(*string_escapes)\N{KEYCAP DIGIT ONE}', character_names: true)
    assert_equal ['KEYCAP DIGIT ONE', true], [result.name, result.string_escapes?]
    assert_equal [:char_name, 'KEYCAP DIGIT ONE'], class_sexp(parse('[\N{KEYCAP DIGIT ONE}]', character_names: true))
    assert_equal 'LATIN SMALL LETTER A', parse('\N{LATIN SMALL LETTER A}', encoding: Naraku::Encoding::SHIFT_JIS, character_names: true).name
  end

  def test_char_name_spans
    result = parse('\N{LATIN SMALL LETTER A}', character_names: true)
    assert_equal [3, 20], [result.name_offset, result.name_length]
    result = parse('\N{LATIN\x20SMALL LETTER A}', character_names: true)
    assert_equal ['LATIN SMALL LETTER A', 3, 23], [result.name, result.name_offset, result.name_length]
    expr = parse('[\N{LATIN SMALL LETTER A}]', character_names: true).expr
    assert_equal [4, 20], [expr.name_offset, expr.name_length]
    expr = parse('(*string_escapes)[\q{\N{KEYCAP NUMBER SIGN}}]', character_names: true).expr
    assert_equal [:char_name, 18, 26, 24, 18],
                 [expr.type, expr.span_offset, expr.span_length, expr.name_offset, expr.name_length]
    expr = parse('[\N{LATIN SMALL LETTER A}-\N{LATIN SMALL LETTER Z}]', character_names: true).expr
    assert_equal [4, 20, 29, 20],
                 [expr.begin_name_offset, expr.begin_name_length, expr.end_name_offset, expr.end_name_length]
  end

  def test_char_name_in_char_class
    assert_equal [:char_name, 'LATIN SMALL LETTER A'], class_sexp(parse('[\N{LATIN SMALL LETTER A}]', character_names: true))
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

  def test_n_without_brace
    result = parse('\N')
    assert_equal [:literal, 'N'], [result.type, result.buf]
    result = parse('\N', character_names: true)
    assert_equal [:literal, 'N'], [result.type, result.buf]
  end

  def test_char_name_escape_without_character_names
    result = parse('\N{LATIN SMALL LETTER A}')
    assert_equal [:literal, 'N{LATIN SMALL LETTER A}'], [result.type, result.buf]
    result = parse('\N{3}')
    assert_equal [:quantifier, 3, 3, 'N'], [result.type, result.min, result.max, result.child.buf]
    assert_equal :char_class, parse('[\N{A}]').type
    assert_parse_error('[\N{LATIN SMALL LETTER A}-\N{LATIN SMALL LETTER C}]',
                       'character class range out of order', offset: 24, length: 4)
    assert_parse_error('(*strict_escapes)\N{A}', 'unknown escape sequence', offset: 17, length: 2)
    assert_equal :char_name, parse('(?:(*character_names)\N{A})').child.type
    assert_equal :literal, parse('(*character_names=off)\N{A}', character_names: true).type
  end

  def test_hex_escape_brace
    result = parse('\x{41}')
    assert_equal [:literal, 'A', 0, 6], [result.type, result.buf, result.span_offset, result.span_length]
    assert_equal 'AB', parse('\x{41 42}').buf
    assert_equal 'AB', parse('\x{ 41  42 }').buf
    assert_equal 'A', parse('(?x)\x{ 41 }').child.buf
    assert_equal "\u3042", parse('\x{3042}').buf
    assert_equal '藤'.encode('Shift_JIS').b, parse('\x{93A1}', encoding: Naraku::Encoding::SHIFT_JIS).buf.b
    assert_equal "\xFF".b, parse('\x{FF}', encoding: Naraku::Encoding::ASCII_8BIT).buf.b
    assert_equal [:range, 'A', 'Z'], class_sexp(parse('[\x{41}-\x{5A}]'))
    assert_equal 'Lu', parse('\p{\x{4C 75}}').name
    assert_equal 'A', parse('\x41').buf
  end

  def test_hex_escape_brace_errors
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
    assert_equal :literal, result.type
    assert_equal 'p', result.buf

    result = parse('\P')
    assert_equal :literal, result.type
    assert_equal 'P', result.buf
  end

  def test_char_prop_errors
    assert_parse_error('\p{Lu', 'unterminated character property', offset: 0, length: 3)
    assert_parse_error('[\P{^Lu', 'unterminated character property', offset: 1, length: 3)
    assert_parse_error('\p{}', 'empty character property name', offset: 0, length: 4)
    assert_parse_error('\p{^}', 'empty character property name', offset: 0, length: 5)
  end

  # ========================================================================
  #
  # Special nodes: grapheme cluster, keep, newline
  #
  # ========================================================================

  def test_grapheme_cluster
    result = parse('\X')
    assert_equal :grapheme_cluster, result.type
  end

  def test_keep
    result = parse('\K')
    assert_equal :keep, result.type
  end

  KEEP_IN_LOOKAROUND_MESSAGE = '\K cannot be used in a look-around, even through a call'

  def test_error_keep_in_lookaround
    assert_parse_error('(?=a\\K)b', KEEP_IN_LOOKAROUND_MESSAGE, offset: 4, length: 2)
    assert_parse_error('(?!a\\K)b', KEEP_IN_LOOKAROUND_MESSAGE, offset: 4, length: 2)
    assert_parse_error('(?<=a\\Kb)', KEEP_IN_LOOKAROUND_MESSAGE, offset: 5, length: 2)
    assert_parse_error('(?<!a\\K)b', KEEP_IN_LOOKAROUND_MESSAGE, offset: 5, length: 2)
    assert_parse_error('(?=a|\\K)', KEEP_IN_LOOKAROUND_MESSAGE, offset: 5, length: 2)
  end

  def test_error_keep_in_nested_lookaround
    assert_parse_error('(?=a(?<=\\K))', KEEP_IN_LOOKAROUND_MESSAGE, offset: 8, length: 2)
    assert_parse_error('(?<!a(?=\\K))', KEEP_IN_LOOKAROUND_MESSAGE, offset: 8, length: 2)
    assert_parse_error('(?=(?:a|(b\\K)))', KEEP_IN_LOOKAROUND_MESSAGE, offset: 10, length: 2)
    assert_parse_error('(?<=(?<n>a\\K))', KEEP_IN_LOOKAROUND_MESSAGE, offset: 10, length: 2)
    assert_parse_error('(?!(?>(?i:\\K)))', KEEP_IN_LOOKAROUND_MESSAGE, offset: 10, length: 2)
    assert_parse_error('(?=(?i)a\\K)', KEEP_IN_LOOKAROUND_MESSAGE, offset: 8, length: 2)
    assert_parse_error('(?=(?=a)\\K)', KEEP_IN_LOOKAROUND_MESSAGE, offset: 8, length: 2)
  end

  def test_keep_outside_lookaround
    ['a\\Kb', '(?=a)\\Kb', '(?<=a)\\Kb', '(?!a)b\\K', '(?<!a)(?:b\\K)', '(a\\K)(?=b)', '(?>\\K)(?~\\K)'].each do |pattern|
      parse(pattern)
    end
  end

  def test_newline
    result = parse('\R')
    assert_equal :newline, result.type
  end

  # ========================================================================
  #
  # Quantifiers:
  #
  # ========================================================================

  # Greedy quantifiers:

  def test_quantifier_star_greedy
    result = parse('a*')
    assert_equal :quantifier, result.type
    assert_equal 0, result.min
    assert_equal false, result.has_max?
    assert_nil result.max
    assert_equal :greedy, result.quantifier_type
    assert_equal :literal, result.child.type
    assert_equal 'a', result.child.buf
  end

  def test_quantifier_plus_greedy
    result = parse('a+')
    assert_equal :quantifier, result.type
    assert_equal 1, result.min
    assert_equal false, result.has_max?
    assert_nil result.max
    assert_equal :greedy, result.quantifier_type
  end

  def test_quantifier_question_greedy
    result = parse('a?')
    assert_equal :quantifier, result.type
    assert_equal 0, result.min
    assert_equal true, result.has_max?
    assert_equal 1, result.max
    assert_equal :greedy, result.quantifier_type
  end

  # Reluctant quantifiers:

  def test_quantifier_star_reluctant
    result = parse('a*?')
    assert_equal :quantifier, result.type
    assert_equal 0, result.min
    assert_equal false, result.has_max?
    assert_nil result.max
    assert_equal :reluctant, result.quantifier_type
  end

  def test_quantifier_plus_reluctant
    result = parse('a+?')
    assert_equal :quantifier, result.type
    assert_equal 1, result.min
    assert_equal false, result.has_max?
    assert_nil result.max
    assert_equal :reluctant, result.quantifier_type
  end

  def test_quantifier_question_reluctant
    result = parse('a??')
    assert_equal :quantifier, result.type
    assert_equal 0, result.min
    assert_equal true, result.has_max?
    assert_equal 1, result.max
    assert_equal :reluctant, result.quantifier_type
  end

  # Possessive quantifiers:

  def test_quantifier_star_possessive
    result = parse('a*+')
    assert_equal :quantifier, result.type
    assert_equal 0, result.min
    assert_equal false, result.has_max?
    assert_nil result.max
    assert_equal :possessive, result.quantifier_type
  end

  def test_quantifier_plus_possessive
    result = parse('a++')
    assert_equal :quantifier, result.type
    assert_equal 1, result.min
    assert_equal false, result.has_max?
    assert_nil result.max
    assert_equal :possessive, result.quantifier_type
  end

  def test_quantifier_question_possessive
    result = parse('a?+')
    assert_equal :quantifier, result.type
    assert_equal 0, result.min
    assert_equal true, result.has_max?
    assert_equal 1, result.max
    assert_equal :possessive, result.quantifier_type
  end

  # Intervals:

  def test_quantifier_interval_exact
    result = parse('a{3}')
    assert_equal :quantifier, result.type
    assert_equal 3, result.min
    assert_equal true, result.has_max?
    assert_equal 3, result.max
    assert_equal :greedy, result.quantifier_type
  end

  def test_quantifier_interval_min_max
    result = parse('a{2,5}')
    assert_equal :quantifier, result.type
    assert_equal 2, result.min
    assert_equal true, result.has_max?
    assert_equal 5, result.max
    assert_equal :greedy, result.quantifier_type
  end

  def test_quantifier_interval_min_only
    result = parse('a{2,}')
    assert_equal :quantifier, result.type
    assert_equal 2, result.min
    assert_equal false, result.has_max?
    assert_nil result.max
    assert_equal :greedy, result.quantifier_type
  end

  def test_quantifier_interval_max_only
    result = parse('a{,5}')
    assert_equal :quantifier, result.type
    assert_equal 0, result.min
    assert_equal true, result.has_max?
    assert_equal 5, result.max
    assert_equal :greedy, result.quantifier_type
  end

  def test_quantifier_interval_reluctant
    result = parse('a{2,5}?')
    assert_equal :quantifier, result.type
    assert_equal 2, result.min
    assert_equal true, result.has_max?
    assert_equal 5, result.max
    assert_equal :reluctant, result.quantifier_type
  end

  # As in Ruby, unless `(*possessive_intervals)`.
  def test_quantifier_interval_plus_repeats
    result = parse('a{2,5}+')
    assert_equal :quantifier, result.type
    assert_equal 1, result.min
    assert_equal false, result.has_max?
    assert_equal :greedy, result.quantifier_type
    child = result.child
    assert_equal :quantifier, child.type
    assert_equal 2, child.min
    assert_equal 5, child.max
    assert_equal :greedy, child.quantifier_type

    assert_equal :reluctant, parse('a{2,5}+?').quantifier_type
    assert_equal :possessive, parse('a{2}++').quantifier_type
    assert_equal :greedy, parse('a{2}++').child.quantifier_type
  end

  def test_quantifier_interval_possessive
    [
      parse('a{2,5}+', possessive_intervals: true),
      parse('(*possessive_intervals)a{2,5}+'),
    ].each do |result|
      assert_equal :quantifier, result.type
      assert_equal 2, result.min
      assert_equal true, result.has_max?
      assert_equal 5, result.max
      assert_equal :possessive, result.quantifier_type
    end
    %w[a{2}+ a{2,}+ a{,5}+].each do |pattern|
      assert_equal :possessive, parse(pattern, possessive_intervals: true).quantifier_type, pattern
    end

    assert_equal :greedy, parse('(*possessive_intervals=off)a{2,5}+', possessive_intervals: true).quantifier_type
    assert_equal :greedy, parse('(?:(*possessive_intervals)a)a{2,5}+').children[1].quantifier_type
  end

  def test_quantifier_interval_exact_not_reluctant
    result = parse('a{3}?')
    assert_equal :quantifier, result.type
    assert_equal 0, result.min
    assert_equal true, result.has_max?
    assert_equal 1, result.max
    child = result.child
    assert_equal :quantifier, child.type
    assert_equal 3, child.min
    assert_equal true, child.has_max?
    assert_equal 3, child.max
  end

  # Incomplete intervals (treated as literals):

  def test_incomplete_interval_brace_only
    result = parse('a{')
    assert_equal :literal, result.type
    assert_equal 'a{', result.buf
  end

  def test_incomplete_interval_no_closing_brace
    result = parse('a{3')
    assert_equal :literal, result.type
    assert_equal 'a{3', result.buf
  end

  def test_incomplete_interval_comma_no_close
    result = parse('a{2,5')
    assert_equal :literal, result.type
    assert_equal 'a{2,5', result.buf
  end

  def test_incomplete_interval_with_numbers_out_of_order
    result = parse('a{2,1x')
    assert_equal :literal, result.type
    assert_equal 'a{2,1x', result.buf

    result = parse('a{2,1')
    assert_equal :literal, result.type
    assert_equal 'a{2,1', result.buf
  end

  # Quantifier on non-literal:

  def test_quantifier_on_dot
    result = parse('.*')
    assert_equal :quantifier, result.type
    assert_equal :dot, result.child.type
  end

  def test_quantifier_on_char_type
    result = parse('\d+')
    assert_equal :quantifier, result.type
    assert_equal :char_type, result.child.type
    assert_equal :digit, result.child.char_type
  end

  def test_quantifier_nothing_to_repeat
    assert_parse_error('*', 'nothing to repeat', offset: 0, length: 1)
    assert_parse_error('+', 'nothing to repeat', offset: 0, length: 1)
    assert_parse_error('?', 'nothing to repeat', offset: 0, length: 1)
    assert_parse_error('{1}', 'nothing to repeat', offset: 0, length: 3)
  end

  def test_quantifier_on_assertion
    ['^*', '$?', '\\b+', '\\A{2}', '(?=a)*', '(?<!a)+', '(?:^)*', '(?=(a))?', '^**'].each do |pattern|
      assert_equal :quantifier, parse(pattern).type, pattern
    end
    assert_equal :assertion, parse('(?=(a))?').child.type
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
    assert_parse_error('^**', msg, offset: 1, length: 1, strict_assertion_quantifiers: true)

    assert_parse_error('(?:^)*', msg, offset: 5, length: 1, strict_assertion_quantifiers: true)
    assert_parse_error('(?:(?i:^))?', msg, offset: 10, length: 1, strict_assertion_quantifiers: true)

    assert_equal :quantifier, parse('(?:^a)*', strict_assertion_quantifiers: true).type
    assert_equal :quantifier, parse('(^)*', strict_assertion_quantifiers: true).type

    assert_equal :quantifier, parse('(?:(*strict_assertion_quantifiers)^)*').type
    assert_equal :quantifier, parse('(*strict_assertion_quantifiers=off)^*', strict_assertion_quantifiers: true).type
    assert_parse_error('(?:(*strict_assertion_quantifiers)^*)', msg, offset: 35, length: 1)
  end

  def test_warning_for_redundant_nested_quantifiers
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
      '(?-:a?)*' => [7, 1],
      '(?i:b)(?:a?)*' => [12, 1],
      '(?:(*strict_escapes)a?)*' => [23, 1],
      'a{0,1}+' => [6, 1],
      'a{,1}{1,}' => [5, 4],
      '(?:a{0,1}){0,1}' => [10, 5],
      '(?:a?)++' => [6, 2],
      '(?:a?)*+' => [6, 2],
    }.each do |pattern, (offset, length)|
      warnings = collect_parse_warnings(pattern)
      assert_equal [['redundant nested quantifier', offset, length]], places_of(warnings), pattern
    end
    assert_equal 2, collect_parse_warnings('a?**').length

    # The five pairs that try the matches in an order no quantifier does.
    %w[(?:a?)+? (?:a+)?? (?:a+?)? (?:a+?)* (?:a+?)+].each do |pattern|
      assert_equal [], collect_parse_warnings(pattern), pattern
    end
    ['(?:a?){2}', '(?:a{2})*', '(?:a*){2,3}', '(a?)?', '(?<n>a?)*', '(?>a?)?', '(?=a?)*',
     '(?:a?+)*', 'a?+*', '(?:a?|b)*', '(?:a?b)*', '(?:a?)', '(*possessive_intervals)a{0,1}+'].each do |pattern|
      assert_equal [], collect_parse_warnings(pattern), pattern
    end
    ['(?i:a?)*', '(?i:a+)?', '(?-mix:a+)?', '(?m-x:a*)*', '(?:(?i:a?))*', '(?i:(?:a?))*',
     '(?:;(?-mix:a+)?b)*'].each do |pattern|
      assert_equal [], collect_parse_warnings(pattern), pattern
    end
  end

  def test_quantifier_error_too_large_number
    # The limit itself is accepted, as in Onigmo.
    result = parse('a{100000}')
    assert_equal :quantifier, result.type
    assert_equal 100_000, result.min
    assert_equal 100_000, result.max
    assert_parse_error('a{100001}', 'number in quantifier is too large', offset: 2, length: 6)
    assert_parse_error('a{99999999999}', 'number in quantifier is too large', offset: 2, length: 11)
    assert_parse_error('a{1,99999999999}', 'number in quantifier is too large', offset: 4, length: 11)
  end

  def test_quantifier_error_too_large_number_with_custom_limit
    assert_parse_error(
      'a{11}',
      'number in quantifier is too large',
      offset: 2,
      length: 2,
      limits: limits(max_interval_bound: 10)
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
    assert_equal :concat, result.type
    assert_equal 2, result.children.length
    assert_equal :literal, result.children[0].type
    assert_equal 'a', result.children[0].buf
    assert_equal :dot, result.children[1].type
  end

  def test_concat_three_elements
    result = parse('a.b')
    assert_equal :concat, result.type
    assert_equal 3, result.children.length
    assert_equal :literal, result.children[0].type
    assert_equal 'a', result.children[0].buf
    assert_equal :dot, result.children[1].type
    assert_equal :literal, result.children[2].type
    assert_equal 'b', result.children[2].buf
  end

  def test_concat_literal_merging
    result = parse('ab.cd')
    assert_equal :concat, result.type
    assert_equal 3, result.children.length
    assert_equal :literal, result.children[0].type
    assert_equal 'ab', result.children[0].buf
    assert_equal :dot, result.children[1].type
    assert_equal :literal, result.children[2].type
    assert_equal 'cd', result.children[2].buf
  end

  def test_concat_with_quantifier
    result = parse('ab*c')
    assert_equal :concat, result.type
    assert_equal 3, result.children.length
    assert_equal :literal, result.children[0].type
    assert_equal 'a', result.children[0].buf
    assert_equal :quantifier, result.children[1].type
    assert_equal :literal, result.children[2].type
    assert_equal 'c', result.children[2].buf
  end

  # ========================================================================
  #
  # Alternation:
  #
  # ========================================================================

  def test_alt_two_branches
    result = parse('a|b')
    assert_equal :alt, result.type
    assert_equal 2, result.children.length
    assert_equal :literal, result.children[0].type
    assert_equal 'a', result.children[0].buf
    assert_equal :literal, result.children[1].type
    assert_equal 'b', result.children[1].buf
  end

  def test_alt_three_branches
    result = parse('a|b|c')
    assert_equal :alt, result.type
    assert_equal 3, result.children.length
    assert_equal :literal, result.children[0].type
    assert_equal :literal, result.children[1].type
    assert_equal :literal, result.children[2].type
  end

  def test_alt_with_empty_left
    result = parse('|a')
    assert_equal :alt, result.type
    assert_equal 2, result.children.length
    assert_equal :concat, result.children[0].type
    assert_equal [], result.children[0].children
    assert_equal :literal, result.children[1].type
  end

  def test_alt_with_empty_right
    result = parse('a|')
    assert_equal :alt, result.type
    assert_equal 2, result.children.length
    assert_equal :literal, result.children[0].type
    assert_equal :concat, result.children[1].type
    assert_equal [], result.children[1].children
  end

  def test_alt_both_empty
    result = parse('|')
    assert_equal :alt, result.type
    assert_equal 2, result.children.length
    assert_equal :concat, result.children[0].type
    assert_equal :concat, result.children[1].type
  end

  def test_alt_with_concat
    result = parse('ab|cd')
    assert_equal :alt, result.type
    assert_equal 2, result.children.length
    assert_equal :literal, result.children[0].type
    assert_equal 'ab', result.children[0].buf
    assert_equal :literal, result.children[1].type
    assert_equal 'cd', result.children[1].buf
  end

  def test_node_span_for_alt
    result = parse('a|bc')
    assert_equal :alt, result.type
    assert_equal 0, result.span_offset
    assert_equal 4, result.span_length

    left = result.children[0]
    assert_equal 0, left.span_offset
    assert_equal 1, left.span_length

    right = result.children[1]
    assert_equal 2, right.span_offset
    assert_equal 2, right.span_length
  end

  # ========================================================================
  #
  # Extended mode:
  #
  # ========================================================================

  def test_extended_mode_ignores_spaces
    result = parse('a b', extended_mode: true)
    assert_equal :literal, result.type
    assert_equal 'ab', result.buf
  end

  def test_extended_mode_ignores_tabs
    result = parse("a\tb", extended_mode: true)
    assert_equal :literal, result.type
    assert_equal 'ab', result.buf
  end

  def test_extended_mode_ignores_newlines
    result = parse("a\nb", extended_mode: true)
    assert_equal :literal, result.type
    assert_equal 'ab', result.buf
  end

  def test_extended_mode_ignores_comments
    result = parse("a# comment\nb", extended_mode: true)
    assert_equal :literal, result.type
    assert_equal 'ab', result.buf
  end

  def test_non_extended_mode_preserves_spaces
    result = parse('a b')
    assert_equal :literal, result.type
    assert_equal 'a b', result.buf
  end

  def test_non_extended_mode_hash_is_literal
    result = parse('a#b')
    assert_equal :literal, result.type
    assert_equal 'a#b', result.buf
  end

  # ========================================================================
  #
  # Parser options:
  #
  # ========================================================================

  def test_ignore_case_flag_on_literal
    result = parse('a', ignore_case: true)
    assert_equal :literal, result.type
    assert_equal true, result.ignore_case?
  end

  def test_ignore_case_flag_off_on_literal
    result = parse('a')
    assert_equal :literal, result.type
    assert_equal false, result.ignore_case?
  end

  def test_dot_allows_newline_flag
    result = parse('.', dot_allows_newline: true)
    assert_equal :dot, result.type
    assert_equal true, result.allows_newline?
  end

  def test_dot_disallows_newline_flag
    result = parse('.')
    assert_equal :dot, result.type
    assert_equal false, result.allows_newline?
  end

  # ========================================================================
  #
  # Groups:
  #
  # ========================================================================

  def test_group_capturing
    result = parse('(a)')
    assert_equal :capture, result.type
    assert_equal 1, result.capture_num
    assert_equal :literal, result.child.type
    assert_equal 'a', result.child.buf
  end

  def test_group_nested
    result = parse('(a(b))')
    assert_equal :capture, result.type
    assert_equal 1, result.capture_num

    child = result.child
    assert_equal :concat, child.type
    assert_equal 2, child.children.length
    assert_equal :literal, child.children[0].type
    assert_equal 'a', child.children[0].buf

    inner_group = child.children[1]
    assert_equal :capture, inner_group.type
    assert_equal 2, inner_group.capture_num
    assert_equal 'b', inner_group.child.buf
  end

  def test_group_non_capturing
    result = parse('(?:a)')
    assert_equal :group, result.type
    assert_equal :literal, result.child.type
    assert_equal 'a', result.child.buf
  end

  def test_inline_flags_of_group
    result = parse('(?i:a)a')
    assert_equal :concat, result.type
    assert_equal 2, result.children.length

    group = result.children[0]
    assert_equal :group, group.type
    assert_equal :literal, group.child.type
    assert_equal true, group.child.ignore_case?

    literal = result.children[1]
    assert_equal :literal, literal.type
    assert_equal 'a', literal.buf
    assert_equal false, literal.ignore_case?
  end

  def test_group_has_flags
    { '(?i:a)' => true, '(?-mix:a)' => true, '(?m-x:a)' => true, '(?a:a)' => true,
      '(?:a)' => false, '(?-:a)' => false, '(?i)a' => false }.each do |pattern, has_flags|
      result = parse(pattern)
      assert_equal [:group, has_flags], [result.type, result.has_flags?], pattern
    end
    group = parse('(?<n>a)(b)').children[1]
    assert_equal [:group, false], [group.type, group.has_flags?]
  end

  def test_inline_flags_v_and_capital_i_are_removed
    assert_parse_error('(?v:a)', 'undefined inline flag', offset: 2, length: 1)
    assert_parse_error('(?I:a)', 'undefined inline flag', offset: 2, length: 1)
    assert_parse_error('(?i-v:a)', 'undefined inline flag', offset: 4, length: 1)
  end

  def case_fold_of(pattern, **) = parse(pattern, **).case_fold

  def test_case_fold_switch_selects_mode
    assert_equal Naraku::CaseFold.new(kind: :simple), case_fold_of('(*case_fold=simple)a')
    assert_equal Naraku::CaseFold::DEFAULT, case_fold_of('(*case_fold=full)a')
    assert_equal Naraku::CaseFold::DEFAULT, case_fold_of('(*case_fold=simple)(*case_fold=full)a')
  end

  def test_case_fold_locale_switch_selects_locale
    assert_equal :turkic, case_fold_of('(*case_fold_locale=tr)a').locale
    assert_equal :turkic, case_fold_of('(*case_fold_locale=az)a').locale
    assert_equal :lithuanian, case_fold_of('(*case_fold_locale=lt)a').locale
    assert_equal :ascii, case_fold_of('(*case_fold_locale=ascii)a').locale
    assert_equal :none, case_fold_of('(*case_fold_locale=tr)(*case_fold_locale=none)a').locale
    assert_equal Naraku::CaseFold.new(kind: :simple, locale: :ascii),
                 case_fold_of('(*case_fold=simple)(*case_fold_locale=ascii)a')
  end

  def test_case_fold_switches_of_inner_group_replace_outer
    result = parse('(*case_fold_locale=tr)(?:(*case_fold_locale=ascii)(*case_fold=simple)a)b')
    assert_equal Naraku::CaseFold.new(kind: :simple, locale: :ascii), result.children[0].child.case_fold
    assert_equal Naraku::CaseFold.new(locale: :turkic), result.children[1].case_fold
  end

  def test_case_fold_switches_override_option
    simple_turkic = Naraku::CaseFold.new(kind: :simple, locale: :turkic)
    assert_equal simple_turkic, case_fold_of('a', case_fold: simple_turkic)
    assert_equal Naraku::CaseFold.new(locale: :turkic), case_fold_of('(*case_fold=full)a', case_fold: simple_turkic)
    assert_equal Naraku::CaseFold.new(kind: :simple), case_fold_of('(*case_fold_locale=none)a', case_fold: simple_turkic)
  end

  def test_case_fold_letters_are_not_inline_flags
    %w[S F A T L D].each do |letter|
      assert_parse_error("(?i#{letter}:a)", 'undefined inline flag', offset: 3, length: 1)
      assert_parse_error("(?-#{letter}:a)", 'undefined inline flag', offset: 3, length: 1)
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

  def test_case_fold_locale_lithuanian_folds_by_default
    utf8 = Naraku::Encoding::UTF_8
    simple = Naraku::CaseFold.new(kind: :simple)
    simple_lithuanian = Naraku::CaseFold.new(kind: :simple, locale: :lithuanian)
    lithuanian = Naraku::CaseFold.new(locale: :lithuanian)
    assert_equal utf8.fold(0x49, case_fold: simple), utf8.fold(0x49, case_fold: simple_lithuanian)
    assert_equal utf8.unfold([0x69], case_fold: simple), utf8.unfold([0x69], case_fold: simple_lithuanian)
    assert_equal utf8.fold(0x49), utf8.fold(0x49, case_fold: lithuanian)
    assert_equal utf8.unfold([0x69]), utf8.unfold([0x69], case_fold: lithuanian)
  end

  def test_consistent_charset_switch_allows_more_properties
    sjis = Naraku::Encoding::SHIFT_JIS
    allowed = lambda do |pattern, **options|
      node = parse(pattern, encoding: sjis, **options)
      node = node.children.last if node.type == :concat
      node = node.child if node.type == :group
      sjis.prop_name_lookup(node.name, mode: node.charset_mode)
      true
    rescue Naraku::Error
      false
    end
    assert allowed.call('(*unicode_consistent)\\p{Lu}')
    assert allowed.call('(?:(*unicode_consistent)\\p{Hiragana})')
    assert allowed.call('\\p{Lu}', unicode_consistent: true)
    refute allowed.call('\\p{Lu}')
    refute allowed.call('(?:(*unicode_consistent)a)\\p{Lu}')
    refute allowed.call('(*unicode_consistent=off)\\p{Lu}', unicode_consistent: true)
  end

  def test_unicode_consistent_charset_mode_of_nodes
    ['a', '[a]', '\\w', '\\p{Alpha}', '\\X', '\\b', '(*grapheme_cluster_boundaries)\\y'].each do |atom|
      assert_equal :compat, parse(atom).charset_mode, atom
      assert_equal :consistent, parse("(*unicode_consistent)#{atom}").charset_mode, atom
      assert_equal :consistent, parse(atom, unicode_consistent: true).charset_mode, atom
    end
    result = parse('(a)(?:(*unicode_consistent)\\1)\\1')
    assert_equal %i[consistent compat], [result.children[1].child.charset_mode, result.children[2].charset_mode]
  end

  def test_switch_at_head_of_pattern
    result = parse('(*class_sets)[a]')
    assert_equal :char_class, result.type
    assert_equal true, result.class_sets?
    assert_equal false, parse('[a]').class_sets?
    assert_equal true, parse('[a]', class_sets: true).class_sets?
    assert_equal false, parse('(*class_sets=off)[a]', class_sets: true).class_sets?
  end

  def test_switch_string_escapes
    assert_pattern { parse('[a]') => Naraku::Node::CharClass[string_escapes?: false, class_sets?: false] }
    assert_pattern { parse('(*string_escapes)[a]') => Naraku::Node::CharClass[string_escapes?: true, class_sets?: false] }
    assert_equal true, parse('[a]', string_escapes: true).string_escapes?
    assert_equal false, parse('(*string_escapes=off)[a]', string_escapes: true).string_escapes?
    assert_equal true, parse('(*string_escapes)\p{L}').string_escapes?
    assert_equal true, parse('(*character_names)(*string_escapes)\N{LATIN SMALL LETTER A}').string_escapes?
    result = parse('(*string_escapes)(?:(*string_escapes=off)[a])[b]')
    assert_equal([false, true], result.children.map { (it.type == :group ? it.child : it).string_escapes? })
    assert_parse_error('a(*string_escapes)', MISPLACED_SWITCH, offset: 1, length: 17)
    assert_parse_error('(*string_escapes=on)', 'invalid switch value', offset: 17, length: 2)
    assert_parse_error('(**string_escapes)', 'switch in the wrong form: `(*name)` for the specification, ' \
                                             '`(**name)` for the implementation', offset: 3, length: 14)
  end

  def test_switches_in_a_row
    result = parse('(*class_sets)(*strict_escapes)(*unicode_consistent)[a]')
    assert_equal true, result.class_sets?
    result = parse('(*class_sets)(*class_sets=off)[a]')
    assert_equal false, result.class_sets?
  end

  def test_switch_at_head_of_group_lasts_until_its_end
    result = parse('a(?:(*class_sets)[b]|[c])[d]')
    group = result.children[1]
    alt = group.child
    assert_equal :alt, alt.type
    assert_equal([true, true], alt.children.map(&:class_sets?))
    assert_equal false, result.children[2].class_sets?
  end

  def test_switch_at_head_of_any_group
    %w[( (?: (?<n> (?= (?! (?<= (?<! (?> (?~ (?i: (?(1)].each do |open|
      prefix = open.start_with?('(?(') ? '(x)' : ''
      pattern = "#{prefix}#{open}(*class_sets)[a])[b]"
      result = parse(pattern)
      assert_equal false, result.children.last.class_sets?, pattern
    end
  end

  def test_switch_in_conditional_covers_both_branches
    result = parse('(x)(?(1)(*class_sets)[a]|[b])')
    conditional = result.children[1]
    assert_equal true, conditional.yes_child.class_sets?
    assert_equal true, conditional.no_child.class_sets?
  end

  def test_switch_before_inline_flags
    result = parse('(*class_sets)(?i)[a]')
    assert_equal true, result.child.class_sets?
    assert_equal true, result.child.ignore_case?
  end

  def test_switch_after_ignored_spaces_and_comments_under_x
    result = parse("\n  (*class_sets)  # comment\n  [a]\n", extended_mode: true)
    assert_equal true, result.class_sets?
    assert_equal true, parse('(?x: (?#c) (*class_sets) [a])').child.class_sets?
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
    assert_parse_error('( *class_sets)', 'nothing to repeat', offset: 2, length: 1, extended_mode: true)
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

  UINT32_LIMITS = %i[max_interval_bound max_parse_depth].freeze
  SIZE_LIMITS = %i[max_parse_arena_size max_parse_stack_size max_nfa_size max_dfa_cache_size max_pike_cache_size
                   max_match_stack_size max_memo_table_size].freeze
  IMPLEMENTATION_FLAGS = %i[no_backtrack must_be_memoizable].freeze
  UINT32_MAX = (1 << 32) - 1
  SIZE_MAX = (1 << (8 * [0].pack('J').bytesize)) - 1

  def limit_switch(field, value)
    SIZE_LIMITS.include?(field) ? "(**#{field}=#{value})" : "(*#{field}=#{value})"
  end

  def execution_settings_of(pattern, **)
    result = Naraku.parse(pattern, Naraku::Encoding::UTF_8, **)
    assert_light_parser_agrees(pattern, **)
    result.execution_settings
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

      # One flag at a time: they cannot be used together.
      all = (UINT32_LIMITS + SIZE_LIMITS).to_h { [it, 1_000_000] }.merge(match_timeout_ns: 1_000_000_000)
      all.merge!(name => true, memo_table: :keep_all)
      head = (UINT32_LIMITS + SIZE_LIMITS).map { limit_switch(it, 1_000_000) }.join
      head += "(**#{name})(**memo_table=keep_all)"
      assert_equal all, execution_settings_of("#{head}(*timeout=1)a"), name
    end
  end

  def test_upgrade_settings
    %i[upgrade_len upgrade_ticks].each do |name|
      assert_equal({ name => 0 }, execution_settings_of("(**#{name}=0)a"), name)
      assert_equal({ name => SIZE_MAX }, execution_settings_of("(**#{name}=#{SIZE_MAX})a"), name)
      head = "(**#{name}="
      value = (SIZE_MAX + 1).to_s
      assert_parse_error("#{head}#{value})a", 'invalid switch value', offset: head.size, length: value.size)
      assert_parse_error("#{head}1.5)a", 'invalid switch value', offset: head.size, length: 3)
      message = 'switch in the wrong form: `(*name)` for the specification, `(**name)` for the implementation'
      assert_parse_error("(*#{name}=1)a", message, offset: 2, length: name.size)
    end
    assert_equal({ upgrade_len: 1, upgrade_ticks: 2, memo_table: :none },
                 execution_settings_of('(**upgrade_len=1)(**memo_table=none)(**upgrade_ticks=2)a'))
  end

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
    head = '(*max_parse_depth='
    assert_parse_error("#{head}#{'9' * 100})a", 'invalid switch value', offset: head.size, length: 100)
  end

  def test_limit_switches_lower_limits_of_parsing
    prefix = '(*max_interval_bound=10)'
    assert_equal 10, parse("#{prefix}a{10}").min
    assert_parse_error("#{prefix}a{11}", 'number in quantifier is too large', offset: prefix.size + 2, length: 2)
    prefix = '(*max_parse_depth=1)'
    assert_equal :concat, parse("#{prefix}a(b)").type
    assert_parse_error("#{prefix}a(b(c))", 'parse depth limit exceeded', offset: prefix.size + 3, length: 1)
  end

  # The light parser makes no tree, which the arena limits.
  def test_limit_switches_lower_limits_of_stack_and_arena
    nested = ('(' * 100) + (')' * 100)
    pattern = "(**max_parse_stack_size=1000)#{nested}"
    %i[parse parse_light].each do |method|
      error = assert_raises(Naraku::ParseError) { Naraku.public_send(method, pattern, Naraku::Encoding::UTF_8) }
      assert_match(/\Astack limit exceeded/, error.message, method)
      assert_equal '(', pattern.byteslice(error.offset, error.length), method
    end
    assert_equal :capture, parse("(**max_parse_stack_size=1000000)#{nested}").type

    alts = "#{'a|' * 1000}a"
    error = assert_raises(Naraku::ParseError) do
      Naraku.parse("(**max_parse_arena_size=4096)#{alts}", Naraku::Encoding::UTF_8)
    end
    assert_match(/\Amemory limit exceeded/, error.message)
    assert_equal :alt, parse("(**max_parse_arena_size=1000000)#{alts}").type
  end

  def test_limit_switches_do_not_raise_limits_of_host
    message = 'parse depth limit exceeded'
    prefix = '(*max_parse_depth=1)'
    assert_parse_error("#{prefix}a(b(c))", message, offset: prefix.size + 3, length: 1, limits: limits(max_parse_depth: 5))
    prefix = '(*max_parse_depth=100)'
    assert_equal({ max_parse_depth: 100 }, execution_settings_of("#{prefix}a(b)", limits: limits(max_parse_depth: 1)))
    assert_parse_error("#{prefix}a(b(c))", message, offset: prefix.size + 3, length: 1, limits: limits(max_parse_depth: 1))

    prefix = "(*max_interval_bound=#{UINT32_MAX})"
    assert_parse_error("#{prefix}a{100001}", 'number in quantifier is too large', offset: prefix.size + 2, length: 6)

    [100, 1 << 30].each do |limit|
      settings = execution_settings_of('(**max_nfa_size=4096)a', limits: limits(max_nfa_size: limit))
      assert_equal({ max_nfa_size: 4096 }, settings, limit)
    end
  end

  def test_limits_kept_by_the_parser
    defaults = Naraku::PatternLimits.new(
      max_interval_bound: Naraku::C::DEFAULT_MAX_INTERVAL_BOUND,
      max_parse_depth: Naraku::C::DEFAULT_MAX_PARSE_DEPTH,
      max_parse_arena_size: Naraku::C::DEFAULT_MAX_PARSE_ARENA_SIZE,
      max_parse_stack_size: nil,
      max_nfa_size: Naraku::C::DEFAULT_MAX_NFA_SIZE,
      max_dfa_cache_size: Naraku::C::DEFAULT_MAX_DFA_CACHE_SIZE,
      max_pike_cache_size: Naraku::C::DEFAULT_MAX_PIKE_CACHE_SIZE
    )
    assert_equal defaults, limits_of('a')
    assert_equal defaults.with(max_parse_depth: 5, max_nfa_size: 100),
                 limits_of('a', limits: limits(max_parse_depth: 5, max_nfa_size: 100))
    head = '(*max_interval_bound=10)(*max_parse_depth=20)(**max_parse_arena_size=1000000)' \
           '(**max_parse_stack_size=1000000)(**max_nfa_size=4096)(**max_dfa_cache_size=8192)(**max_pike_cache_size=4096)'
    lowered = limits(max_interval_bound: 10, max_parse_depth: 20, max_parse_arena_size: 1_000_000,
                     max_parse_stack_size: 1_000_000, max_nfa_size: 4096, max_dfa_cache_size: 8192,
                     max_pike_cache_size: 4096)
    assert_equal lowered, limits_of("#{head}a")
    assert_equal lowered.with(max_parse_depth: 5, max_nfa_size: 100),
                 limits_of("#{head}a", limits: limits(max_parse_depth: 5, max_nfa_size: 100))
    light = Naraku.parse_light("#{head}a", Naraku::Encoding::UTF_8)
    refute_respond_to light, :limits
    refute_respond_to light, :execution_settings
  end

  def limits_of(pattern, **) = Naraku.parse(pattern, Naraku::Encoding::UTF_8, **).limits

  def settings_and_limits_at_error(pattern)
    error = assert_raises(Naraku::ParseError) { Naraku.parse(pattern, Naraku::Encoding::UTF_8) }
    [error.message.lines.first.chomp, error.execution_settings, error.limits]
  end

  # As C reads them after the error.
  def test_settings_and_limits_read_up_to_error
    defaults = limits_of('a')

    message, settings, limits = settings_and_limits_at_error('(*max_parse_depth=20)(**no_backtrack)a)')
    assert_equal 'unmatched close parenthesis (at span 38...39)', message
    assert_equal({ max_parse_depth: 20, no_backtrack: true }, settings)
    assert_equal defaults.with(max_parse_depth: 20), limits
    message, settings, limits = settings_and_limits_at_error('(*max_parse_depth=20)\\k<1>')
    assert_equal 'undefined group (at span 21...26)', message
    assert_equal({ max_parse_depth: 20 }, settings)
    assert_equal defaults.with(max_parse_depth: 20), limits

    message, settings, limits = settings_and_limits_at_error('(*max_interval_bound=10)(*max_parse_depth=x)a')
    assert_equal 'invalid switch value (at span 42...43)', message
    assert_equal({ max_interval_bound: 10 }, settings)
    assert_equal defaults.with(max_interval_bound: 10), limits
    message, settings, limits =
      settings_and_limits_at_error('(*max_interval_bound=10)(*max_parse_depth=2)(*max_parse_depth=1)a)')
    assert_equal 'unmatched close parenthesis (at span 65...66)', message
    assert_equal({ max_interval_bound: 10, max_parse_depth: 1 }, settings)
    assert_equal defaults.with(max_interval_bound: 10, max_parse_depth: 1), limits
  end

  def test_setting_switches_mixed_with_feature_switches
    ['(*class_sets)(*max_parse_depth=3)(**no_backtrack)', '(*max_parse_depth=3)(*class_sets)(**no_backtrack)',
     '(**no_backtrack)(*max_parse_depth=3)(**foo)(*class_sets)'].each do |head|
      pattern = "#{head}[a]"
      assert_equal true, parse(pattern).class_sets?, pattern
      assert_equal({ max_parse_depth: 3, no_backtrack: true }, execution_settings_of(pattern), pattern)
    end
    pattern = "\n  (*max_parse_depth=3)  # comment\n  (**no_backtrack) (*class_sets) [a]\n"
    settings = { max_parse_depth: 3, no_backtrack: true }
    assert_equal settings, execution_settings_of(pattern, extended_mode: true)
  end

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

  def test_execution_settings_written_again
    first = '(*max_parse_depth=1)'
    assert_equal({ max_parse_depth: 1 }, execution_settings_of("#{first}(*max_parse_depth=2)a"))
    assert_equal({ max_parse_depth: 1 }, execution_settings_of("(*max_parse_depth=2)#{first}a"))
    assert_equal({ max_parse_depth: 1 }, execution_settings_of("#{first}(*class_sets)(*max_parse_depth=2)a"))
    message = 'parse depth limit exceeded'
    assert_parse_error("#{first}(*max_parse_depth=2)a(b(c))", message, offset: 43, length: 1)
    assert_parse_error("(*max_parse_depth=2)#{first}a(b(c))", message, offset: 43, length: 1)
    assert_equal({ match_timeout_ns: 500_000_000 }, execution_settings_of('(*timeout=1)(*timeout=0.5)a'))
    assert_equal({ match_timeout_ns: 500_000_000 }, execution_settings_of('(*timeout=0.5)(*timeout=1)a'))
    assert_equal({ max_nfa_size: 1 }, execution_settings_of('(**max_nfa_size=1)(**max_nfa_size=2)a'))
    assert_equal({ no_backtrack: true }, execution_settings_of('(**no_backtrack)(*class_sets)(**no_backtrack)a'))
    assert_equal({ memo_table: :none }, execution_settings_of('(**memo_table=evict)(**memo_table=none)a'))
    settings = { max_parse_depth: 1, max_interval_bound: 1 }
    assert_equal settings, execution_settings_of("#{first}(*max_interval_bound=1)a")
  end

  def test_error_conflicting_execution_settings
    message = '(**no_backtrack) and (**must_be_memoizable) cannot be used together'
    assert_parse_error('(**no_backtrack)(**must_be_memoizable)a', message, offset: 16, length: 22)
    assert_parse_error('(**must_be_memoizable)(**no_backtrack)a', message, offset: 22, length: 16)
    assert_parse_error('(**no_backtrack)(*class_sets)(**foo)(**must_be_memoizable)[a]', message, offset: 36, length: 22)
    assert_parse_error('(**no_backtrack)(**must_be_memoizable)(*max_parse_depth=x)a', message, offset: 16, length: 22)
    assert_parse_error('(**no_backtrack)(**must_be_memoizable)(', message, offset: 16, length: 22)
    assert_parse_error('(**no_backtrack)(**no_backtrack)(**must_be_memoizable)a', message, offset: 32, length: 22)
    pattern = '(**no_backtrack)(?:(**must_be_memoizable)a)'
    assert_parse_error(pattern, MISPLACED_SWITCH, offset: 19, length: 22)

    settings = { must_be_memoizable: true, memo_table: :none }
    assert_equal settings, execution_settings_of('(**must_be_memoizable)(**memo_table=none)a')
    settings = { must_be_memoizable: true, max_memo_table_size: 0 }
    assert_equal settings, execution_settings_of('(**max_memo_table_size=0)(**must_be_memoizable)a')
  end

  def test_error_invalid_limit_switch_value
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

  def test_error_value_of_implementation_flag
    IMPLEMENTATION_FLAGS.each do |name|
      head = "(**#{name}="
      ['1', '0', 'on', 'off', ''].each do |value|
        assert_parse_error("#{head}#{value})a", 'invalid switch value', offset: head.size, length: value.bytesize)
      end
    end
  end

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
    assert_equal({ memo_table: :auto }, execution_settings_of('(**memo_table=none)(**memo_table=auto)a'))
    message = 'switch in the wrong form: `(*name)` for the specification, `(**name)` for the implementation'
    assert_parse_error('(*memo_table=auto)a', message, offset: 2, length: 10)
    pattern = '(?:(**memo_table=auto)a)'
    assert_parse_error(pattern, MISPLACED_SWITCH, offset: 3, length: 19)
  end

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
    ['0', '00', '0.0', '0.000000000',
     '0.0000000001', '1.0000000000', '0.1234567891',
     '', '.5', '5.', '1.2.3', '-1', '+1', '1e9', '1s', '0x10', ' 1', '1,5', '１',
     '18446744073.709551616', '18446744074', '9' * 100].each do |value|
      assert_parse_error("#{head}#{value})a", 'invalid switch value', offset: head.size, length: value.bytesize)
    end
    assert_parse_error('(*match_timeout_ns=1)a', 'undefined switch', offset: 2, length: 16)
  end

  # So that a switch of the specification is never ignored.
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
      assert_parse_error("(?:#{switch}a)", message, offset: offset + 3, length:)
    end
  end

  def test_warning_for_unknown_implementation_setting
    ['(**foo)', '(**foo=1)', '(**foo=bar baz)', '(**foo=)', '(**foo==(*)', '(**foo=日本語)', '(**FOO_2)', '(**_)',
     '(**9)', '(**max_parse_depthx=1)', '(**Max_parse_depth=1)', '(**max_capture_num=1)'].each do |switch|
      warnings = collect_parse_warnings("#{switch}a")
      assert_equal [['unknown implementation setting ignored', 0, switch.bytesize]], places_of(warnings), switch
      assert_equal({}, execution_settings_of("#{switch}a"), switch)
      assert_equal :literal, parse("#{switch}a").type, switch
    end
    assert_equal 2, collect_parse_warnings('(**foo)(*class_sets)(**foo)a').length
    assert_equal({ no_backtrack: true }, execution_settings_of('(**foo)(**no_backtrack)(**bar=1)a'))
    assert_equal(['unknown implementation setting ignored'], collect_parse_warnings('(**enforce_memoizable)a').map { message_of(it) })
    assert_equal(['unknown implementation setting ignored'], collect_parse_warnings('(**max_stack_size=1)a').map { message_of(it) })
    assert_equal(['unknown implementation setting ignored'], collect_parse_warnings('(**memo_table_strategy=none)a').map { message_of(it) })
    assert_parse_error('(*foo)a', 'undefined switch', offset: 2, length: 3)
    assert_parse_error('(*max_capture_num=1)a', 'undefined switch', offset: 2, length: 15)
    assert_parse_error('(*range_quantifier_max_repetition=1)a', 'undefined switch', offset: 2, length: 31)
    assert_parse_error('(**foo', 'unterminated switch', offset: 0, length: 3)
    assert_parse_error('(**', 'unterminated switch', offset: 0, length: 3)
  end

  def test_error_implementation_setting_without_name
    ['', '=1', '*foo', '*', 'foo bar', 'fo-o', 'foo.bar=1', '日本語=値', 'ｆｏｏ'].each do |name|
      length = name[/\A[^=]*/].bytesize
      assert_parse_error("(*#{name})a", 'undefined switch', offset: 2, length:) unless name.start_with?('*')
      assert_parse_error("(**#{name})a", 'undefined switch', offset: 3, length:)
      assert_parse_error("(?:(**#{name})a)", 'undefined switch', offset: 6, length:)
    end
  end

  def test_undefined_inline_flag
    assert_parse_error('(?z)', 'undefined inline flag', offset: 2, length: 1)
  end

  def test_non_boolean_inline_flag_after_minus
    assert_parse_error('(?-a:a)', "inline flag after '-' is not boolean", offset: 3, length: 1)
    assert_parse_error('(?-d:a)', "inline flag after '-' is not boolean", offset: 3, length: 1)
    assert_parse_error('(?-u:a)', "inline flag after '-' is not boolean", offset: 3, length: 1)
  end

  def test_warning_for_redundant_minus_in_inline_flags
    warnings = collect_parse_warnings('(?--i)')
    assert_equal 1, warnings.length
    assert_equal "redundant '-' in inline flags", message_of(warnings[0])
    assert_equal 3, warnings[0].offset
    assert_equal 1, warnings[0].length
  end

  def test_group_named
    result = parse('(?<name>a)')
    assert_equal :capture, result.type
    assert_equal true, result.has_name?
    assert_equal 'name', result.name
    assert_equal 1, result.capture_num

    result = parse("(?'name'a)")
    assert_equal :capture, result.type
    assert_equal true, result.has_name?
    assert_equal 'name', result.name
    assert_equal 1, result.capture_num
  end

  def test_group_name_span
    _, first, second = parse(%q(x(?'a\u0062'y)(?<ab>z))).children
    assert_pattern { first => Naraku::Node::Capture[name: 'ab', name_offset: 4, name_length: 7] }
    assert_pattern { second => Naraku::Node::Capture[name: 'ab', name_offset: 17, name_length: 2] }

    assert_pattern { parse('(a)') => Naraku::Node::Capture[name: nil, name_offset: nil, name_length: nil] }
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
    assert_equal :assertion, result.type
    assert_equal :positive_lookahead, result.assertion_type
    assert_equal :literal, result.child.type
    assert_equal 'a', result.child.buf
  end

  def test_lookahead_negative
    result = parse('(?!a)')
    assert_equal :assertion, result.type
    assert_equal :negative_lookahead, result.assertion_type
    assert_equal :literal, result.child.type
    assert_equal 'a', result.child.buf
  end

  def test_lookbehind_positive
    result = parse('(?<=a)')
    assert_equal :assertion, result.type
    assert_equal :positive_lookbehind, result.assertion_type
    assert_equal :literal, result.child.type
    assert_equal 'a', result.child.buf
  end

  def test_lookbehind_negative
    result = parse('(?<!a)')
    assert_equal :assertion, result.type
    assert_equal :negative_lookbehind, result.assertion_type
    assert_equal :literal, result.child.type
    assert_equal 'a', result.child.buf
  end

  def test_atomic_group
    result = parse('(?>a)')
    assert_equal :atomic, result.type
    assert_equal :literal, result.child.type
    assert_equal 'a', result.child.buf
  end

  def test_absence_group
    result = parse('(?~a)')
    assert_equal :absence, result.type
    assert_equal :literal, result.child.type
    assert_equal 'a', result.child.buf
  end

  def test_conditional
    result = parse('(x)(?(1)a|b)').children[1]
    assert_equal :conditional, result.type
    assert_equal :capture_num, result.target_kind
    assert_equal 1, result.capture_num
    assert_equal [1], result.resolved_capture_nums
    assert_equal :literal, result.yes_child.type
    assert_equal 'a', result.yes_child.buf
    assert_equal :literal, result.no_child.type
    assert_equal 'b', result.no_child.buf

    result = parse('(x)(?(1)a)').children[1]
    assert_equal :conditional, result.type
    assert_equal :capture_num, result.target_kind
    assert_equal 1, result.capture_num
    assert_equal :literal, result.yes_child.type
    assert_equal 'a', result.yes_child.buf
    assert_nil result.no_child
  end

  def test_conditional_with_depth
    result = parse('(x)(?(1+1)a|b)').children[1]
    assert_equal :conditional, result.type
    assert_equal :capture_num, result.target_kind
    assert_equal 1, result.capture_num
    assert_equal true, result.has_depth?
    assert_equal 1, result.depth
    assert_equal :literal, result.yes_child.type
    assert_equal 'a', result.yes_child.buf
    assert_equal :literal, result.no_child.type
    assert_equal 'b', result.no_child.buf
  end

  def test_conditional_relative
    result = parse('(a)(?(-1)b|c)')
    assert_equal :conditional, result.children[1].type
    assert_equal 1, result.children[1].capture_num

    result = parse('(a)(?(+1)b|c)(d)')
    assert_equal :conditional, result.children[1].type
    assert_equal 2, result.children[1].capture_num
  end

  def test_conditional_named
    result = parse('(?<name>x)(?(<name>)a|b)').children[1]
    assert_equal :conditional, result.type
    assert_equal :name, result.target_kind
    assert_equal true, result.has_name?
    assert_equal 'name', result.name
    assert_nil result.capture_num
    assert_equal [1], result.resolved_capture_nums
    assert_equal :literal, result.yes_child.type
    assert_equal 'a', result.yes_child.buf
    assert_equal :literal, result.no_child.type
    assert_equal 'b', result.no_child.buf

    result = parse("(?<name>x)(?('name')a|b)").children[1]
    assert_equal :conditional, result.type
    assert_equal :name, result.target_kind
    assert_equal true, result.has_name?
    assert_equal 'name', result.name
    assert_nil result.capture_num
    assert_equal :literal, result.yes_child.type
    assert_equal 'a', result.yes_child.buf
    assert_equal :literal, result.no_child.type
    assert_equal 'b', result.no_child.buf
  end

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
    assert_parse_error('(?(1x)a)', 'invalid condition of conditional group', offset: 2, length: 3)
    assert_parse_error('(?(<a>x)a)', 'invalid condition of conditional group', offset: 2, length: 5)
    assert_parse_error('(a)(?(1)b|c|d)', 'too many branches in conditional group', offset: 11, length: 1)
  end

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

  def test_unterminated_group_head
    assert_parse_error('(?', 'unterminated group', offset: 0, length: 2)
    assert_parse_error('(?<', 'unterminated group', offset: 0, length: 3)
    assert_parse_error('(?i', 'unterminated group', offset: 0, length: 3)
    assert_parse_error('(?i-', 'unterminated group', offset: 0, length: 4)
    assert_parse_error('(?<a', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error('(?<a)b', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error("(?'a", 'unterminated group name', offset: 0, length: 3)
    assert_parse_error('(?<a\\', 'unterminated group name', offset: 0, length: 3)
  end

  def test_close_paren_ends_group_name
    assert_parse_error('(?<a)b>x)', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error("(?'a)b'x)", 'unterminated group name', offset: 0, length: 3)
    assert_parse_error('(?<1)>x)', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error('(?<a>x)\k<a)b>', 'unterminated group name', offset: 7, length: 3)
    assert_parse_error('(?<a>x)\k<a+1)>', 'unterminated group name', offset: 7, length: 3)
    assert_parse_error('(a)\k<1)>', 'unterminated group name', offset: 3, length: 3)
    assert_parse_error('(?<a>x)\g<a)b>', 'unterminated group name', offset: 7, length: 3)
    assert_parse_error('(?<a>x)(?(<a)b>)y)', 'unterminated group name', offset: 7, length: 4)

    result = parse('(?<a\\)b>x)\\k<a\\)b>')
    assert_equal 'a)b', result.children[0].name
    assert_equal [1], result.children[1].resolved_capture_nums
  end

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
    assert_equal :char_class, result.type
    assert_equal [:union, 'a', 'b', 'c'], class_sexp(result)
    assert_equal 'a', class_sexp(parse('[a]'))
    assert_equal [:union, [:char_type, :digit, true], [:char_type, :word, true]], class_sexp(parse('[\\d\\w]'))
    assert_equal [:char_prop, 'Lu', true], class_sexp(parse('[\\p{Lu}]'))
    assert_equal [:char_prop, 'Lu', false], class_sexp(parse('[\\P{Lu}]'))
    assert_equal [:char_type, :word, false], class_sexp(parse('[\\W]'))
  end

  def test_char_class_backspace
    assert_equal "\b", class_sexp(parse('[\b]'))
  end

  def test_char_class_negated
    assert_equal [:complement, [:union, 'a', 'b', 'c']], class_sexp(parse('[^abc]'))
    assert_equal [:complement, 'a'], class_sexp(parse('[^a]'))
    assert_equal [:complement, [:intersection, 'a', 'b']], class_sexp(parse('[^a&&b]'))
    assert_equal [:intersection, 'a', '^'], class_sexp(parse('[a&&^]'))
  end

  def test_char_class_range
    assert_equal [:range, 'a', 'z'], class_sexp(parse('[a-z]'))
    assert_equal [:union, [:range, 'a', 'z'], [:range, '0', '9']], class_sexp(parse('[a-z0-9]'))
    assert_equal [:union, '-', 'a'], class_sexp(parse('[-a]'))
    assert_equal [:union, 'a', '-'], class_sexp(parse('[a-]'))
    assert_equal [:range, '-', 'a'], class_sexp(parse('[--a]'))
    assert_equal [:union, 'a', '-'], class_sexp(parse("[a-\\\n]"))
    assert_equal [:union, 'a', '-'], class_sexp(parse("[a-\\\r\n\\\n]"))
    assert_equal [:range, 'a', 'b'], class_sexp(parse("[a-\\\nb]"))
  end

  def test_char_class_nested
    assert_equal [:union, 'a', 'b'], class_sexp(parse('[[ab]]'))
    assert_equal [:union, 'a', [:union, 'b', 'c']], class_sexp(parse('[a[bc]]'))
    assert_equal [:intersection, [:complement, 'a'], [:union, 'a', 'b']], class_sexp(parse('[[^a]&&[ab]]'))

    nested = parse('[a[bc]]').expr.children[1]
    assert_equal [2, 4], [nested.span_offset, nested.span_length]
    nested = parse('[a[b]]').expr.children[1]
    assert_equal [:code, 2, 3], [nested.type, nested.span_offset, nested.span_length]
  end

  def test_char_class_nested_is_not_a_range_end
    msg = 'invalid character class range'
    assert_parse_error('[a-[z]]', msg, offset: 3, length: 3)
    assert_parse_error('[x[a]-z]', msg, offset: 2, length: 3)
    assert_parse_error('[-[a]-z]', msg, offset: 2, length: 3)
    assert_parse_error('[\\w[a]-z]', msg, offset: 3, length: 3)
    assert_parse_error('[[:digit:][a]-z]', msg, offset: 10, length: 3)
    assert_parse_error('[[x]-[a]-z]', msg, offset: 5, length: 3)
    assert_parse_error('[x[y][a]-z]', msg, offset: 5, length: 3)
  end

  def test_char_class_hyphen_after_nested_class
    assert_equal [:union, 'a', '-', 'z'], class_sexp(parse('[[a]-z]'))
    assert_equal [:union, 'x', 'a', '-', 'z'], class_sexp(parse('[[x][a]-z]'))
    assert_equal [:union, [:range, 'x', 'y'], 'a', '-', 'z'], class_sexp(parse('[x-y[a]-z]'))
    assert_equal [:union, 'a', '-', [:range, 'c', 'e']], class_sexp(parse('[[a]-c-e]'))
    assert_equal [:complement, [:union, 'a', '-', 'z']], class_sexp(parse('[^[a]-z]'))
    assert_equal [:intersection, [:range, 'a', 'z'], [:union, 'b', '-', 'c']], class_sexp(parse('[a-z&&[b]-c]'))
    assert_equal [:union, 'a', '-', 'z'], class_sexp(parse('[[a]-z]', class_sets: true))
    assert_equal [:difference, [:union, 'a', 'b'], 'b'], class_sexp(parse('[[ab]--[b]]', class_sets: true))
  end

  def test_char_class_hyphen_after_nested_class_warnings
    assert_equal [], collect_parse_warnings('[[a]-z]')
    assert_equal [], collect_parse_warnings('[[x][a]-z]')
    %w([x-y[a]-z] [b&&[a]-z]).each do |pattern|
      warnings = collect_parse_warnings(pattern).map { [message_of(it), it.offset, it.length] }
      assert_equal [['literal `-` in character class', 7, 1]], warnings, pattern
    end
  end

  def test_char_class_hyphen_after_nested_class_under_strict_class_ranges
    msg = 'invalid character class range'
    assert_parse_error('[[a]-z]', msg, offset: 1, length: 3, strict_class_ranges: true)
    assert_parse_error('[x-y[a]-z]', msg, offset: 4, length: 3, strict_class_ranges: true)
    assert_parse_error('[b&&[a]-z]', msg, offset: 4, length: 3, strict_class_ranges: true)
    assert_parse_error('(*strict_class_ranges)[[a]-z]', msg, offset: 23, length: 3)
    assert_parse_error('(?:(*strict_class_ranges)[[a]-z])', msg, offset: 26, length: 3)
    assert_equal [:union, 'a', '-'], class_sexp(parse('[[a]-]', strict_class_ranges: true))
    assert_equal [:union, 'a', '-', 'z'],
                 class_sexp(parse('(*strict_class_ranges=off)[[a]-z]', strict_class_ranges: true))
    assert_equal [['invalid character class range', '[a]']], light_errors('[[a]-z]', strict_class_ranges: true)
  end

  def test_char_class_intersection
    assert_equal [:intersection, 'a', 'b'], class_sexp(parse('[a&&b]'))
    assert_equal [:intersection, 'a', 'b', 'c'], class_sexp(parse('[a&&b&&c]'))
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

  # As in the current Ruby.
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
    assert_equal [:union, 'a', '~'], class_sexp(parse('[a~]', class_sets: true))
  end

  def test_char_class_operator_ends_a_range
    assert_equal [:intersection, [:union, 'a', '-'], 'b'], class_sexp(parse('[a-&&b]'))
    assert_equal [:symmetric_difference, [:union, 'a', '-'], 'b'], class_sexp(parse('[a-~~b]', class_sets: true))
  end

  def test_char_class_mixed_operators
    msg = 'mixed operators in character class'
    assert_parse_error('[a--b&&c]', msg, offset: 5, length: 2, class_sets: true)
    assert_parse_error('[a&&b--c]', msg, offset: 5, length: 2, class_sets: true)
    assert_parse_error('[a~~b--c]', msg, offset: 5, length: 2, class_sets: true)
    assert_parse_error('[a--b--c~~d]', msg, offset: 8, length: 2, class_sets: true)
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
    assert_equal [:posix_bracket, :digit, true], class_sexp(parse('[[:digit:]]'))
    assert_equal [:posix_bracket, :digit, false], class_sexp(parse('[[:^digit:]]'))
    assert_equal [:posix_bracket, :ascii, true], class_sexp(parse('[[:ascii:]]'))
    assert_equal [:posix_bracket, :ascii, false], class_sexp(parse('[[:^ascii:]]'))
    assert_equal [:posix_bracket, :word, true], class_sexp(parse('[[:word:]]'))
  end

  def test_char_class_posix_collating_element_and_equivalence_class
    msg = 'unsupported POSIX bracket expression'
    assert_parse_error('[[.a.]]', msg, offset: 1, length: 5)
    assert_parse_error('[[=a=]]', msg, offset: 1, length: 5)
    assert_parse_error('[x[.ab.]y]', msg, offset: 2, length: 6)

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
    assert_parse_error('[[:^:]]', 'empty POSIX bracket name', offset: 1, length: 5)
    assert_parse_error('[[:foo:]]', 'invalid POSIX bracket name', offset: 3, length: 3)
    assert_parse_error('[[:^foo:]]', 'invalid POSIX bracket name', offset: 4, length: 3)
    assert_parse_error('[[:digitx:]]', 'invalid POSIX bracket name', offset: 3, length: 6)
    assert_parse_error('[[:Alpha:]]', 'invalid POSIX bracket name', offset: 3, length: 5)
    assert_parse_error('[[:^ALPHA:]]', 'invalid POSIX bracket name', offset: 4, length: 5)
  end

  def test_char_class_warnings
    warnings = collect_parse_warnings('[a-b-c]')
    assert_equal 1, warnings.length
    assert_equal 'literal `-` in character class', message_of(warnings[0])
    assert_equal 4, warnings[0].offset
    assert_equal 1, warnings[0].length

    warnings = collect_parse_warnings('[]a]')
    assert_equal 1, warnings.length
    assert_equal 'literal `]` in character class', message_of(warnings[0])
    assert_equal 1, warnings[0].offset
    assert_equal 1, warnings[0].length

    warnings = collect_parse_warnings('[--a]')
    assert_equal 1, warnings.length
    assert_equal 'literal `-` at beginning of character class', message_of(warnings[0])
    assert_equal 1, warnings[0].offset
    assert_equal 1, warnings[0].length

    warnings = collect_parse_warnings('[ --]')
    assert_equal 1, warnings.length
    assert_equal 'literal `-` at end of character class', message_of(warnings[0])
    assert_equal 3, warnings[0].offset
    assert_equal 1, warnings[0].length

    assert_equal [], collect_parse_warnings('[-a-z]')
    assert_equal [], collect_parse_warnings('[a-z-]')
  end

  def test_char_class_span
    result = parse('[a-z]')
    assert_equal :char_class, result.type
    assert_equal 0, result.span_offset
    assert_equal 5, result.span_length

    expr = result.expr
    assert_equal :range, expr.type
    assert_equal 1, expr.span_offset
    assert_equal 3, expr.span_length

    union = parse('[ab&&c]').expr.children[0]
    assert_equal [:union, 1, 2], [union.type, union.span_offset, union.span_length]

    complement = parse('x[^ab]').children[1].expr
    assert_equal [:complement, 1, 5], [complement.type, complement.span_offset, complement.span_length]
  end

  # ========================================================================
  #
  # Back references:
  #
  # ========================================================================

  def test_back_ref_number
    result = parse('(a)\1').children[1]
    assert_equal :back_ref, result.type
    assert_equal :capture_num, result.target_kind
    assert_equal false, result.has_name?
    assert_equal 1, result.capture_num
    assert_equal [1], result.resolved_capture_nums

    result = parse('(a)\k<1>').children[1]
    assert_equal :back_ref, result.type
    assert_equal :capture_num, result.target_kind
    assert_equal false, result.has_name?
    assert_equal 1, result.capture_num

    result = parse('()\k<-1>')
    assert_equal :concat, result.type
    assert_equal 2, result.children.length
    assert_equal :back_ref, result.children[1].type
    assert_equal :capture_num, result.children[1].target_kind
    assert_equal 1, result.children[1].capture_num
  end

  def test_back_ref_named
    result = parse('(?<name>a)\k<name>').children[1]
    assert_equal :back_ref, result.type
    assert_equal :name, result.target_kind
    assert_equal true, result.has_name?
    assert_equal 'name', result.name
    assert_nil result.capture_num
    assert_equal [1], result.resolved_capture_nums

    result = parse(%q((?<name>a)\k'name')).children[1]
    assert_equal :back_ref, result.type
    assert_equal :name, result.target_kind
    assert_equal true, result.has_name?
    assert_equal 'name', result.name
    assert_nil result.capture_num

    result = parse('(?<name>a)\k<name+1>').children[1]
    assert_equal :back_ref, result.type
    assert_equal :name, result.target_kind
    assert_equal true, result.has_name?
    assert_equal 'name', result.name
    assert_nil result.capture_num
    assert_equal true, result.has_depth?
    assert_equal 1, result.depth

    result = parse('(?<name>a)\k<name-1>').children[1]
    assert_equal :back_ref, result.type
    assert_equal :name, result.target_kind
    assert_equal true, result.has_name?
    assert_equal 'name', result.name
    assert_nil result.capture_num
    assert_equal true, result.has_depth?
    assert_equal(-1, result.depth)
  end

  def test_back_ref_named_with_sign_in_name
    result = parse('(?<dec-octet>x)\k<dec-octet>').children[1]
    assert_equal 'dec-octet', result.name
    assert_equal false, result.has_depth?

    result = parse('(?<a+b>x)\k<a+b>').children[1]
    assert_equal 'a+b', result.name
    assert_equal false, result.has_depth?

    result = parse('(?<a->x)\k<a->').children[1]
    assert_equal 'a-', result.name
    assert_equal false, result.has_depth?

    result = parse('(?<a-1>x)\k<a-1-2>').children[1]
    assert_equal 'a-1', result.name
    assert_equal true, result.has_depth?
    assert_equal(-2, result.depth)

    result = parse('(?<a-1>x)\k<a\\-1>').children[1]
    assert_equal 'a-1', result.name
    assert_equal false, result.has_depth?

    result = parse('(?<dec-octet>x)(?(<dec-octet>)y)')
    assert_equal :conditional, result.children[1].type
    assert_equal 'dec-octet', result.children[1].name
    assert_equal false, result.children[1].has_depth?
  end

  def test_back_ref_relative
    result = parse('(a)\k<-1>')
    assert_equal :back_ref, result.children[1].type
    assert_equal :capture_num, result.children[1].target_kind
    assert_equal 1, result.children[1].capture_num

    result = parse('(a)\k<+1>(b)')
    assert_equal :back_ref, result.children[1].type
    assert_equal :capture_num, result.children[1].target_kind
    assert_equal 2, result.children[1].capture_num

    result = parse('(a)\k<-1+0>')
    assert_equal 1, result.children[1].capture_num
    assert_equal true, result.children[1].has_depth?
    assert_equal 0, result.children[1].depth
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
    assert_equal :literal, result.type
    assert_equal 'k', result.buf

    result = parse('\ka')
    assert_equal :literal, result.type
    assert_equal 'ka', result.buf
  end

  def test_bare_back_ref_largest_number
    result = parse("#{'(a)' * 1000}\\1000").children.last
    assert_equal :back_ref, result.type
    assert_equal :capture_num, result.target_kind
    assert_equal 1000, result.capture_num
    assert_equal [1000], result.resolved_capture_nums

    # The octal escape `\100` (`@`), then the literal `1`.
    result = parse("#{'(a)' * 1001}\\1001").children.last
    assert_equal :literal, result.type
    assert_equal '@1', result.buf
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

  def test_error_invalid_back_ref_name
    assert_parse_error('(a)\k<1x>', 'invalid group name', offset: 6, length: 2)
    assert_parse_error('(a)\k<-a>', 'invalid group name', offset: 6, length: 2)
    assert_parse_error('(a)\g<1x>', 'invalid group name', offset: 6, length: 2)
  end

  def test_error_unterminated_back_ref_with_sign
    assert_parse_error('\k<name+', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error('\k<name-1', 'unterminated group name', offset: 0, length: 3)
  end

  def test_capture_depth_within_its_type
    {
      '(?<n>a)\k<n+1001>' => 1001,
      '(?<n>a)\k<n+2147483647>' => 2_147_483_647,
      '(?<n>a)\k<n-2147483648>' => -2_147_483_648,
      '(?<n>a)\k<n+0002147483647>' => 2_147_483_647,
    }.each do |pattern, depth|
      assert_equal depth, parse(pattern).children[1].depth, pattern
    end
    assert_equal 2_147_483_647, parse('(?<n>a)(?(<n+2147483647>)b)').children[1].depth
  end

  def test_error_capture_depth_too_large
    assert_parse_error('\k<name+2147483648>', 'capture depth is too large', offset: 8, length: 10)
    assert_parse_error('\k<name-2147483649>', 'capture depth is too large', offset: 8, length: 10)
    assert_parse_error('\k<name+99999999999>', 'capture depth is too large', offset: 8, length: 11)
    assert_parse_error('(?(<name+2147483648>)a)', 'capture depth is too large', offset: 9, length: 10)
  end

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

  def test_error_too_many_capture_groups
    assert_equal 65_535, parse('()' * 65_535).children.length
    assert_parse_error('()' * 65_536, 'too many capture groups', offset: 2 * 65_535, length: 1)
    assert_parse_error("#{'(?<n>)' * 65_535}(?<n>)", 'too many capture groups', offset: 6 * 65_535, length: 5)
  end

  # Where it is exceeded depends on the frames of each parser.
  def test_error_stack_limit_exceeded
    pattern = ('(' * 100) + (')' * 100)
    %i[parse parse_light].each do |method|
      error = assert_raises(Naraku::ParseError) do
        Naraku.public_send(method, pattern, Naraku::Encoding::UTF_8, limits: limits(max_parse_stack_size: 1000))
      end
      assert_match(/\Astack limit exceeded/, error.message, method)
      assert_equal '(', pattern.byteslice(error.offset, error.length), method
    end

    assert_equal :capture, parse(pattern, limits: limits(max_parse_stack_size: 1_000_000)).type
    assert_equal :capture, parse(pattern).type
  end

  def test_error_parse_depth_limit_exceeded
    assert_parse_error('a(b(c))', 'parse depth limit exceeded', offset: 3, length: 1, limits: limits(max_parse_depth: 1))
    assert_parse_error('(?:(?<n>a))', 'parse depth limit exceeded', offset: 3, length: 5, limits: limits(max_parse_depth: 1))
    assert_parse_error('[a[b[c]]]', 'parse depth limit exceeded', offset: 4, length: 1, limits: limits(max_parse_depth: 2))
    assert_parse_error('((?(1)(a)|b))', 'parse depth limit exceeded', offset: 6, length: 1, limits: limits(max_parse_depth: 2))
    assert_parse_error('a(?i)b(?m)c', 'parse depth limit exceeded', offset: 6, length: 4, limits: limits(max_parse_depth: 1))

    assert_equal :concat, parse(('a' * 100) + ('*' * 3), limits: limits(max_parse_depth: 0)).type
    assert_equal :alt, parse('(a)|(b)|[c]', limits: limits(max_parse_depth: 1)).type
  end

  # ========================================================================
  #
  # Sub-expression calls:
  #
  # ========================================================================

  def test_subexp_call
    result = parse('(a)\g<1>').children[1]
    assert_equal :call, result.type
    assert_equal :capture_num, result.target_kind
    assert_equal false, result.has_name?
    assert_equal 1, result.capture_num
    assert_equal 1, result.resolved_capture_num

    result = parse('\g<0>')
    assert_equal :call, result.type
    assert_equal :root, result.target_kind
    assert_equal false, result.has_name?
    assert_nil result.capture_num

    result = parse('(?<name>a)\g<name>').children[1]
    assert_equal :call, result.type
    assert_equal :name, result.target_kind
    assert_equal true, result.has_name?
    assert_equal 'name', result.name
    assert_nil result.capture_num
    assert_equal 1, result.resolved_capture_num

    result = parse(%q((?<name>a)\g'name')).children[1]
    assert_equal :call, result.type
    assert_equal :name, result.target_kind
    assert_equal true, result.has_name?
    assert_equal 'name', result.name
    assert_nil result.capture_num

    result = parse('()\g<-1>')
    assert_equal :concat, result.type
    assert_equal 2, result.children.length
    assert_equal :call, result.children[1].type
    assert_equal :capture_num, result.children[1].target_kind
    assert_equal 1, result.children[1].capture_num

    result = parse('(a)\g<+1>(b)')
    assert_equal :call, result.children[1].type
    assert_equal :capture_num, result.children[1].target_kind
    assert_equal 2, result.children[1].capture_num
  end

  def test_subexp_call_literal
    result = parse('\g')
    assert_equal :literal, result.type
    assert_equal 'g', result.buf

    result = parse('\ga')
    assert_equal :literal, result.type
    assert_equal 'ga', result.buf
  end

  def test_error_unterminated_call_name
    assert_parse_error('\g<', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error('\g<name', 'unterminated group name', offset: 0, length: 3)
    assert_parse_error(%q(\g'name), 'unterminated group name', offset: 0, length: 3)
  end

  def light_errors(pattern, encoding: Naraku::Encoding::UTF_8, **)
    Naraku.parse_light(pattern, encoding, recovers_errors: true, **)
    []
  rescue Naraku::ParseError => e
    e.errors.map { [it.message[/\A(.*) \(at /, 1], pattern.byteslice(it.offset, it.length)] }
  end

  def test_light_parser_reads_on_after_errors
    assert_equal [['unmatched close parenthesis', ')']] * 3, light_errors(')))')
    assert_equal [['empty operand in character class', '&&'], ['empty character class', '[]']], light_errors('[a&&]b[]')
    assert_equal [['nothing to repeat', '*'], ['unterminated group', '(']], light_errors('*(a')
  end

  def test_light_parser_reads_on_after_keep_in_lookaround
    assert_equal [[KEEP_IN_LOOKAROUND_MESSAGE, '\K'], [KEEP_IN_LOOKAROUND_MESSAGE, '\K'],
                  ['unmatched close parenthesis', ')']],
                 light_errors('(?=\K)\K(?<!a(?:\K))\K)')
  end

  def test_light_parser_reads_on_after_errors_in_names
    assert_equal [['empty group name', '(?<>'], ['character class range out of order', 'b-a']],
                 light_errors('(?<>a)[b-a]')
    assert_equal [['invalid group name', '1'], ['empty group name', '\\k<>']], light_errors('(?<1>a)\\k<>')
    assert_equal [['empty group name', '(?<>'], ['group number in a pattern with named groups', '\\1']],
                 light_errors('(?<>a)\\1')
    assert_equal [['invalid group number', '0'], ['undefined group', '-1'], ['invalid group number', '+0']],
                 light_errors('\\k<0>\\k<-1>\\g<+0>')
    assert_equal [['capture depth is too large', '99999999999'], ['unmatched close parenthesis', ')']],
                 light_errors('(?<a>.)\\k<a+99999999999>)')
    assert_equal [['unterminated group name', '(?<']], light_errors('(?<a)b>)')
  end

  def test_light_parser_reads_on_after_errors_in_escapes
    assert_equal [['unknown escape sequence', '\\i'], ['unknown escape sequence', '\\o'], ['unmatched close parenthesis', ')']],
                 light_errors('(*strict_escapes)\\i\\o)')
    assert_equal [['empty character property name', '\\p{}'], ['empty character name', '\\N{}']], light_errors('(*character_names)\\p{}\\N{}')
  end

  def test_light_parser_reads_on_after_errors_in_codes
    assert_equal [['incomplete \\x escape sequence', '\\x'], ['duplicate \\M- escape sequence', '\\c\\M-\\M'],
                  ['too large octal escape sequence', '\\400'], ['nothing to repeat', '*']],
                 light_errors('\\xZ\\c\\M-\\M-a\\400|*')
    assert_equal [['incomplete escaped byte sequence', '\\xE3\\x81'], ['nothing to repeat', '*']],
                 light_errors('\\xE3\\x81|*')
    assert_equal [['incomplete escaped byte sequence', '\\xE3'], ['code point is out of range', 'FFFFFFFF']],
                 light_errors('\\xE3\\x{FFFFFFFF}')
    assert_equal [['code point is out of range', '110000'], ['nothing to repeat', '*']], light_errors('[\\x{110000}-a]|*')
    assert_equal [['code point is out of range', 'FFFFFFFF'], ['invalid hexadecimal digit in escape sequence', 'g']],
                 light_errors('\\x{FFFFFFFF g}')
    assert_equal [['code point is out of range', '110000'], ['nothing to repeat', '*']],
                 light_errors('\\u{41 110000 42}|*')
    assert_equal [['empty braces of escape sequence', '\\u{}'], ['nothing to repeat', '*']], light_errors('\\u{}|*')
    assert_equal [['invalid hexadecimal digit in escape sequence', 'G'], ['nothing to repeat', '*']],
                 light_errors('\\u{4G 41}|*')
    assert_equal [['invalid hexadecimal digit in escape sequence', 'G']], light_errors('(\\u{G)|*')
    assert_equal [['empty braces of escape sequence', '\\u{}']], light_errors('(?<a\\u{}b>.)\\k<ab>')
    assert_equal [['code point is out of range', '110000']], light_errors('(?<a\\u{110000}b>.)\\k<ab>')
    assert_equal [['non-ASCII Unicode escape sequence in non-Unicode encoding', '3042'], ['nothing to repeat', '*']],
                 light_errors('\\u{41 3042 42}|*', encoding: Naraku::Encoding::SHIFT_JIS, fixed_encoding: true)
    assert_equal [['nothing to repeat', '*']], light_errors('\\u{41 3042 42}|*', encoding: Naraku::Encoding::SHIFT_JIS)
  end

  def test_light_parser_reads_on_after_errors_in_flags_and_switches
    assert_equal [['undefined switch', 'foo'], ['invalid switch value', 'on']], light_errors('(*foo)(*class_sets=on)')
    assert_equal [['undefined inline flag', 'z'], ["inline flag after '-' is not boolean", 'a'],
                  ['undefined inline flag', 'q'], ["inline flag after '-' is not boolean", 'u']],
                 light_errors('(?iz-a:b)(?q)(?-u)')
    assert_equal [['undefined inline flag', '+']], light_errors('(?i+a)')
  end

  def test_light_parser_reads_on_after_errors_in_posix_brackets
    assert_equal [['invalid POSIX bracket name', 'foo'], ['empty POSIX bracket name', '[::]'],
                  ['unsupported POSIX bracket expression', '[.a.]']],
                 light_errors('[[:foo:][::][[.a.]]]')
  end

  def test_light_parser_reads_on_after_errors_in_conditions
    assert_equal [['invalid condition of conditional group', '(x'], ['nothing to repeat', '*']],
                 light_errors('(a)(?(x)b|c)|*')
    assert_equal [['invalid condition of conditional group', '(<a>x'], ['nothing to repeat', '*']],
                 light_errors('(?<a>.)(?(<a>x)b|c)|*')
    assert_equal [['empty group name', '(?(<>'], ['nothing to repeat', '*']], light_errors('(a)(?(<>)b|c)|*')
    assert_equal [['invalid group number', '0'], ['nothing to repeat', '*']], light_errors('(a)(?(0)b|c)|*')
    assert_equal [['undefined group', '-5'], ['nothing to repeat', '*']], light_errors('(a)(?(-5)b)|*')
    assert_equal [['invalid condition of conditional group', '(x']], light_errors('(a)(?(x')
  end

  def test_light_parser_reads_on_after_errors_in_quantifiers
    assert_equal [['numbers in quantifier are out of order', '{3,2}'],
                  ['number in quantifier is too large', '99999999999'],
                  ['numbers in quantifier are out of order', '{2,1}']],
                 light_errors('a{3,2}b{99999999999}c{2,1}')
    assert_equal [['number in quantifier is too large', '99999999999']], light_errors('a{99999999999')
  end

  def test_light_parser_reports_one_error_for_a_range
    assert_equal [['invalid character class range', '\w']], light_errors('[\w-\d]')
    assert_equal [['invalid character class range', '\d']], light_errors('[a-\d]')
    assert_equal [['invalid character class range', '\w'], ['invalid character class range', '\s']],
                 light_errors('[\w-\d][a-\s]')
  end

  def test_light_parser_reports_errors_in_order_of_places
    assert_equal [['undefined group', '\1'], ['unmatched close parenthesis', ')']], light_errors('\1)')
    assert_equal [['unmatched close parenthesis', ')'], ['undefined group', '\k<q>'],
                  ['unmatched close parenthesis', ')']],
                 light_errors('a)\k<q>(?<p>)b)')
    assert_equal [['unterminated group', '('], ['invalid character class range', '\w']], light_errors('(a[\w-\d]')
    assert_parse_error('\1)', 'unmatched close parenthesis', offset: 2, length: 1)
    assert_parse_error('(a[\w-\d]', 'invalid character class range', offset: 3, length: 2)
  end

  def test_light_parser_decides_the_encoding_as_the_compiler
    utf8 = Naraku::Encoding::UTF_8
    ['\p{Alpha}', 'a(?#ą)b', '(?x)a # ą', 'ą', '\u0105', '\p{Greek}', '(?<名>a)'].each do |pattern|
      compiled = Naraku::Regexp.new(pattern, utf8)
      assert_equal compiled.fixed_encoding? ? :given : :not_fixed, Naraku.parse_light(pattern, utf8).encoding, pattern
    end
    # rubocop:disable Naming/VariableNumber
    assert_equal :utf_8, Naraku.parse_light('\u3042', Naraku::Encoding::EUC_JP).encoding
    assert_equal :ascii_8bit, Naraku.parse_light('\x80', Naraku::Encoding::US_ASCII).encoding
    # rubocop:enable Naming/VariableNumber
    assert_equal :given, Naraku.parse_light('a', utf8, fixed_encoding: true).encoding
    error = assert_raises(Naraku::ParseError) { Naraku.parse_light('\u3042', Naraku::Encoding::EUC_JP, no_encoding: true) }
    assert_equal Naraku::C::ERR_UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING, error.code
  end

  PROP_NAMES = %w[Alpha alpha X_Digit Word Alnum ASCII Punct Print Graph Cntrl Space Blank Lower Upper XDigit
                  PosixAlpha XPosixPunct L Lu Letter Uppercase_Letter Greek Han Latin Common Any Assigned Emoji
                  White_Space In_Basic_Latin Age=6.0 RGI_Emoji Basic_Emoji].freeze

  # A pattern that writes only ASCII fixes its encoding where it does not
  # compile for US-ASCII.
  def test_encoding_is_fixed_where_us_ascii_cannot_compile
    utf8 = Naraku::Encoding::UTF_8
    us_ascii = Naraku::Encoding::US_ASCII
    heads = ['', '(*unicode_consistent)', '(*class_sets)(*string_escapes)', '(*unicode_consistent)(*class_sets)(*string_escapes)']
    bodies = PROP_NAMES.flat_map { ["\\p{#{it}}", "\\P{#{it}}", "\\p{^#{it}}", "[a\\p{#{it}}]", "[^\\p{#{it}}&&b]"] } +
             ['(?u)\w\b', '(?a)[[:alpha:]]\d', '(?i)k', '[[:word:]\X]']
    heads.product(bodies).each do |head, body|
      pattern = head + body
      fixed = begin
        Naraku::Regexp.new(pattern, utf8).fixed_encoding?
      rescue Naraku::ParseError
        next
      end
      compiles = begin
        Naraku::Regexp.new(pattern, us_ascii, fixed_encoding: true)
        true
      rescue Naraku::ParseError
        false
      end
      assert_equal !compiles, fixed, pattern
      assert_equal fixed ? :given : :not_fixed, Naraku.parse_light(pattern, utf8).encoding, pattern
    end
  end

  # ========================================================================
  #
  # Fragments of a literal:
  #
  # ========================================================================

  # [code, fragment index, offset, length] of each error.
  def fragment_errors(fragments, enc = Naraku::Encoding::UTF_8, **)
    Naraku.parse_fragments(fragments, enc, recovers_errors: true, **)
    []
  rescue Naraku::ParseError => e
    e.errors.map { [it.code, it.fragment_index, it.offset, it.length] }
  end

  def test_fragments_have_the_errors_of_the_escapes_as_ruby
    codes = Naraku::ErrorCode
    assert_equal [[codes::INCOMPLETE_HEX_ESCAPE, 1, 0, 2]], fragment_errors(['a', :interpolation, '\xZZ'])
    assert_equal [[codes::INCOMPLETE_HEX_ESCAPE, 0, 0, 2]], fragment_errors(['\x', :interpolation, '41'])
    assert_equal [[codes::INCOMPLETE_ESCAPED_BYTE_SEQUENCE, 0, 0, 4]], fragment_errors(['\xE9', :interpolation])
    assert_equal [[codes::INCOMPLETE_ESCAPED_BYTE_SEQUENCE, 0, 0, 4], [codes::INVALID_ESCAPED_BYTE_SEQUENCE, 1, 0, 4],
                  [codes::INVALID_ESCAPED_BYTE_SEQUENCE, 1, 4, 4]],
                 fragment_errors(['\xE3', :interpolation, '\x81\x82'])
    assert_equal [[codes::UNTERMINATED_CODE_ESCAPE, 0, 0, 3]], fragment_errors(['\u{41 ', :interpolation, ' 42}'])
    [
      ['(?<', :interpolation, '>a)'], ['\p{', :interpolation, 'Alpha}'], ['\k<', :interpolation, '>'],
      ['[', :interpolation, ']'], ['(?x) # \xE9 ', :interpolation]
    ].each do |fragments|
      assert_equal [], fragment_errors(fragments), fragments.inspect
    end
    assert_nil Naraku.parse_fragments(['\xE9', :interpolation], Naraku::Encoding::US_ASCII)
  end

  def test_each_part_of_the_fragments_is_read_alone
    incomplete = Naraku::ErrorCode::INCOMPLETE_ESCAPED_BYTE_SEQUENCE
    assert_equal [[incomplete, 1, 1, 4]], fragment_errors(['(?# ', :interpolation, ' \xE9)'])
    assert_equal [[incomplete, 1, 2, 4]], fragment_errors(['(?x)', :interpolation, '# \xE9'])
    assert_equal [[incomplete, 1, 1, 4]], fragment_errors(['# ', :interpolation, ' \xE9'], extended_mode: true)
    assert_equal [[incomplete, 1, 2, 4]], fragment_errors(['[', :interpolation, '# \xE9]', "\n"])
    [
      [['(?# \xE9)', :interpolation], {}],
      [["(?x)# \\xE9\n", :interpolation], {}],
      [["(?x:# \\xE9\n)", :interpolation], {}],
      [["# \\xE9\n", :interpolation], { extended_mode: true }],
      [['a', :interpolation, '# \xE9'], { extended_mode: true }],
      [['(?-x)', :interpolation, '# \xE9'], { extended_mode: true }],
    ].each do |fragments, options|
      assert_equal [], fragment_errors(fragments, **options), fragments.inspect
    end
  end

  def test_fragments_have_the_comments_of_the_extended_mode
    comment = '#\xE9'
    in_comment = ['(?x)', '(?x:', '(?i-m)(?mx)', '((?x)', '(?x:(?-x:a)', '(?x:(?-x:(?x)', '(?x)(?-x:a)',
                  '(?x)[#]', '(?x)[]#]', '(?x)[^]#]', '(?x)[a[#]#]', '(?x)\#', '(?x)(?<a#b>c)', '(?x)(?<a#b>c)\k<a#b>',
                  '(?x)(?<a#b>c)(?(<a#b>)d)', '(?x)(?#[)', '(?x))']
    out_of_comment = ['', '(?-x)', '(?x:)', '((?x))', '(?x)(?-x)', '(?x)(?-x:', '(?x:(?-x)', '(?x:(?-x))', '(?x:(?-x:a))',
                      '(?x)[', '(?x)[a]b[', '(?x)[[a]', '(?x:[)]\))']
    in_comment.each { assert_equal [], fragment_errors([it + comment]), it }
    incomplete = Naraku::ErrorCode::INCOMPLETE_ESCAPED_BYTE_SEQUENCE
    out_of_comment.each { assert_equal [[incomplete, 0, it.bytesize + 1, 4]], fragment_errors([it + comment]), it }
  end

  def test_fragments_have_no_errors_of_the_structure
    assert_equal [[Naraku::ErrorCode::INCOMPLETE_HEX_ESCAPE, 2, 0, 2]],
                 fragment_errors(['a)(', :interpolation, '(?<n>[', :interpolation, '\xZZ'])
    [
      ['[z', :interpolation, '-a]'], ['[', :interpolation, ']'], ['[z-a]', :interpolation], ['[]', :interpolation],
      ['(a', :interpolation, 'b'], ['+a**{2,1}', :interpolation], ['\p{Foo}\g<n>\k<9>', :interpolation]
    ].each do |fragments|
      assert_equal [], fragment_errors(fragments), fragments.inspect
    end
    assert_equal [], fragment_errors(['(?', :interpolation, ')a{1,', :interpolation, '}\k<m>'])
    # A part split in two is read as one.
    assert_equal [], fragment_errors(['\x', '41\u{41', '}'])
    error = assert_raises(Naraku::ParseError) { Naraku.parse_fragments(['a', :interpolation, 'b\xZZ'], Naraku::Encoding::UTF_8) }
    assert_equal [Naraku::ErrorCode::INCOMPLETE_HEX_ESCAPE, 1, 'b\xZZ', 1, 2],
                 [error.code, error.fragment_index, error.pattern, error.offset, error.length]
  end

  def test_each_part_of_the_fragments_is_of_one_encoding
    euc_jp = Naraku::Encoding::EUC_JP
    us_ascii = Naraku::Encoding::US_ASCII
    unicode_escape = Naraku::ErrorCode::UNICODE_ESCAPE_IN_NON_UNICODE_ENCODING
    hiragana_a = "\xA4\xA2".dup.force_encoding(Encoding::EUC_JP)
    assert_equal [[unicode_escape, 0, 4, 4]], fragment_errors(["#{hiragana_a}\\u3042", :interpolation], euc_jp)
    assert_equal [[unicode_escape, 1, 2, 4]], fragment_errors([hiragana_a, '\u3042'], euc_jp)
    assert_equal [[unicode_escape, 0, 2, 4]], fragment_errors(['\u3042\xE9', :interpolation], us_ascii)
    [
      [[hiragana_a, :interpolation, '\u3042'], euc_jp],
      [['\u3042', :interpolation, '\xE9'], us_ascii],
      [['\u3042', :interpolation, 'a'], us_ascii],
      [['\u3042', :interpolation], euc_jp],
      [['a', :interpolation, 'b'], us_ascii],
      [['\p{', :interpolation, '}'], us_ascii],
    ].each do |fragments, enc|
      assert_equal [], fragment_errors(fragments, enc), fragments.inspect
    end
  end

  def test_fragments_have_the_bytes_that_can_begin_a_character_as_an_invalid_byte_sequence
    invalid = Naraku::ErrorCode::INVALID_BYTE_SEQUENCE_IN_PATTERN
    assert_equal [[invalid, 0, 1, 2]], fragment_errors(["a\xE3\x81|"])
    assert_equal [[invalid, 0, 0, 2]], fragment_errors(["\xE3\x81"])
    assert_equal [[invalid, 0, 0, 2], [invalid, 1, 0, 1]], fragment_errors(["\xE3\x81", :interpolation, "\x82a"])
    assert_equal [[invalid, 0, 1, 3], [invalid, 1, 0, 1]], fragment_errors(["a\xF0\x90\x80", :interpolation, "\x80"])
    assert_equal [[invalid, 0, 0, 1]], fragment_errors(["\xED\xA0\x80"])
    assert_equal [[invalid, 0, 0, 1]], fragment_errors(["\xFF"])
    assert_equal [[invalid, 0, 0, 2]], fragment_errors(["\x8F\xA1|".b], Naraku::Encoding::EUC_JP)
    assert_equal [[invalid, 0, 0, 1], [invalid, 1, 0, 1]],
                 fragment_errors(["\x82".b, :interpolation, "\xA0".b], Naraku::Encoding::WINDOWS_31J)
    assert_equal [[invalid, 0, 0, 3]], fragment_errors(["\x81\x30\x81".b, :interpolation, '0'], Naraku::Encoding::GB18030)
  end

  # ========================================================================
  #
  # Combined patterns:
  #
  # ========================================================================

  def test_combined_literal_quantifier_alt
    result = parse('ab*|cd+')
    assert_equal :alt, result.type
    assert_equal 2, result.children.length

    left = result.children[0]
    assert_equal :concat, left.type
    assert_equal 2, left.children.length
    assert_equal :literal, left.children[0].type
    assert_equal 'a', left.children[0].buf
    assert_equal :quantifier, left.children[1].type

    right = result.children[1]
    assert_equal :concat, right.type
    assert_equal 2, right.children.length
    assert_equal :literal, right.children[0].type
    assert_equal 'c', right.children[0].buf
    assert_equal :quantifier, right.children[1].type
  end

  def test_multiple_quantifiers
    result = parse('a*{2}')
    assert_equal :quantifier, result.type
    assert_equal 2, result.min
    assert_equal 2, result.max
    assert_equal :greedy, result.quantifier_type

    child = result.child
    assert_equal :quantifier, child.type
    assert_equal 0, child.min
    assert_equal false, child.has_max?
    assert_nil child.max
    assert_equal :greedy, child.quantifier_type

    child = child.child
    assert_equal :literal, child.type
    assert_equal 'a', child.buf
  end

  def test_assertion_in_concat
    result = parse('^a$')
    assert_equal :concat, result.type
    assert_equal 3, result.children.length
    assert_equal :assertion, result.children[0].type
    assert_equal :begin_of_line, result.children[0].assertion_type
    assert_equal :literal, result.children[1].type
    assert_equal :assertion, result.children[2].type
    assert_equal :end_of_line, result.children[2].assertion_type
  end
end
