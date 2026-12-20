# frozen_string_literal: true

require_relative 'test_helper'
require 'objspace'

class CTest < Minitest::Test
  C = Naraku::C
  UTF_8 = C::Encoding::UTF_8
  SHIFT_JIS = C::Encoding::SHIFT_JIS
  CASE_FOLD = { kind: C::CASE_FOLD_FULL, locale: C::CASE_FOLD_LOCALE_NONE }.freeze
  OPTIONS = {
    extended_mode: false, ignore_case: false, dot_allows_newline: false, char_type_is_ascii_only: true,
    posix_bracket_is_ascii_only: false, class_sets: false, string_escapes: false, unicode_consistent: false,
    strict_escapes: false, grapheme_cluster_boundaries: false, strict_assertion_quantifiers: false,
    character_names: false, possessive_intervals: false, strict_class_ranges: false, case_fold: CASE_FOLD,
    limits: {
      max_interval_bound: C::DEFAULT_MAX_INTERVAL_BOUND, max_parse_depth: C::DEFAULT_MAX_PARSE_DEPTH,
      max_parse_arena_size: C::DEFAULT_MAX_PARSE_ARENA_SIZE, max_parse_stack_size: C::DEFAULT_MAX_PARSE_STACK_SIZE,
      max_nfa_size: C::DEFAULT_MAX_NFA_SIZE, max_dfa_cache_size: C::DEFAULT_MAX_DFA_CACHE_SIZE,
      max_pike_cache_size: C::DEFAULT_MAX_PIKE_CACHE_SIZE
    }.freeze,
    stack_base: 0
  }.freeze
  NO_CALLBACKS = { data: nil, warning: nil, named_capture: nil, error: nil }.freeze

  SCHEME_CALLS = {
    scheme_info: [], scheme_can_be_non_first_byte: [0x80], scheme_next: ['a'], scheme_scan: ['a'],
    scheme_count: ['a'], scheme_offset_of: ['a', 0], scheme_invalid_span: ['a'], scheme_char_head: ['a', 0],
    scheme_encode: [0x61, 6]
  }.freeze

  MODE_CALLS = {
    encoding_prop_name_lookup: ['Alpha'], encoding_prop_kind: [0], encoding_has: [0x61, 0], encoding_starts_constant: [0x41],
    encoding_string_prop_kind: [0], encoding_char_name_lookup: ['DIGIT ZERO'], encoding_fold: [CASE_FOLD, 0x41],
    encoding_unfold: [CASE_FOLD, [0x61]], encoding_unfold_prefixes: [CASE_FOLD, [0x61]],
    encoding_prop_ranges: [1, NARAKU_ENCODING_CACHE],
    encoding_string_prop_strings: [C.prop_name_lookup('RGI_Emoji')[:string_prop], NARAKU_ENCODING_CACHE],
    encoding_fold_classes: [CASE_FOLD, NARAKU_ENCODING_CACHE],
    encoding_folded_from_others: [CASE_FOLD, NARAKU_ENCODING_CACHE, 0x61], encoding_case_map: [C::CASE_MAP_UPCASE, C::CASE_MAP_LOCALE_NONE, nil, 'a', 8],
    encoding_case_map_code: [C::CASE_MAP_UPCASE, C::CASE_MAP_LOCALE_NONE, 0x61],
    encoding_normalize: [C::NORMALIZATION_NFC, 'a', 8], encoding_is_normalized: [C::NORMALIZATION_NFC, 'a'],
    encoding_normalized_span: [C::NORMALIZATION_NFC, 'a'], encoding_grapheme_next: [nil, 'a'],
    encoding_grapheme_count: ['a'], encoding_grapheme_is_boundary: ['a', 0, nil],
    encoding_grapheme_next_boundary: ['a', 0, nil], encoding_grapheme_prev_boundary: ['a', 1, nil]
  }.freeze

  def test_returned_values_are_frozen_without_freezing_arguments
    input = +'a'
    fold = CASE_FOLD.dup
    assert_predicate C.encoding_fold(UTF_8, C::CHARSET_COMPAT, fold, 65), :frozen?
    refute_predicate fold, :frozen?
    info = C.scheme_info(C::SCHEME_UTF_8)
    assert_predicate info, :frozen?
    assert_predicate info.fetch(:single_byte_chars), :frozen?
    output = C.encoding_normalize(UTF_8, C::CHARSET_COMPAT, C::NORMALIZATION_NFC, input, 8)
    assert_predicate output, :frozen?
    assert output.all?(&:frozen?)
    refute_predicate input, :frozen?
    error, result = C.parse(input, UTF_8, OPTIONS)
    assert_predicate error, :frozen?
    refute_predicate result, :frozen?
    assert_predicate C.parse_result_limits(result), :frozen?
    C.parse_result_free(result)
  end

  def test_nested_c_sequences_and_state_are_frozen_copies
    pattern = new_pattern('(?<a>x)(?<a>y)', C.encoding_cache_new)
    names = C.pattern_group_names(pattern)
    assert_predicate names, :frozen?
    assert_predicate names.first, :frozen?
    assert names.first.all?(&:frozen?)
    entries = C.parse_result_capture_entries(parse('(?<a>x)'))
    assert_predicate entries, :frozen?
    assert_predicate entries.first, :frozen?
    assert_predicate entries.first.fetch(:name), :frozen?
    assert_predicate entries.first.fetch(:capture_nums), :frozen?
    state = C::GRAPHEME_STATE_INIT.dup
    result = C.encoding_grapheme_next(UTF_8, C::CHARSET_COMPAT, state, 'a')
    assert_predicate result, :frozen?
    assert_predicate result.last, :frozen?
    refute_same state, result.last
    refute_predicate state, :frozen?
    assert_equal C::GRAPHEME_STATE_INIT, state
  end

  def test_numeric_conversion_can_release_the_cache
    cache = C.encoding_cache_new
    code = Object.new
    code.define_singleton_method(:to_int) do
      C.encoding_cache_free(cache)
      65
    end
    assert_raises(ArgumentError) { C.encoding_folded_from_others(UTF_8, C::CHARSET_COMPAT, CASE_FOLD, cache, code) }
  end

  def test_prism_helpers
    enc = C::PrismEncoding::UTF_8
    assert C.prism_encoding_starts_constant(enc, 65, 0)
    refute C.prism_encoding_starts_constant(enc, 97, 0)
    assert_nil C.prism_error_message(C::SUCCESS)
    assert_raises(TypeError) { C.prism_encoding_starts_constant(UTF_8, 65, 0) }
  end

  def test_match_in_span
    program = new_program('a', nil)
    text = +'xax'
    starts = { match: [span(0, 1), span(0, 0), span(0, 4)], match_backward: [span(1, 3), span(3, 3), span(1, 4)] }
    starts.each do |method, (found, none, beyond)|
      [false, true].each do |whole_match_only|
        result = C.public_send(method, program, nil, nil, text, found, whole_match_only, true)
        assert result.last
        assert_equal [span(1, 2)], result.first[:captures]
        assert_predicate result, :frozen?
        assert_predicate result.first, :frozen?
        assert_predicate result.first[:captures], :frozen?
        refute C.public_send(method, program, nil, nil, text, none, whole_match_only, true).last
        assert_equal [span(1, 2)], C.public_send(method, program, nil, nil, text, beyond, whole_match_only, true).first[:captures]
      end
    end
    refute_predicate text, :frozen?
  end

  def span(first, last) = { begin: first, end: last }

  def spans(*positions) = positions.each_slice(2).map { span(*it) }

  def all(str) = span(0, str.bytesize)

  def parse(pattern = 'a', encoding: UTF_8, options: OPTIONS)
    error, result = C.parse(pattern, encoding, options)
    assert_equal({ error: C::SUCCESS, offset: 0, length: 0 }, error)
    result
  end

  def assert_c_error(code, message = nil, &)
    error = assert_raises(C::Error, message, &)
    assert_equal code, error.code, message
    assert_equal C.error_message(code), error.message, message
  end

  # ---- Schemes

  def test_scheme_calls
    SCHEME_CALLS.each { |name, arguments| C.public_send(name, C::SCHEME_UTF_8, *arguments) }
    assert_equal SCHEME_CALLS.keys.sort, (C.singleton_methods.grep(/\Ascheme_/) - %i[scheme_info_is_single_byte_char scheme_char_head_cached]).sort
  end

  def test_scheme_out_of_the_schemes
    SCHEME_CALLS.each do |name, arguments|
      [-1, C::SCHEME_COUNT, 1 << 20].each do |scheme|
        assert_raises(ArgumentError, "#{name} of #{scheme}") { C.public_send(name, scheme, *arguments) }
      end
      assert_raises(RangeError, name) { C.public_send(name, 1 << 70, *arguments) }
      assert_raises(TypeError, name) { C.public_send(name, :utf, *arguments) }
      assert_raises(TypeError, name) { C.public_send(name, UTF_8, *arguments) }
    end
  end

  def test_bytes
    %i[scheme_next scheme_invalid_span].each do |name|
      assert_raises(ArgumentError, name) { C.public_send(name, C::SCHEME_UTF_8, '') }
    end
    %i[scheme_next scheme_scan scheme_count scheme_invalid_span].each do |name|
      assert_raises(TypeError, name) { C.public_send(name, C::SCHEME_UTF_8, nil) }
      assert_raises(TypeError, name) { C.public_send(name, C::SCHEME_UTF_8, 0x61) }
    end
  end

  def test_byte_out_of_range
    info = C.scheme_info(C::SCHEME_SHIFT_JIS)
    assert C.scheme_info_is_single_byte_char(info, 0xA1)
    refute C.scheme_info_is_single_byte_char(info, 0x81)
    [-1, 256, 1 << 70].each do |byte|
      assert_raises(ArgumentError, byte.to_s) { C.scheme_info_is_single_byte_char(info, byte) }
      assert_raises(ArgumentError, byte.to_s) { C.scheme_can_be_non_first_byte(C::SCHEME_UTF_8, byte) }
    end
    assert_raises(TypeError) { C.scheme_can_be_non_first_byte(C::SCHEME_UTF_8, 'a') }
  end

  def test_scheme_info_that_is_not_one
    info = C.scheme_info(C::SCHEME_UTF_8)
    assert_equal %i[min_len max_len single_byte_below flags single_byte_chars], info.keys
    assert_raises(TypeError) { C.scheme_info_is_single_byte_char(nil, 0) }
    assert_raises(TypeError) { C.scheme_info_is_single_byte_char(C::SCHEME_UTF_8, 0) }
    assert_raises(ArgumentError) { C.scheme_info_is_single_byte_char({}, 0) }
    assert_raises(ArgumentError) { C.scheme_info_is_single_byte_char(info.merge(more: 1), 0) }
    assert_raises(ArgumentError) { C.scheme_info_is_single_byte_char(info.except(:flags).merge(flag: 1), 0) }
    assert_raises(ArgumentError) { C.scheme_info_is_single_byte_char(info.merge(min_len: 256), 0) }
    assert_raises(ArgumentError) { C.scheme_info_is_single_byte_char(info.merge(single_byte_chars: [0, 0, 0]), 0) }
    assert_raises(ArgumentError) { C.scheme_info_is_single_byte_char(info.merge(single_byte_chars: [0] * 5), 0) }
    assert_raises(TypeError) { C.scheme_info_is_single_byte_char(info.merge(single_byte_chars: 0), 0) }
    assert_raises(RangeError) { C.scheme_info_is_single_byte_char(info.merge(single_byte_chars: [1 << 64, 0, 0, 0]), 0) }
  end

  def test_position_out_of_the_bytes
    assert_equal 3, C.scheme_char_head(C::SCHEME_UTF_8, 'abc', 3)
    [4, -1, 1 << 62].each do |pos|
      assert_raises(ArgumentError, pos.to_s) { C.scheme_char_head(C::SCHEME_UTF_8, 'abc', pos) }
      assert_raises(ArgumentError, pos.to_s) { C.encoding_grapheme_is_boundary(UTF_8, C::CHARSET_COMPAT, 'abc', pos, nil) }
      assert_raises(ArgumentError, pos.to_s) { C.encoding_grapheme_prev_boundary(UTF_8, C::CHARSET_COMPAT, 'abc', pos, nil) }
    end
    assert_equal 3, C.encoding_grapheme_next_boundary(UTF_8, C::CHARSET_COMPAT, 'abc', 1 << 62, nil)
    assert_equal 3, C.scheme_offset_of(C::SCHEME_UTF_8, 'abc', 1 << 62)
  end

  def test_capacity_of_scheme_encode
    assert_equal [{ written: 3, status: C::ENCODE_OK }, "\xE3\x81\x82".b], C.scheme_encode(C::SCHEME_UTF_8, 0x3042, 6)
    assert_equal [{ written: 0, status: C::ENCODE_NO_ROOM }, ''.b], C.scheme_encode(C::SCHEME_UTF_8, 0x3042, 2)
    assert_equal [{ written: 3, status: C::ENCODE_OK }, nil], C.scheme_encode(C::SCHEME_UTF_8, 0x3042, nil)
    [-1, C::SCHEME_MAX_CHAR_LEN + 1, 1 << 40].each do |cap|
      assert_raises(ArgumentError, cap.to_s) { C.scheme_encode(C::SCHEME_UTF_8, 0x3042, cap) }
    end
    assert_raises(TypeError) { C.scheme_encode(C::SCHEME_UTF_8, 0x3042, '6') }
  end

  def changing(bytes, value)
    Object.new.tap do |number|
      number.define_singleton_method(:to_int) do
        bytes.replace('a')
        GC.start
        value
      end
    end
  end

  def test_number_that_changes_the_bytes
    long = -> { +('abc' * 2000) }
    bytes = long.call
    assert_equal 1, C.scheme_offset_of(C::SCHEME_UTF_8, bytes, changing(bytes, 5))
    bytes = long.call
    assert_equal 1, C.scheme_char_head(C::SCHEME_UTF_8, bytes, changing(bytes, 1))
    bytes = long.call
    assert_raises(ArgumentError) { C.scheme_char_head(C::SCHEME_UTF_8, bytes, changing(bytes, 5)) }
    %i[encoding_grapheme_is_boundary encoding_grapheme_prev_boundary].each do |name|
      bytes = long.call
      assert_raises(ArgumentError, name) { C.public_send(name, UTF_8, C::CHARSET_COMPAT, bytes, changing(bytes, 5), nil) }
    end
    bytes = long.call
    assert_equal 1, C.encoding_grapheme_next_boundary(UTF_8, C::CHARSET_COMPAT, bytes, changing(bytes, 5), nil)
    bytes = long.call
    assert_equal 'A'.b, C.encoding_case_map(UTF_8, C::CHARSET_COMPAT, C::CASE_MAP_UPCASE, C::CASE_MAP_LOCALE_NONE, nil, bytes, changing(bytes, 8)).last
    bytes = long.call
    assert_equal 'a'.b, C.encoding_normalize(UTF_8, C::CHARSET_COMPAT, C::NORMALIZATION_NFC, bytes, changing(bytes, 8)).last
    bytes = long.call
    result = C.parse(bytes, UTF_8, OPTIONS.merge(stack_base: changing(bytes, 0))).last
    assert_equal 'a', C.node_t(C.parse_result_root(result))[:buf]
    bytes = long.call
    options = OPTIONS.merge(stack_base: changing(bytes, 0))
    assert_equal C::SUCCESS, C.prism_parse_regexp(bytes, C::PrismEncoding::UTF_8, options, false, false, NO_CALLBACKS)[:error]
  end

  def test_number_that_changes_the_cache
    text = "\x82\xA0".b * 2000
    cache = C::HeadCache.allocate
    C.head_cache_init(cache, 100)
    assert_equal 3998, C.scheme_char_head_cached(C::SCHEME_SHIFT_JIS, text, 3999, cache)
    bytes = text.dup
    assert_raises(ArgumentError) { C.scheme_char_head_cached(C::SCHEME_SHIFT_JIS, bytes, changing(bytes, 3999), cache) }
    reset = Object.new
    reset.define_singleton_method(:to_int) do
      C.head_cache_init(cache, 0)
      3999
    end
    assert_equal 3998, C.scheme_char_head_cached(C::SCHEME_SHIFT_JIS, text, reset, cache)
    assert_equal 0, C.head_cache_t(cache)[:bits_cap]
    assert_raises(ArgumentError) { C.scheme_char_head_cached(C::SCHEME_SHIFT_JIS, 'abc', 3, cache) }
  end

  # ---- Caches of the heads

  def test_head_cache
    text = "\x82\xA0\x82\xA2".b
    cache = C::HeadCache.allocate
    assert_equal({ bits_cap: 0, filled_to: 0 }, C.head_cache_t(cache))
    assert_raises(ArgumentError) { C.scheme_char_head_cached(C::SCHEME_SHIFT_JIS, text, 3, cache) }
    assert_nil C.head_cache_init(cache, 1)
    assert_equal 2, C.scheme_char_head_cached(C::SCHEME_SHIFT_JIS, text, 3, cache)
    assert_equal({ bits_cap: 1, filled_to: 4 }, C.head_cache_t(cache))
    assert_raises(ArgumentError) { C.scheme_char_head_cached(C::SCHEME_EUC_JP, text, 3, cache) }
    assert_raises(ArgumentError) { C.scheme_char_head_cached(C::SCHEME_SHIFT_JIS, 'a', 1, cache) }
    assert_raises(ArgumentError) { C.scheme_char_head_cached(C::SCHEME_SHIFT_JIS, "\x82\xA0\x82\xA0".b, 3, cache) }
    assert_equal 2, C.scheme_char_head_cached(C::SCHEME_SHIFT_JIS, text.dup, 3, cache)
    changed = "\x82\xA0\x82\xA2".b
    other = C::HeadCache.allocate
    C.head_cache_init(other, 1)
    assert_equal 0, C.scheme_char_head_cached(C::SCHEME_SHIFT_JIS, changed, 1, other)
    changed.clear
    assert_raises(ArgumentError) { C.scheme_char_head_cached(C::SCHEME_SHIFT_JIS, changed, 0, other) }
    assert_equal 2, C.scheme_char_head_cached(C::SCHEME_SHIFT_JIS, text, 3, other)
    assert_raises(ArgumentError) { C.scheme_char_head_cached(C::SCHEME_SHIFT_JIS, text, 5, cache) }
    C.head_cache_init(cache, 0)
    assert_equal({ bits_cap: 0, filled_to: 0 }, C.head_cache_t(cache))
    assert_equal 0, C.scheme_char_head_cached(C::SCHEME_EUC_JP, 'a', 0, cache)
  end

  def test_head_cache_that_is_not_one
    cache = C::HeadCache.allocate
    assert_raises(ArgumentError) { C.head_cache_init(cache, -1) }
    assert_raises(TypeError) { C.head_cache_init(cache, nil) }
    [nil, 'cache', UTF_8, parse].each do |object|
      assert_raises(TypeError) { C.head_cache_init(object, 1) }
      assert_raises(TypeError) { C.head_cache_t(object) }
      assert_raises(TypeError) { C.scheme_char_head_cached(C::SCHEME_UTF_8, 'a', 0, object) }
    end
  end

  # ---- Encodings and charsets

  def test_mode_calls
    MODE_CALLS.each { |name, arguments| C.public_send(name, UTF_8, C::CHARSET_CONSISTENT, *arguments) }
  end

  def test_charset_mode_out_of_the_modes
    MODE_CALLS.each do |name, arguments|
      [-1, 2, 1 << 20].each do |mode|
        assert_raises(ArgumentError, "#{name} of #{mode}") { C.public_send(name, UTF_8, mode, *arguments) }
      end
      assert_raises(TypeError, name) { C.public_send(name, UTF_8, :compat, *arguments) }
    end
  end

  def test_encoding_that_is_not_one
    [nil, 'UTF-8', Encoding::UTF_8, Naraku::Encoding::UTF_8, C::PrismEncoding::UTF_8, parse].each do |object|
      MODE_CALLS.each do |name, arguments|
        assert_raises(TypeError, name) { C.public_send(name, object, C::CHARSET_COMPAT, *arguments) }
      end
      assert_raises(TypeError) { C.encoding_t(object) }
      assert_raises(TypeError) { C.encoding_case_map_bound(object, C::CASE_MAP_UPCASE, 1) }
      assert_raises(TypeError) { C.encoding_normalize_bound(object, C::NORMALIZATION_NFC, 1) }
      assert_raises(TypeError) { C.parse('a', object, OPTIONS) }
    end
    assert_raises(TypeError) { C::Encoding.allocate }
  end

  def test_properties
    assert_equal({ kind: C::PROP_NAME_CHAR, char_prop: 1, string_prop: 0 }, C.prop_name_lookup('Alpha'))
    assert_c_error(C::ERR_INVALID_CHAR_PROP_NAME) { C.prop_name_lookup('Foo') }
    assert_raises(TypeError) { C.prop_name_lookup(nil) }
    assert_raises(TypeError) { C.prop_name_lookup(1) }
    assert_equal C.prop_name_lookup('Lu'), C.encoding_prop_name_lookup(SHIFT_JIS, C::CHARSET_CONSISTENT, 'Lu')
    assert_c_error(C::ERR_UNSUPPORTED_CHAR_PROPERTY) { C.encoding_prop_name_lookup(SHIFT_JIS, C::CHARSET_COMPAT, 'Lu') }
    assert_c_error(C::ERR_INVALID_CHAR_PROP_NAME) { C.encoding_prop_name_lookup(UTF_8, C::CHARSET_COMPAT, 'Foo') }
    assert_raises(TypeError) { C.encoding_prop_name_lookup(UTF_8, C::CHARSET_COMPAT, nil) }
    assert_equal C::PROP_UNSUPPORTED, C.encoding_prop_kind(UTF_8, C::CHARSET_COMPAT, 0xFFFF_FFFF)
    refute C.encoding_has(UTF_8, C::CHARSET_COMPAT, 0x61, 0xFFFF_FFFF)
    assert_raises(RangeError) { C.encoding_has(UTF_8, C::CHARSET_COMPAT, 1 << 40, 0) }
  end

  def test_encoding_cache
    cache = C.encoding_cache_new
    assert_instance_of C::EncodingCache, cache
    hiragana = C.prop_name_lookup('Hiragana')[:char_prop]
    ranges = C.encoding_prop_ranges(UTF_8, C::CHARSET_COMPAT, hiragana, cache)
    assert_equal 0x3041..0x3096, ranges.first
    assert_predicate ranges, :frozen?
    assert(ranges.all? { it.frozen? && !it.exclude_end? })
    emoji = C.prop_name_lookup('RGI_Emoji')[:string_prop]
    strings = C.encoding_string_prop_strings(UTF_8, C::CHARSET_COMPAT, emoji, cache)
    refute_empty strings
    assert_predicate strings, :frozen?
    assert(strings.all?(&:frozen?))
    assert_c_error(C::ERR_UNSUPPORTED_CHAR_PROPERTY) { C.encoding_prop_ranges(UTF_8, C::CHARSET_COMPAT, 0xFFFF_FFFF, cache) }
    assert_c_error(C::ERR_UNSUPPORTED_CHAR_PROPERTY) { C.encoding_string_prop_strings(UTF_8, C::CHARSET_COMPAT, 0, cache) }
    assert_nil C.encoding_cache_free(cache)
    assert_equal 0x3041..0x3096, ranges.first
    assert_raises(ArgumentError) { C.encoding_cache_free(cache) }
    assert_raises(ArgumentError) { C.encoding_prop_ranges(UTF_8, C::CHARSET_COMPAT, hiragana, cache) }
    assert_raises(ArgumentError) { C.encoding_string_prop_strings(UTF_8, C::CHARSET_COMPAT, 0, cache) }
    assert_raises(ArgumentError) { C.encoding_fold_classes(UTF_8, C::CHARSET_COMPAT, CASE_FOLD, cache) }
    assert_raises(ArgumentError) { C.encoding_folded_from_others(UTF_8, C::CHARSET_COMPAT, CASE_FOLD, cache, 0x61) }
    assert_raises(TypeError) { C.encoding_cache_free(nil) }
    ['cache', UTF_8, C::HeadCache.allocate].each do |object|
      assert_raises(TypeError) { C.encoding_cache_free(object) }
      assert_raises(TypeError) { C.encoding_prop_ranges(UTF_8, C::CHARSET_COMPAT, hiragana, object) }
      assert_raises(TypeError) { C.encoding_string_prop_strings(UTF_8, C::CHARSET_COMPAT, 0, object) }
      assert_raises(TypeError) { C.encoding_fold_classes(UTF_8, C::CHARSET_COMPAT, CASE_FOLD, object) }
      assert_raises(TypeError) { C.encoding_folded_from_others(UTF_8, C::CHARSET_COMPAT, CASE_FOLD, object, 0x61) }
    end
    assert_raises(TypeError) { C::EncodingCache.allocate }
    assert_raises(TypeError) { C::EncodingCache.new }
  end

  def test_no_encoding_cache
    cache = NARAKU_ENCODING_CACHE
    kddi = C::Encoding::UTF8_KDDI
    hiragana = C.prop_name_lookup('Hiragana')[:char_prop]
    emoji = C.prop_name_lookup('RGI_Emoji_ZWJ_Sequence')[:string_prop]
    assert_equal C.encoding_prop_ranges(SHIFT_JIS, C::CHARSET_CONSISTENT, hiragana, cache),
                 C.encoding_prop_ranges(SHIFT_JIS, C::CHARSET_CONSISTENT, hiragana, nil)
    assert_equal C.encoding_string_prop_strings(kddi, C::CHARSET_CONSISTENT, emoji, cache),
                 C.encoding_string_prop_strings(kddi, C::CHARSET_CONSISTENT, emoji, nil)
    assert_equal C.encoding_fold_classes(SHIFT_JIS, C::CHARSET_CONSISTENT, CASE_FOLD, cache),
                 C.encoding_fold_classes(SHIFT_JIS, C::CHARSET_CONSISTENT, CASE_FOLD, nil)
    [0x3B9, 0x345, 0x2C65].each do |code|
      assert_equal C.encoding_folded_from_others(UTF_8, C::CHARSET_COMPAT, CASE_FOLD, cache, code),
                   C.encoding_folded_from_others(UTF_8, C::CHARSET_COMPAT, CASE_FOLD, nil, code), code.to_s(16)
    end
    error, pattern, program = C.pattern_new('\p{Hiragana}', SHIFT_JIS, PATTERN_OPTIONS, nil)
    assert_equal NO_ERROR, error
    assert_nil program
    error, program = C.program_new(pattern, C::Encoding::EUC_JP, nil)
    assert_equal NO_ERROR, error
    C.program_free(program)
    program = new_program('(a)', nil)
    match, matched = C.match(program, nil, nil, 'xa', all('xa'), false, true)
    assert_equal [true, spans(1, 2, 1, 2)], [matched, match[:captures]]
    iter = C.match_iter_init(program, nil, nil, 'xa', all('xa'), false)
    assert C.match_iter_next(iter).last
    refute C.match_iter_next(iter).last
    assert_equal [nil, true], C.match(program, nil, nil, 'xa', all('xa'), false, false)
    assert C.match_backward(program, nil, nil, 'xa', all('xa'), false, true).last
    assert C.match(program, nil, nil, 'xa', span(1, 1), false, true).last
  end

  def test_char_name
    char_name = C.encoding_char_name_lookup(UTF_8, C::CHARSET_COMPAT, 'LATIN SMALL LETTER A')
    assert_equal({ kind: C::CHAR_NAME_CHAR, codes: [0x61] }, char_name)
    char_name = C.encoding_char_name_lookup(UTF_8, C::CHARSET_COMPAT, 'KEYCAP DIGIT ONE')
    assert_equal({ kind: C::CHAR_NAME_SEQUENCE, codes: [0x31, 0xFE0F, 0x20E3] }, char_name)
    assert_c_error(C::ERR_INVALID_CHAR_NAME) { C.encoding_char_name_lookup(UTF_8, C::CHARSET_COMPAT, 'NO SUCH NAME') }
    assert_equal({ kind: C::CHAR_NAME_CHAR, codes: [0x3042] }, C.char_name_lookup('HIRAGANA LETTER A'))
    assert_c_error(C::ERR_INVALID_CHAR_NAME) { C.char_name_lookup('NO SUCH NAME') }
    assert_raises(TypeError) { C.char_name_lookup(nil) }
  end

  def test_case_fold_that_is_not_one
    assert C.case_fold_valid(CASE_FOLD)
    cache = C.encoding_cache_new
    [{ kind: 2, locale: 0 }, { kind: 0, locale: 4 }, { kind: -1, locale: -1 }].each do |case_fold|
      refute C.case_fold_valid(case_fold)
      assert_empty C.encoding_fold(UTF_8, C::CHARSET_COMPAT, case_fold, 0x41)
      assert_empty C.encoding_unfold(UTF_8, C::CHARSET_COMPAT, case_fold, [0x61])
      assert_empty C.encoding_unfold_prefixes(UTF_8, C::CHARSET_COMPAT, case_fold, [0x61])
      assert_c_error(C::ERR_INVALID_CASE_FOLD) { C.parse('a', UTF_8, OPTIONS.merge(case_fold:)) }
      assert_c_error(C::ERR_INVALID_CASE_FOLD) { C.encoding_fold_classes(UTF_8, C::CHARSET_COMPAT, case_fold, cache) }
      assert_c_error(C::ERR_INVALID_CASE_FOLD) do
        C.encoding_folded_from_others(UTF_8, C::CHARSET_COMPAT, case_fold, cache, 0x61)
      end
    end
    [nil, [0, 0], {}, { kind: 0 }, { kind: 0, locale: 0, more: 0 }, { kind: 0, local: 0 }].each do |case_fold|
      error = case_fold.is_a?(Hash) ? ArgumentError : TypeError
      assert_raises(error, case_fold.inspect) { C.case_fold_valid(case_fold) }
      assert_raises(error, case_fold.inspect) { C.encoding_fold(UTF_8, C::CHARSET_COMPAT, case_fold, 0x41) }
      assert_raises(error, case_fold.inspect) { C.encoding_fold_classes(UTF_8, C::CHARSET_COMPAT, case_fold, cache) }
      assert_raises(error, case_fold.inspect) do
        C.encoding_folded_from_others(UTF_8, C::CHARSET_COMPAT, case_fold, cache, 0x61)
      end
    end
    assert_raises(TypeError) { C.case_fold_valid({ kind: :full, locale: :none }) }
  end

  def test_unfold
    prefixes = C.encoding_unfold_prefixes(UTF_8, C::CHARSET_COMPAT, CASE_FOLD, [0x73, 0x73])
    assert_equal 5, prefixes.size
    assert_includes prefixes, { folded_len: 2, code: 0xDF }
    exact = C.encoding_unfold(UTF_8, C::CHARSET_COMPAT, CASE_FOLD, [0x73, 0x73])
    assert_equal(prefixes.select { it[:folded_len] == 2 }.map { it[:code] }, exact)
    %i[encoding_unfold encoding_unfold_prefixes].each do |name|
      [[], [0x61] * (C::MAX_FOLD_LEN + 1)].each do |codes|
        assert_raises(ArgumentError) { C.public_send(name, UTF_8, C::CHARSET_COMPAT, CASE_FOLD, codes) }
      end
      assert_raises(TypeError) { C.public_send(name, UTF_8, C::CHARSET_COMPAT, CASE_FOLD, 0x61) }
      assert_raises(TypeError) { C.public_send(name, UTF_8, C::CHARSET_COMPAT, CASE_FOLD, ['a']) }
    end
  end

  def folded_codes(classes)
    codes = []
    until classes.empty?
      folded = classes.shift(classes.shift)
      classes.shift(classes.shift)
      codes.concat(folded)
    end
    codes.uniq
  end

  def test_fold_classes
    cache = C.encoding_cache_new
    ascii = C.encoding_fold_classes(C::Encoding::US_ASCII, C::CHARSET_COMPAT, CASE_FOLD, cache)
    assert_equal 26 * 4, ascii.size
    assert_equal [1, 0x61, 1, 0x41, 1, 0x62], ascii.first(6)
    case_folds = [CASE_FOLD, { kind: C::CASE_FOLD_SIMPLE, locale: C::CASE_FOLD_LOCALE_TURKIC },
                  { kind: C::CASE_FOLD_FULL, locale: C::CASE_FOLD_LOCALE_ASCII }]
    [UTF_8, C::Encoding::UTF_16LE, C::Encoding::US_ASCII, C::Encoding::SHIFT_JIS].each do |encoding|
      [C::CHARSET_COMPAT, C::CHARSET_CONSISTENT].each do |mode|
        case_folds.each do |case_fold|
          classes = C.encoding_fold_classes(encoding, mode, case_fold, cache)
          folded = folded_codes(classes.dup)
          [0x41, 0x61, 0x69, 0x73, 0xDF, 0x130, 0x131, 0x3B9, 0x3C3, 0x3C2].each do |code|
            assert_equal folded.include?(code), C.encoding_folded_from_others(encoding, mode, case_fold, cache, code),
                         "#{encoding.inspect} #{mode} #{case_fold} #{code.to_s(16)}"
          end
        end
      end
    end
    classes = C.encoding_fold_classes(UTF_8, C::CHARSET_COMPAT, CASE_FOLD, cache)
    assert_equal [1, 0x61, 1, 0x41], classes.first(4)
    assert_predicate classes, :frozen?
    assert_raises(FrozenError) { classes << 0 }
    assert C.encoding_folded_from_others(UTF_8, C::CHARSET_COMPAT, CASE_FOLD, cache, 0x61)
    refute C.encoding_folded_from_others(UTF_8, C::CHARSET_COMPAT, CASE_FOLD, cache, 0x41)
    refute C.encoding_folded_from_others(UTF_8, C::CHARSET_COMPAT, CASE_FOLD, cache, 0xFFFF_FFFF)
    assert_raises(RangeError) { C.encoding_folded_from_others(UTF_8, C::CHARSET_COMPAT, CASE_FOLD, cache, 1 << 40) }
    [nil, 'a', :a].each do |code|
      assert_raises(TypeError, code.inspect) { C.encoding_folded_from_others(UTF_8, C::CHARSET_COMPAT, CASE_FOLD, cache, code) }
    end
    assert_nil C.encoding_cache_free(cache)
    assert_equal [1, 0x61, 1, 0x41], classes.first(4)
  end

  def test_case_map
    bound = C.encoding_case_map_bound(UTF_8, C::CASE_MAP_UPCASE, 7)
    result, state, dst = C.encoding_case_map(UTF_8, C::CHARSET_COMPAT, C::CASE_MAP_UPCASE, C::CASE_MAP_LOCALE_NONE,
                                             C::CASE_MAP_STATE_INIT, "stra\u00DFe", bound)
    assert_equal({ read: 7, written: 7, error: C::SUCCESS, no_room: false, modified: true }, result)
    assert_equal %i[bits], state.keys
    assert_equal 'STRASSE'.b, dst
    assert_equal Encoding::ASCII_8BIT, dst.encoding
    assert_equal [result, nil, dst], C.encoding_case_map(UTF_8, C::CHARSET_COMPAT, C::CASE_MAP_UPCASE, C::CASE_MAP_LOCALE_NONE, nil, "stra\u00DFe", bound)
    result, = C.encoding_case_map(UTF_8, C::CHARSET_COMPAT, C::CASE_MAP_UPCASE, C::CASE_MAP_LOCALE_NONE, nil, "\u00DF", 1)
    assert_equal({ read: 0, written: 0, error: C::SUCCESS, no_room: true, modified: false }, result)
    assert_equal [0x53, 0x53], C.encoding_case_map_code(UTF_8, C::CHARSET_COMPAT, C::CASE_MAP_UPCASE, C::CASE_MAP_LOCALE_NONE, 0xDF)
  end

  def test_case_map_arguments_out_of_range
    call = lambda do |op: C::CASE_MAP_UPCASE, locale: C::CASE_MAP_LOCALE_NONE, state: nil, src: 'a', cap: 8|
      C.encoding_case_map(UTF_8, C::CHARSET_COMPAT, op, locale, state, src, cap)
    end
    [-1, C::CASE_MAP_FOLD + 1, 1 << 20].each do |op|
      assert_raises(ArgumentError, op.to_s) { call.call(op:) }
      assert_raises(ArgumentError, op.to_s) { C.encoding_case_map_bound(UTF_8, op, 1) }
      assert_raises(ArgumentError, op.to_s) { C.encoding_case_map_code(UTF_8, C::CHARSET_COMPAT, op, C::CASE_MAP_LOCALE_NONE, 0x61) }
    end
    [-1, C::CASE_MAP_LOCALE_ASCII + 1].each do |locale|
      assert_equal C::ERR_INVALID_CASE_MAP_LOCALE, call.call(locale:).first[:error]
      assert_empty C.encoding_case_map_code(UTF_8, C::CHARSET_COMPAT, C::CASE_MAP_UPCASE, locale, 0x61)
    end
    [-1, (1 << 63) - 1, 1 << 63].each { |cap| assert_raises(ArgumentError, cap.to_s) { call.call(cap:) } }
    assert_raises(TypeError) { call.call(cap: nil) }
    assert_raises(TypeError) { call.call(src: nil) }
    assert_raises(TypeError) { call.call(state: 0) }
    assert_raises(ArgumentError) { call.call(state: {}) }
    assert_raises(ArgumentError) { call.call(state: { bits: 0, more: 0 }) }
    assert_raises(TypeError) { call.call(state: { bits: nil }) }
    assert_equal 'A'.b, call.call(state: { bits: 0xFFFF_FFFF }).last
    assert_equal 0, C.encoding_case_map_bound(UTF_8, C::CASE_MAP_UPCASE, 0)
    assert_kind_of Integer, C.encoding_case_map_bound(UTF_8, C::CASE_MAP_UPCASE, (1 << 64) - 1)
  end

  def test_normalize
    e_acute = "\u00E9"
    bound = C.encoding_normalize_bound(UTF_8, C::NORMALIZATION_NFD, e_acute.bytesize)
    result, dst = C.encoding_normalize(UTF_8, C::CHARSET_COMPAT, C::NORMALIZATION_NFD, e_acute, bound)
    assert_equal({ read: 2, written: 3, error: C::SUCCESS, no_room: false, modified: true }, result)
    assert_equal "e\u0301".b, dst
    refute C.encoding_is_normalized(UTF_8, C::CHARSET_COMPAT, C::NORMALIZATION_NFD, e_acute)
    assert_equal 1, C.encoding_normalized_span(UTF_8, C::CHARSET_COMPAT, C::NORMALIZATION_NFD, "a#{e_acute}")
    assert_c_error(C::ERR_UNSUPPORTED_ENCODING) { C.encoding_is_normalized(SHIFT_JIS, C::CHARSET_COMPAT, C::NORMALIZATION_NFC, 'a') }
    assert_c_error(C::ERR_INVALID_BYTE_SEQUENCE) { C.encoding_normalized_span(UTF_8, C::CHARSET_COMPAT, C::NORMALIZATION_NFC, "\xFF".b) }
    [-1, C::NORMALIZATION_NFKD + 1].each do |form|
      assert_equal C::ERR_INVALID_NORMALIZATION_FORM, C.encoding_normalize(UTF_8, C::CHARSET_COMPAT, form, e_acute, 8).first[:error]
      assert_c_error(C::ERR_INVALID_NORMALIZATION_FORM) { C.encoding_is_normalized(UTF_8, C::CHARSET_COMPAT, form, e_acute) }
      assert_c_error(C::ERR_INVALID_NORMALIZATION_FORM) { C.encoding_normalized_span(UTF_8, C::CHARSET_COMPAT, form, e_acute) }
      assert_kind_of Integer, C.encoding_normalize_bound(UTF_8, form, 2)
    end
    [-1, (1 << 63) - 1].each do |cap|
      assert_raises(ArgumentError, cap.to_s) { C.encoding_normalize(UTF_8, C::CHARSET_COMPAT, C::NORMALIZATION_NFD, e_acute, cap) }
    end
    assert_raises(TypeError) { C.encoding_normalize(UTF_8, C::CHARSET_COMPAT, C::NORMALIZATION_NFD, e_acute, nil) }
    assert_raises(TypeError) { C.encoding_normalize(UTF_8, C::CHARSET_COMPAT, :nfd, e_acute, 8) }
  end

  def test_normalize_errors
    result, dst = C.encoding_normalize(UTF_8, C::CHARSET_COMPAT, C::NORMALIZATION_NFC, "a\xFFb".b, 8)
    assert_equal({ read: 1, written: 1, error: C::ERR_INVALID_BYTE_SEQUENCE, no_room: false, modified: false }, result)
    assert_equal 'a'.b, dst
    result, dst = C.encoding_normalize(SHIFT_JIS, C::CHARSET_COMPAT, C::NORMALIZATION_NFC, 'a', 8)
    assert_equal({ read: 0, written: 0, error: C::ERR_UNSUPPORTED_ENCODING, no_room: false, modified: false }, result)
    assert_equal ''.b, dst
  end

  def test_case_map_errors
    result, state, dst = C.encoding_case_map(UTF_8, C::CHARSET_COMPAT, C::CASE_MAP_UPCASE, C::CASE_MAP_LOCALE_NONE,
                                             C::CASE_MAP_STATE_INIT, "a\xFFb".b, 8)
    assert_equal({ read: 1, written: 1, error: C::ERR_INVALID_BYTE_SEQUENCE, no_room: false, modified: true }, result)
    assert_equal %i[bits], state.keys
    assert_equal 'A'.b, dst
  end

  def test_grapheme
    text = "e\u0301a"
    assert_equal [3, { value: 0 }], C.encoding_grapheme_next(UTF_8, C::CHARSET_COMPAT, C::GRAPHEME_STATE_INIT, text)
    assert_equal [3, nil], C.encoding_grapheme_next(UTF_8, C::CHARSET_COMPAT, nil, text)
    assert_equal [0, { value: 0 }], C.encoding_grapheme_next(UTF_8, C::CHARSET_COMPAT, C::GRAPHEME_STATE_INIT, '')
    assert_equal 3, C.encoding_grapheme_next(UTF_8, C::CHARSET_COMPAT, { value: 0xFFFF_FFFF }, text).first
    assert_raises(ArgumentError) { C.encoding_grapheme_next(UTF_8, C::CHARSET_COMPAT, {}, text) }
    assert_raises(TypeError) { C.encoding_grapheme_next(UTF_8, C::CHARSET_COMPAT, 0, text) }
    [0, {}, C::HeadCache.allocate].each do |cache|
      assert_raises(TypeError) { C.encoding_grapheme_is_boundary(UTF_8, C::CHARSET_COMPAT, text, 0, cache) }
      assert_raises(TypeError) { C.encoding_grapheme_next_boundary(UTF_8, C::CHARSET_COMPAT, text, 0, cache) }
      assert_raises(TypeError) { C.encoding_grapheme_prev_boundary(UTF_8, C::CHARSET_COMPAT, text, 0, cache) }
    end
  end

  # ---- Caches of the boundaries of the grapheme clusters

  GRAPHEME_TEXT = "e\u0301\u{1F1EF}\u{1F1F5}a\r\n".b * 20
  SIZE_MAX = [-1].pack('j').unpack1('J')

  def grapheme_answers(cache, order: :forward, mode: C::CHARSET_COMPAT)
    positions = (0..GRAPHEME_TEXT.bytesize).to_a
    positions.reverse! if order == :backward
    positions.map do |pos|
      %i[encoding_grapheme_is_boundary encoding_grapheme_next_boundary encoding_grapheme_prev_boundary].map do |name|
        C.public_send(name, UTF_8, mode, GRAPHEME_TEXT, pos, cache)
      end
    end
  end

  def grapheme_cache(words)
    cache = C::GraphemeCache.allocate
    C.grapheme_cache_init(cache, words)
    cache
  end

  def test_grapheme_cache_answers
    %i[forward backward].each do |order|
      expected = grapheme_answers(nil, order:)
      [0, 1, 4].each do |words|
        assert_equal expected, grapheme_answers(grapheme_cache(words), order:), "#{words} words #{order}"
      end
    end
    assert_equal grapheme_answers(nil, mode: C::CHARSET_CONSISTENT), grapheme_answers(grapheme_cache(1), mode: C::CHARSET_CONSISTENT)
    cache = grapheme_cache(1)
    assert_equal GRAPHEME_TEXT.bytesize, C.encoding_grapheme_next_boundary(UTF_8, C::CHARSET_COMPAT, GRAPHEME_TEXT, 1 << 62, cache)
  end

  def test_grapheme_cache
    text = "e\u0301a".b
    cache = C::GraphemeCache.allocate
    assert_equal({ bits_cap: 0, origin: SIZE_MAX, scanned_to: 0, state: { value: 0 } }, C.grapheme_cache_t(cache))
    assert_raises(ArgumentError) { C.encoding_grapheme_is_boundary(UTF_8, C::CHARSET_COMPAT, text, 1, cache) }
    assert_nil C.grapheme_cache_init(cache, 1)
    assert_equal({ bits_cap: 1, origin: SIZE_MAX, scanned_to: 0, state: { value: 0 } }, C.grapheme_cache_t(cache))
    refute C.encoding_grapheme_is_boundary(UTF_8, C::CHARSET_COMPAT, text, 1, cache)
    assert_equal 0, C.grapheme_cache_t(cache)[:origin]
    assert_raises(ArgumentError) { C.encoding_grapheme_is_boundary(C::Encoding::WTF_8, C::CHARSET_COMPAT, text, 1, cache) }
    assert_raises(ArgumentError) { C.encoding_grapheme_next_boundary(UTF_8, C::CHARSET_CONSISTENT, text, 1, cache) }
    assert_raises(ArgumentError) { C.encoding_grapheme_prev_boundary(UTF_8, C::CHARSET_COMPAT, 'e', 1, cache) }
    assert_raises(ArgumentError) { C.encoding_grapheme_prev_boundary(UTF_8, C::CHARSET_COMPAT, "e\u0301b".b, 1, cache) }
    assert_equal 3, C.encoding_grapheme_next_boundary(UTF_8, C::CHARSET_COMPAT, text.dup, 1, cache)
    changed = "e\u0301a".b
    other = grapheme_cache(1)
    assert_equal 3, C.encoding_grapheme_next_boundary(UTF_8, C::CHARSET_COMPAT, changed, 0, other)
    changed.replace("e\u0301\u0301a".b)
    assert_raises(ArgumentError) { C.encoding_grapheme_next_boundary(UTF_8, C::CHARSET_COMPAT, changed, 0, other) }
    assert_equal 3, C.encoding_grapheme_prev_boundary(UTF_8, C::CHARSET_COMPAT, text, 4, other)
    C.grapheme_cache_init(cache, 0)
    assert_equal({ bits_cap: 0, origin: SIZE_MAX, scanned_to: 0, state: { value: 0 } }, C.grapheme_cache_t(cache))
    assert C.encoding_grapheme_is_boundary(C::Encoding::US_ASCII, C::CHARSET_CONSISTENT, 'ab', 1, cache)
  end

  def test_grapheme_cache_after_an_error
    cache = grapheme_cache(1)
    assert_raises(ArgumentError) { C.encoding_grapheme_is_boundary(C::Encoding::WTF_8, C::CHARSET_CONSISTENT, 'a', 2, cache) }
    assert_raises(ArgumentError) { C.encoding_grapheme_prev_boundary(UTF_8, C::CHARSET_COMPAT, GRAPHEME_TEXT, -1, cache) }
    assert_equal grapheme_answers(nil), grapheme_answers(cache)
  end

  def test_number_that_changes_the_grapheme_cache
    cache = grapheme_cache(1)
    assert_equal 3, C.encoding_grapheme_next_boundary(UTF_8, C::CHARSET_COMPAT, GRAPHEME_TEXT, 0, cache)
    bytes = GRAPHEME_TEXT.dup
    assert_raises(ArgumentError) { C.encoding_grapheme_next_boundary(UTF_8, C::CHARSET_COMPAT, bytes, changing(bytes, 0), cache) }
    reset = Object.new
    reset.define_singleton_method(:to_int) do
      C.grapheme_cache_init(cache, 0)
      1
    end
    assert_equal 3, C.encoding_grapheme_next_boundary(UTF_8, C::CHARSET_COMPAT, "e\u0301a".b, reset, cache)
    assert_equal 0, C.grapheme_cache_t(cache)[:bits_cap]
    assert_raises(ArgumentError) { C.encoding_grapheme_next_boundary(UTF_8, C::CHARSET_COMPAT, GRAPHEME_TEXT, 1, cache) }
  end

  def test_grapheme_cache_that_is_not_one
    cache = C::GraphemeCache.allocate
    assert_raises(ArgumentError) { C.grapheme_cache_init(cache, -1) }
    assert_raises(TypeError) { C.grapheme_cache_init(cache, nil) }
    ['cache', UTF_8, parse, C::HeadCache.allocate].each do |object|
      assert_raises(TypeError) { C.grapheme_cache_init(object, 1) }
      assert_raises(TypeError) { C.grapheme_cache_t(object) }
      %i[encoding_grapheme_is_boundary encoding_grapheme_next_boundary encoding_grapheme_prev_boundary].each do |name|
        assert_raises(TypeError, name) { C.public_send(name, UTF_8, C::CHARSET_COMPAT, 'a', 0, object) }
      end
    end
    assert_raises(TypeError) { C.scheme_char_head_cached(C::SCHEME_UTF_8, 'a', 0, cache) }
    assert_raises(TypeError) { C.head_cache_t(cache) }
  end

  # ---- Errors

  def test_errors
    assert_equal C::ERROR_CATEGORY_SUCCESS, C.error_category(C::SUCCESS)
    assert_equal C::ERROR_CATEGORY_PATTERN, C.error_category(C::ERR_INVALID_GROUP_NAME)
    assert_nil C.error_message(C::SUCCESS)
    assert_equal 'invalid group name', C.error_message(C::ERR_INVALID_GROUP_NAME)
    assert_equal 'unknown escape sequence', C.warning_message(C::WARN_UNKNOWN_ESCAPE)
    [-1, 99_999].each do |code|
      assert_kind_of Integer, C.error_category(code)
      assert_equal 'BUG: unknown error', C.error_message(code)
      assert_equal 'BUG: unknown warning', C.warning_message(code)
    end
    %i[error_category error_message warning_message].each do |name|
      assert_raises(TypeError, name) { C.public_send(name, nil) }
      assert_raises(TypeError, name) { C.public_send(name, :invalid_group_name) }
      assert_raises(RangeError, name) { C.public_send(name, 1 << 70) }
    end
  end

  def test_error_class
    assert_equal StandardError, C::Error.superclass
    error = assert_raises(C::Error) { C.prop_name_lookup('Foo') }
    assert_equal C::ERR_INVALID_CHAR_PROP_NAME, error.code
    assert_equal 'invalid character property name', error.message
    assert_nil C::Error.new('an error').code
  end

  # ---- The parser

  def test_parse
    error, result = C.parse('(*max_parse_depth=10)(?<a>x)\k<a>\q', UTF_8, OPTIONS)
    assert_equal({ error: C::SUCCESS, offset: 0, length: 0 }, error)
    assert_instance_of C::ParseResult, result
    node = C.parse_result_root(result)
    assert_instance_of C::Node, node
    assert_equal [{ warning: C::WARN_UNKNOWN_ESCAPE, offset: 33, length: 2 }], C.parse_result_warnings(result)
    settings = C.parse_result_execution_settings(result)
    assert_equal C::EXECUTION_SETTING_MAX_PARSE_DEPTH, settings[:specified]
    assert_equal 10, settings[:pattern_limits][:max_parse_depth]
    assert_equal 10, C.parse_result_limits(result)[:max_parse_depth]
    assert_equal 1, C.parse_result_num_capture_groups(result)
    assert C.parse_result_has_named_captures(result)
    assert_equal [{ name: 'a', name_offset: 24, name_length: 1, capture_nums: [1] }], C.parse_result_capture_entries(result)
    tree = C.node_t(node)
    assert_equal C::NODE_TYPE_CONCAT, tree[:type]
    assert_equal([C::NODE_TYPE_CAPTURE, C::NODE_TYPE_BACK_REF, C::NODE_TYPE_LITERAL], tree[:children].map { it[:type] })
    assert_equal [1], tree[:children][1][:resolved_capture_nums]
    assert_equal CASE_FOLD, tree[:children][1][:case_fold]
    assert_nil C.parse_result_free(result)
  end

  def test_parse_without_names
    result = parse('(a)(b)')
    refute C.parse_result_has_named_captures(result)
    assert_equal([[nil, [1]], [nil, [2]]], C.parse_result_capture_entries(result).map { [it[:name], it[:capture_nums]] })
  end

  def test_parse_result_after_its_free
    result = parse('(a)')
    node = C.parse_result_root(result)
    C.parse_result_free(result)
    %i[parse_result_root parse_result_warnings parse_result_execution_settings parse_result_limits parse_result_num_capture_groups
       parse_result_has_named_captures parse_result_capture_entries parse_result_free].each do |name|
      assert_raises(ArgumentError, name) { C.public_send(name, result) }
    end
    assert_raises(ArgumentError) { C.node_t(node) }
  end

  def test_parse_error
    error, result = C.parse('\qa(', UTF_8, OPTIONS)
    assert_equal C::ERROR_CATEGORY_PATTERN, C.error_category(error[:error])
    assert_equal 3, error[:offset]
    assert_c_error(C::ERR_INVALID_PARSE_RESULT) { C.parse_result_root(result) }
    assert_equal([C::WARN_UNKNOWN_ESCAPE], C.parse_result_warnings(result).map { it[:warning] })
    assert_empty C.parse_result_capture_entries(result)
    assert_c_error(C::ERR_INVALID_CASE_FOLD) { C.parse('a', UTF_8, OPTIONS.merge(case_fold: { kind: 9, locale: 0 })) }
  end

  def test_parse_arguments_that_are_not_ones
    [nil, 'result', UTF_8, C::HeadCache.allocate].each do |object|
      %i[parse_result_root parse_result_warnings parse_result_execution_settings parse_result_limits parse_result_num_capture_groups
         parse_result_has_named_captures parse_result_capture_entries parse_result_free].each do |name|
        assert_raises(TypeError, name) { C.public_send(name, object) }
      end
      assert_raises(TypeError) { C.node_t(object) }
    end
    assert_raises(TypeError) { C.parse(nil, UTF_8, OPTIONS) }
    assert_raises(TypeError) { C::ParseResult.allocate }
    assert_raises(TypeError) { C::Node.allocate }
    [nil, [], OPTIONS.to_a].each { |options| assert_raises(TypeError) { C.parse('a', UTF_8, options) } }
    [
      {}, OPTIONS.except(:stack_base), OPTIONS.merge(more: 1), OPTIONS.except(:class_sets).merge(class_set: true),
      OPTIONS.merge(limits: {}), OPTIONS.merge(limits: OPTIONS[:limits].except(:max_nfa_size)), OPTIONS.merge(case_fold: {})
    ].each do |options|
      assert_raises(ArgumentError, options.inspect) { C.parse('a', UTF_8, options) }
    end
    [
      OPTIONS.merge(limits: nil), OPTIONS.merge(case_fold: [0, 0]), OPTIONS.merge(stack_base: nil),
      OPTIONS.merge(limits: OPTIONS[:limits].merge(max_parse_depth: nil))
    ].each do |options|
      assert_raises(TypeError, options.inspect) { C.parse('a', UTF_8, options) }
    end
    assert_raises(RangeError) { C.parse('a', UTF_8, OPTIONS.merge(limits: OPTIONS[:limits].merge(max_parse_depth: 1 << 40))) }
    parse('a', options: OPTIONS.merge(ignore_case: 1, class_sets: nil))
  end

  def test_parse_under_gc_stress
    result = parse('(?<a>[a-z\d])\k<a>|(?(<a>)b|c)')
    node = C.parse_result_root(result)
    GC.stress = true
    tree = C.node_t(node)
    entries = C.parse_result_capture_entries(result)
    GC.stress = false
    assert_equal C::NODE_TYPE_ALT, tree[:type]
    assert_equal 'a', entries.first[:name]
  ensure
    GC.stress = false
  end

  def test_node_keeps_its_parse_result
    nodes = Array.new(20) { C.parse_result_root(parse('(a)\1')) }
    GC.start
    assert_equal [C::NODE_TYPE_CONCAT], nodes.map { C.node_t(it)[:type] }.uniq
  end

  # ---- The engine

  PATTERN_OPTIONS = {
    parser_options: OPTIONS,
    match_limits: {
      max_match_stack_size: C::DEFAULT_MAX_MATCH_STACK_SIZE, max_memo_table_size: C::DEFAULT_MAX_MEMO_TABLE_SIZE,
      match_timeout_ns: C::DEFAULT_MATCH_TIMEOUT_NS
    }.freeze,
    match_options: {
      memo_table: C::DEFAULT_MEMO_TABLE_STRATEGY, upgrade_len: C::DEFAULT_UPGRADE_LEN,
      upgrade_ticks: C::DEFAULT_UPGRADE_TICKS
    }.freeze,
    no_backtrack: false,
    must_be_memoizable: false,
    fixed_encoding: false,
    no_encoding: false,
  }.freeze

  NO_ERROR = { error: C::SUCCESS, offset: 0, length: 0 }.freeze

  def new_pattern(source, cache, enc = UTF_8, **options)
    error, pattern, program = C.pattern_new(source, enc, PATTERN_OPTIONS.merge(options), cache)
    assert_equal NO_ERROR, error
    C.program_free(program) if program
    pattern
  end

  def new_program(source, cache, **)
    error, program = C.program_new(new_pattern(source, cache, **), UTF_8, cache)
    assert_equal NO_ERROR, error
    program
  end

  def test_pattern
    error, pattern, first = C.pattern_new('(*timeout=2)(a)\q', UTF_8, PATTERN_OPTIONS, C.encoding_cache_new)
    assert_equal NO_ERROR, error
    assert_instance_of C::Pattern, pattern
    assert_equal 1, C.program_num_captures(first)
    assert_equal 1, C.pattern_num_captures(pattern)
    assert_equal [{ warning: C::WARN_UNKNOWN_ESCAPE, offset: 15, length: 2 }], C.pattern_warnings(pattern)
    settings = C.pattern_execution_settings(pattern)
    assert_equal C::EXECUTION_SETTING_MATCH_TIMEOUT_NS, settings[:specified]
    assert_equal 2_000_000_000, settings[:match_limits][:match_timeout_ns]
    cache = C.encoding_cache_new
    [UTF_8, SHIFT_JIS].each do |encoding|
      error, program = C.program_new(pattern, encoding, cache)
      assert_equal NO_ERROR, error
      assert_instance_of C::Program, program
      assert_equal 1, C.program_num_captures(program)
      assert_operator C.program_size(program), :>, 0
      assert_operator ObjectSpace.memsize_of(program), :>=, C.program_size(program)
      assert_nil C.program_free(program)
      assert_raises(ArgumentError) { C.program_num_captures(program) }
    end
    assert_nil C.pattern_free(pattern)
    assert_raises(ArgumentError) { C.program_new(pattern, UTF_8, cache) }
  end

  DUPLICATE_ITEMS = {
    '[aaa]' => [[2, 1], [3, 1]],
    '[aa][bb]' => [[2, 1], [6, 1]],
    '[a-cb-d]' => [[4, 3]],
    '[a-ca]' => [[4, 1]],
    '[ba-c]' => [[2, 3]],
    '[a-db-c]' => [[4, 3]],
    '[a-bb-c]' => [[4, 3]],
    '[a-bc-d]' => [],
    '[a\x61]' => [[2, 4]],
    '[\wa]' => [[3, 1]],
    '[a\w]' => [[2, 2]],
    '[\w\W]' => [],
    '[\d\d]' => [[3, 2]],
    '[0-9\d]' => [[4, 2]],
    '[\d0-9]' => [[3, 3]],
    '[[:alpha:][:alnum:]]' => [[10, 9]],
    '[\p{Alpha}a]' => [[10, 1]],
    '[\P{Alpha}0]' => [[10, 1]],
    '[^aa]' => [[3, 1]],
    '[a[a]]' => [[2, 3]],
    '[[a]a]' => [[4, 1]],
    '[[a][a]]' => [[4, 3]],
    '[[aa]]' => [[3, 1]],
    '[[^a]a]' => [],
    '[a-c[b]]' => [[4, 3]],
    '[a-z&&a]' => [],
    '[aa&&b]' => [[2, 1]],
    '[b&&aa]' => [[5, 1]],
    '(*class_sets)[a--a]' => [],
    '(*class_sets)[aa--b]' => [[15, 1]],
    '(*string_escapes)[\u{61 62}\u{61 62}]' => [],
    '(*string_escapes)[a\q{a}]' => [[19, 5]],
    '(?i)[aA]' => [],
    '(?i)[aa]' => [[6, 1]],
    '[い-えあ-う]' => [[8, 7]],
    '[あう-おい-え]' => [[11, 7]],
    '[[あ][あ]]' => [[6, 5]],
    '[a]' => [],
  }.freeze

  def duplicate_items(pattern)
    C.pattern_warnings(pattern).filter_map { [it[:offset], it[:length]] if it[:warning] == C::WARN_DUPLICATE_RANGE_IN_CHAR_CLASS }
  end

  def test_pattern_warnings_of_duplicate_items
    cache = C.encoding_cache_new
    DUPLICATE_ITEMS.each do |source, expected|
      assert_equal expected, duplicate_items(new_pattern(source, cache)), source
    end
    assert_equal [[3, 2]], duplicate_items(new_pattern('[\d\d]', cache, C::Encoding::EUC_JP, fixed_encoding: true))
    assert_equal [[5, 4]], duplicate_items(new_pattern('[\xff\xff]', cache, C::Encoding::ASCII_8BIT, fixed_encoding: true))
  end

  def test_pattern_warnings_of_duplicate_items_in_the_encoding_of_the_pattern
    cache = C.encoding_cache_new
    assert_equal [], duplicate_items(new_pattern('[\p{Alpha}[:^ascii:]]', cache))
    assert_equal [[10, 10]], duplicate_items(new_pattern('[\p{Alpha}[:^ascii:]]', cache, UTF_8, fixed_encoding: true))
  end

  NEGATED_CLASSES = {
    '(*string_escapes)[^\u{61 62}]' => [[17, 12]],
    '(*string_escapes)[a[^\u{61 62}]]' => [[19, 12]],
    '(*string_escapes)[^\q{ab|c}]' => [[17, 11]],
    '(*string_escapes)[^\q{}]' => [[17, 7]],
    '(*string_escapes)(?i)[^\q{ss}]' => [[21, 9]],
    '(*string_escapes)[^\q{ab|c}&&c]' => [],
    '(*string_escapes)[^\q{a|b}]' => [],
    '(*string_escapes)[^\u{61}]' => [],
    '[^\u{61 62}]' => [],
  }.freeze

  def negated_classes(pattern)
    C.pattern_warnings(pattern).filter_map { [it[:offset], it[:length]] if it[:warning] == C::WARN_NEGATED_CLASS_IGNORES_STRINGS }
  end

  def test_pattern_warnings_of_negated_classes
    cache = C.encoding_cache_new
    NEGATED_CLASSES.each do |source, expected|
      assert_equal expected, negated_classes(new_pattern(source, cache)), source
    end
    pattern = new_pattern('(*string_escapes)[^\q{ab}a][aa]', cache)
    assert_equal [{ warning: C::WARN_NEGATED_CLASS_IGNORES_STRINGS, offset: 17, length: 10 },
                  { warning: C::WARN_DUPLICATE_RANGE_IN_CHAR_CLASS, offset: 29, length: 1 }], C.pattern_warnings(pattern)
  end

  def test_pattern_warnings_of_duplicate_items_after_those_of_the_parser
    pattern = new_pattern('\q[aa]', C.encoding_cache_new)
    assert_equal [{ warning: C::WARN_UNKNOWN_ESCAPE, offset: 0, length: 2 },
                  { warning: C::WARN_DUPLICATE_RANGE_IN_CHAR_CLASS, offset: 4, length: 1 }], C.pattern_warnings(pattern)
  end

  def test_pattern_release_parse_result
    cache = C.encoding_cache_new
    pattern = new_pattern('(?<x>a|bc)+\k<x>d', cache)
    kept = [UTF_8, SHIFT_JIS].map { C.program_new(pattern, it, cache) }
    assert_nil C.pattern_release_parse_result(pattern)
    assert_nil C.pattern_release_parse_result(pattern)
    [UTF_8, SHIFT_JIS].zip(kept) do |enc, (error, program)|
      assert_equal NO_ERROR, error
      parsed_error, parsed = C.program_new(pattern, enc, cache)
      assert_equal NO_ERROR, parsed_error
      assert_equal Naraku::Internal::Engine.program_t(program), Naraku::Internal::Engine.program_t(parsed)
    end
    C.pattern_free(pattern)
    assert_raises(ArgumentError) { C.pattern_release_parse_result(pattern) }
  end

  def test_pattern_errors
    cache = C.encoding_cache_new
    assert_equal [{ error: C::ERR_UNMATCHED_CLOSE_PARENTHESIS, offset: 2, length: 1 }, nil, nil],
                 C.pattern_new('ab)', UTF_8, PATTERN_OPTIONS, cache)
    error, pattern, program = C.pattern_new('(a*)\1', UTF_8, PATTERN_OPTIONS.merge(must_be_memoizable: true), cache)
    assert_equal NO_ERROR, error
    assert_nil program
    assert_equal [{ error: C::ERR_NOT_MEMOIZABLE, offset: 0, length: 6 }, nil], C.program_new(pattern, UTF_8, cache)
    options = PATTERN_OPTIONS.merge(parser_options: OPTIONS.merge(case_fold: { kind: -1, locale: 0 }))
    assert_c_error(C::ERR_INVALID_CASE_FOLD) { C.pattern_new('a', UTF_8, options, cache) }
  end

  def test_pattern_encoding
    cache = C.encoding_cache_new
    _, pattern, program = C.pattern_new('a', UTF_8, PATTERN_OPTIONS, cache)
    assert_same C::Encoding::US_ASCII, C.pattern_encoding(pattern)
    refute C.pattern_fixed_encoding(pattern)
    assert_equal 0, C.program_num_captures(program)
    assert_same C::Encoding::EUC_JP, C.pattern_matching_encoding(pattern, C::Encoding::EUC_JP, false)
    assert_c_error(C::ERR_INCOMPATIBLE_ENCODING) { C.pattern_matching_encoding(pattern, C::Encoding::UTF_16LE, true) }
    pattern = new_pattern('\u3042', cache, C::Encoding::EUC_JP)
    assert_same UTF_8, C.pattern_encoding(pattern)
    assert C.pattern_fixed_encoding(pattern)
    assert_same UTF_8, C.pattern_matching_encoding(pattern, C::Encoding::EUC_JP, true)
    assert_c_error(C::ERR_INCOMPATIBLE_ENCODING) { C.pattern_matching_encoding(pattern, C::Encoding::EUC_JP, false) }
  end

  def test_pattern_group_names
    cache = C.encoding_cache_new
    pattern = new_pattern('(?<b>x)?(?<a>.)(?<b>y)?', cache)
    assert_equal [['b', [1, 3]], ['a', [2]]], C.pattern_group_names(pattern)
    assert_equal 3, C.pattern_group_number(pattern, 'b', nil)
    assert_equal 0, C.pattern_group_number(pattern, 'c', nil)
    unset = C::UNSET
    assert_equal 1, C.pattern_group_number(pattern, 'b', { captures: spans(0, 2, 0, 1, 1, 2, unset, unset), tried_at: 0 })
    assert_raises(ArgumentError) { C.pattern_group_number(pattern, 'b', { captures: spans(0, 2), tried_at: 0 }) }
    assert_equal [], C.pattern_group_names(new_pattern('(a)', cache))
  end

  def test_program_linear_time
    cache = C.encoding_cache_new
    assert C.program_linear_time(new_program('(a|ab)*c', cache))
    refute C.program_linear_time(new_program('(a*)\1', cache))
    assert C.program_linear_time(new_program('a*b', cache, no_backtrack: true))
  end

  def test_internal_program_owner
    cache = C.encoding_cache_new
    program = new_program('abc', cache)
    before = Naraku::Internal::Engine.program_t(program)
    assert_raises(ArgumentError) { Naraku::Internal::Engine.program_new(UTF_8, {}, program) }
    assert_equal before, Naraku::Internal::Engine.program_t(program)
    assert_raises(TypeError) { Naraku::Internal::Engine.program_new(UTF_8, {}, nil) }
    assert_raises(ArgumentError) { Naraku::Internal::Engine.program_t(C::Program.allocate) }
  end

  def test_single_walk_conversion_failure_leaves_program_uninitialized
    single_walk = Naraku::Compiler::SingleWalk
    parts = single_walk::Parts.new(**single_walk::Parts.members.to_h { [it, []] })
    parts.insns << { words: [nil, 0] }
    counts = single_walk::Counts.new(**single_walk::Counts.members.to_h { [it, it == :units ? 1 : 0] })
    walked = single_walk::Walked.new(counts, single_walk::Facts.new(0, false))
    options = {
      optimize: true, fast_compile: true, max_linear_memo_keys_per_char: 0, match_limits: nil,
      match_options: nil, no_backtrack: false, must_be_memoizable: false
    }
    program = C::Program.allocate
    parsed = parse
    assert_raises(TypeError) { Naraku::Internal::Compiler.single_walk_program(parsed, UTF_8, options, parts, walked, program) }
    parts.insns.clear
    assert_raises(ArgumentError) { Naraku::Internal::Compiler.single_walk_program(parsed, UTF_8, options, parts, walked, program) }
    assert_raises(ArgumentError) { Naraku::Internal::Engine.program_t(program) }
  end

  def test_internal_program_upgrade
    cache = C.encoding_cache_new
    program = new_program('a[bx]c', cache, match_options: PATTERN_OPTIONS[:match_options].merge(upgrade_len: 3))
    assert Naraku::Internal::Engine.program_t(program).fetch(:fast_compile)
    2.times { assert_nil Naraku::Internal::Engine.program_upgrade(program, cache) }
    assert Naraku::Internal::Engine.program_t(program).fetch(:upgraded)
    C.program_free(program)
    assert_raises(ArgumentError) { Naraku::Internal::Engine.program_upgrade(program, cache) }
  end

  def test_upgrade_and_program_release_fast_compile
    cache = C.encoding_cache_new
    program = new_program('a[bx]c', cache, match_options: PATTERN_OPTIONS[:match_options].merge(upgrade_len: 3))
    refute Naraku::Internal::Engine.program_t(program).fetch(:upgraded)
    iter = C.match_iter_init(program, nil, cache, 'xabcabc', all('xabcabc'), false)
    assert_equal spans(1, 4), C.match_iter_next(iter).first[:captures]
    assert Naraku::Internal::Engine.program_t(program).fetch(:upgraded)
    assert_equal spans(4, 7), C.match_iter_next(iter).first[:captures]
    assert_nil C.program_release_fast_compile(program)
    assert_equal spans(1, 4), C.match(program, nil, cache, 'xabc', all('xabc'), false, true).first[:captures]
    C.program_free(program)
    assert_raises(ArgumentError) { C.program_release_fast_compile(program) }
    assert_raises(ArgumentError) { C.match_iter_next(iter) }
  end

  def test_program_complete_and_stateless
    cache = C.encoding_cache_new
    full = PATTERN_OPTIONS[:match_options].merge(upgrade_len: 0)
    program = new_program('a(b|c)+d', cache, match_options: full)
    refute C.program_stateless(program)
    size = C.program_size(program)
    assert C.program_complete(program)
    assert C.program_stateless(program)
    assert_operator C.program_size(program), :>, size
    size = C.program_size(program)
    assert_equal spans(2, 6, 4, 5), C.match(program, nil, cache, 'xxabcd', all('xxabcd'), false, true).first[:captures]
    assert_equal size, C.program_size(program)
    fast = new_program('abc', cache, match_options: PATTERN_OPTIONS[:match_options].merge(upgrade_len: 3))
    assert C.program_complete(fast)
    assert C.program_stateless(fast)
    over = new_program('(**max_dfa_cache_size=4096)(?:a|b)*a(?:a|b){12}', cache, match_options: full)
    refute C.program_complete(over)
    refute C.program_complete(over)
    refute C.program_stateless(over)
    C.program_free(program)
    assert_raises(ArgumentError) { C.program_complete(program) }
    assert_raises(ArgumentError) { C.program_stateless(program) }
  end

  def search(program, settings, cache, str, start = 0) = C.match(program, settings, cache, str, span(start, str.bytesize), false, true)

  def match_at(program, settings, cache, str, pos) = C.match(program, settings, cache, str, span(pos, pos), false, true)

  def match_settings(**fields)
    { match_limits: nil, match_options: nil, clock: nil, interrupt_check: nil, **fields }
  end

  def test_match_iter_lifetime
    program = new_program('abc', nil)
    assert_raises(TypeError) { C::MatchIter.allocate }
    assert_raises(TypeError) { C::MatchIter.new }
    iter = C.match_iter_init(program, nil, nil, 'abc', all('abc'), false)
    assert_instance_of C::MatchIter, iter
    assert C.match_iter_next(iter).last
    refute_same iter, C.match_iter_init(program, nil, nil, 'abc', all('abc'), false)
    assert_raises(TypeError) { C.match_iter_init(iter, nil, nil, 'abc', all('abc'), false) }
    assert_raises(ArgumentError) { C.match_iter_init(program, { match_limits: nil }, nil, 'abc', all('abc'), false) }
    C.program_free(program)
    assert_raises(ArgumentError) { C.match_iter_next(iter) }
    assert_raises(ArgumentError) { C.match_iter_init(program, nil, nil, 'abc', all('abc'), false) }
    cache = C.encoding_cache_new
    iter = C.match_iter_init(new_program('abc', cache), nil, cache, 'abc', all('abc'), false)
    C.encoding_cache_free(cache)
    assert_raises(ArgumentError) { C.match_iter_next(iter) }
  end

  def test_match_iter_keeps_the_string
    text = +'abcabc'
    iter = C.match_iter_init(new_program('abc', nil), nil, nil, text, all(text), false)
    text.replace('x' * 100)
    GC.start
    assert_equal [spans(0, 3), spans(3, 6)], Array.new(2) { C.match_iter_next(iter).first[:captures] }
    refute C.match_iter_next(iter).last
    refute_predicate text, :frozen?
  end

  def test_matchings_check_program_after_settings_conversion
    timeout = Object.new
    program = nil
    timeout.define_singleton_method(:to_int) do
      C.program_free(program)
      1
    end
    settings = match_settings(match_limits: PATTERN_OPTIONS[:match_limits].merge(match_timeout_ns: timeout))
    program = new_program('abc', nil)
    assert_raises(ArgumentError) { C.match_iter_init(program, settings, nil, 'abc', all('abc'), false) }
    program = new_program('abc', nil)
    assert_raises(ArgumentError) { search(program, settings, nil, 'abc') }
    GC.start
  end

  def test_match_iter_next_after_gc
    subject = "x#{'ab' * 100_000}"
    settings = match_settings(interrupt_check: -> { true })
    iter = C.match_iter_init(new_program('x|(a|b)*\1', nil), settings, nil, subject, all(subject), false)
    settings.clear
    _, matched = C.match_iter_next(iter)
    assert matched
    GC.start
    assert_c_error(C::ERR_MATCH_INTERRUPTED) { C.match_iter_next(iter) }
  end

  def test_match_settings
    cache = C.encoding_cache_new
    program = new_program('(a|b)*\1', cache)
    stack = ->(size) { match_settings(match_limits: PATTERN_OPTIONS[:match_limits].merge(max_match_stack_size: size)) }
    assert match_at(program, match_settings, cache, 'a' * 1000, 0).last
    assert_c_error(C::ERR_MATCH_STACK_LIMIT_EXCEEDED) { match_at(program, stack.call(8192), cache, 'a' * 1000, 0) }
    assert_c_error(C::ERR_MATCH_STACK_LIMIT_EXCEEDED) { match_at(program, stack.call(1), cache, 'aa', 0) }
    no_backtrack = new_program('(**no_backtrack)(a{200})', cache)
    assert_c_error(C::ERR_MATCH_STACK_LIMIT_EXCEEDED) { match_at(no_backtrack, stack.call(8192), cache, 'a' * 200, 0) }
    now = 0
    clock = match_settings(match_limits: PATTERN_OPTIONS[:match_limits].merge(match_timeout_ns: 1), clock: -> { now += 2 })
    assert_c_error(C::ERR_MATCH_TIMEOUT) { search(program, clock, cache, 'ab' * 100_000) }
    interrupt = match_settings(interrupt_check: -> { true })
    assert_c_error(C::ERR_MATCH_INTERRUPTED) { search(program, interrupt, cache, 'ab' * 100_000) }
    assert_raises(ArgumentError) { search(program, {}, cache, 'a') }
  end

  def test_match_callbacks
    cache = C.encoding_cache_new
    program = new_program('(a|b)*\1', cache)
    subject = 'ab' * 100_000
    timeout_limits = PATTERN_OPTIONS[:match_limits].merge(match_timeout_ns: 1)

    calls = 0
    settings = match_settings(interrupt_check: -> { throw :done, (calls += 1) })
    assert_equal 1, catch(:done) { search(program, settings, cache, subject) }
    assert_equal 1, calls

    calls = 0
    settings = match_settings(match_limits: timeout_limits, clock: -> { throw :done, (calls += 1) })
    assert_equal 1, catch(:done) { search(program, settings, cache, subject) }
    assert_equal 1, calls

    calls = 0
    settings = match_settings(interrupt_check: -> { throw :done, (calls += 1) })
    assert_equal 1, catch(:done) { C.match(program, settings, cache, subject, all(subject), false, false) }
    assert_equal 1, calls

    calls = 0
    return_from_callback = lambda do
      settings = match_settings(interrupt_check: proc { return (calls += 1) })
      search(program, settings, cache, subject)
    end
    assert_equal 1, return_from_callback.call
    assert_equal 1, calls

    calls = 0
    thread = Thread.new do
      settings = match_settings(interrupt_check: -> { Thread.current.kill if (calls += 1) == 1 })
      search(program, settings, cache, subject)
      :not_reached
    end
    assert_nil thread.value
    assert_equal 1, calls

    clocks = 0
    checks = 0
    settings = match_settings(match_limits: timeout_limits,
                              clock: -> { raise IndexError, "clock #{clocks += 1}" },
                              interrupt_check: -> { (checks += 1) && false })
    error = assert_raises(IndexError) { search(program, settings, cache, subject) }
    assert_equal 'clock 1', error.message
    assert_equal [1, 1], [clocks, checks]
  end

  def test_match
    cache = C.encoding_cache_new
    program = new_program('\G(a)|x*', cache)
    match, matched = C.match(program, nil, cache, 'aab', all('aab'), false, true)
    assert matched
    assert_equal({ captures: spans(0, 1, 0, 1), tried_at: 0 }, match)
    iter = C.match_iter_init(program, nil, cache, 'aab', all('aab'), false)
    matches = []
    loop do
      match, matched = C.match_iter_next(iter)
      break unless matched

      matches << match
    end
    unset = C::UNSET
    assert_equal([spans(0, 1, 0, 1), spans(1, 2, 1, 2), spans(2, 2, unset, unset), spans(3, 3, unset, unset)], matches.map { it[:captures] })
    assert_equal [{ captures: spans(1, 2, 1, 2), tried_at: 1 }, true], C.match(program, nil, cache, 'aab', span(1, 1), false, true)
    assert_equal span(1, 2), C.match(program, nil, cache, 'aab', span(1, 3), false, true).first[:captures].first, '\G at the start'
    assert_equal [{ captures: spans(1, 2, 1, 2), tried_at: 1 }, true], C.match_backward(program, nil, cache, 'aab', span(0, 1), false, true)
    assert_equal [{ captures: spans(2, 2, unset, unset), tried_at: 2 }, true],
                 C.match_backward(program, nil, cache, 'aab', span(0, 2), false, true)
  end

  def test_whole_match_only
    cache = C.encoding_cache_new
    program = new_program('\G(a)|x*', cache)
    match, matched = C.match(program, nil, cache, 'aab', all('aab'), true, true)
    assert matched
    assert_equal({ captures: [span(0, 1), nil], tried_at: 0 }, match)
    iter = C.match_iter_init(program, nil, cache, 'aab', all('aab'), true)
    matches = []
    loop do
      match, matched = C.match_iter_next(iter)
      break unless matched

      matches << match
    end
    assert_equal([[span(0, 1), nil], [span(1, 2), nil], [span(2, 2), nil], [span(3, 3), nil]], matches.map { it[:captures] })
    assert_equal [{ captures: [span(1, 2), nil], tried_at: 1 }, true], C.match_backward(program, nil, cache, 'aab', span(0, 1), true, true)
    assert_equal [{ captures: [span(2, 2), nil], tried_at: 2 }, true], C.match_backward(program, nil, cache, 'aab', span(0, 2), true, true)
    assert_equal [{ captures: [span(1, 2), nil], tried_at: 1 }, true], C.match(program, nil, cache, 'aab', span(1, 1), true, true)
    assert_equal [{ captures: [span(2, 2), nil], tried_at: 2 }, true], C.match_backward(program, nil, cache, 'aab', span(2, 2), true, true)
  end

  def test_match_without_match
    cache = C.encoding_cache_new
    program = new_program('(a)(b)?', cache)
    exists = ->(prog, str, start) { C.match(prog, nil, cache, str, span(start, str.bytesize), false, false) }
    assert_equal [nil, true], exists.call(program, 'xxab', 0)
    assert_equal [nil, true], exists.call(program, 'xxab', 2)
    assert_equal [nil, false], exists.call(program, 'xxab', 3)
    assert_equal [nil, false], exists.call(program, 'xxb', 0)
    assert_equal [nil, false], exists.call(program, '', 0)
    assert_equal [nil, false], exists.call(new_program('\Ga', cache), 'ba', 0)
  end

  # ---- The light parser

  def test_search_again
    cache = C.encoding_cache_new
    program = new_program('\Ga', cache)
    state = Naraku::Internal::Engine.match_state_init(program, nil)
    str = 'aa'
    assert Naraku::Internal::Engine.match_by_state(state, cache, str, all(str), false, true).last
    refute Naraku::Internal::Engine.search_again(state, cache, str, 1, 0).last
    match, matched = Naraku::Internal::Engine.search_again(state, cache, str, 1, 1)
    assert matched
    assert_equal spans(1, 2), match[:captures]
    assert_raises(TypeError) { Naraku::Internal::Engine.search_again(state, nil, str, 1, 1) }
    assert_raises(ArgumentError) { Naraku::Internal::Engine.search_again(state, cache, str, 3, 1) }
  end

  def test_parse_light
    events = []
    callbacks = {
      data: :data,
      warning: ->(*arguments) { events << [:warning, *arguments] },
      named_capture: ->(*arguments) { events << [:named_capture, *arguments] },
      error: ->(*arguments) { events << [:error, *arguments] },
    }
    pattern = '(?<a>x)\q'.encode(Encoding::Shift_JIS)
    result = C.parse_light(pattern, SHIFT_JIS, OPTIONS, false, false, callbacks)
    assert_equal({ error: C::SUCCESS, error_offset: 0, error_length: 0, num_capture_groups: 1, has_named_captures: true,
                   encoding: C::PARSE_LIGHT_ENCODING_NOT_FIXED }, result)
    assert_equal [[:warning, :data, C::WARN_UNKNOWN_ESCAPE, 7, 2], [:named_capture, :data, 'a'.encode(Encoding::Shift_JIS), 3, 1, [1]]], events
    events.clear
    result = C.parse_light('(?<>x))', UTF_8, OPTIONS, false, false, callbacks)
    assert_equal C.prism_parse_regexp('(?<>x))', C::PrismEncoding::UTF_8, OPTIONS, false, false, NO_CALLBACKS), result
    assert_equal C::PARSE_LIGHT_ENCODING_GIVEN, result[:encoding]
    assert_equal %i[error error], events.map(&:first)

    # An encoding without the one for prism.
    pattern = '(?<a>x)('.encode(Encoding::UTF_16LE)
    result = C.parse_light(pattern, C::Encoding::UTF_16LE, OPTIONS, false, false, NO_CALLBACKS)
    assert_equal({ error: C::ERR_UNTERMINATED_GROUP, error_offset: 14, error_length: 2, num_capture_groups: 0, has_named_captures: false,
                   encoding: C::PARSE_LIGHT_ENCODING_GIVEN }, result)
    result = C.parse_light(pattern.byteslice(0, 14), C::Encoding::UTF_16LE, OPTIONS, false, false, NO_CALLBACKS)
    assert_equal [1, C::PARSE_LIGHT_ENCODING_GIVEN], result.values_at(:num_capture_groups, :encoding)

    assert_equal C::PARSE_LIGHT_ENCODING_GIVEN, C.parse_light('a', UTF_8, OPTIONS, true, false, NO_CALLBACKS)[:encoding]
    us_ascii = C::Encoding::US_ASCII
    result = C.parse_light('\\x80', us_ascii, OPTIONS, false, false, NO_CALLBACKS)
    assert_equal [C::SUCCESS, C::PARSE_LIGHT_ENCODING_ASCII_8BIT], result.values_at(:error, :encoding)
    result = C.parse_light('\\x80', us_ascii, OPTIONS, false, true, NO_CALLBACKS)
    assert_equal [C::ERR_INVALID_ESCAPED_BYTE_SEQUENCE, C::PARSE_LIGHT_ENCODING_GIVEN], result.values_at(:error, :encoding)
    result = C.parse_light('\\u3042(', C::Encoding::EUC_JP, OPTIONS, false, false, NO_CALLBACKS)
    assert_equal [C::ERR_UNTERMINATED_GROUP, C::PARSE_LIGHT_ENCODING_UTF_8], result.values_at(:error, :encoding)

    [nil, C::PrismEncoding::UTF_8, Encoding::UTF_8].each do |object|
      assert_raises(TypeError) { C.parse_light('a', object, OPTIONS, false, false, NO_CALLBACKS) }
    end
  end

  def test_parse_fragments
    events = []
    callbacks = { data: :data, error: ->(*arguments) { events << arguments } }
    fragments = [{ bytes: '(\xZZ', after_interpolation: false }, { bytes: '\x', after_interpolation: true }]
    result = C.parse_fragments(fragments, UTF_8, OPTIONS, false, false, callbacks)
    assert_equal({ error: C::ERR_INCOMPLETE_HEX_ESCAPE, error_fragment_index: 0, error_offset: 1, error_length: 2 },
                 result)
    assert_equal [[:data, C::ERR_INCOMPLETE_HEX_ESCAPE, 0, 1, 2], [:data, C::ERR_INCOMPLETE_HEX_ESCAPE, 1, 0, 2]], events
    assert_equal result, C.parse_fragments(fragments, UTF_8, OPTIONS, false, false, { data: nil, error: nil })

    fragments = [{ bytes: '\\u3042', after_interpolation: false }, { bytes: 'a', after_interpolation: true }]
    result = C.parse_fragments(fragments, C::Encoding::US_ASCII, OPTIONS, false, false, { data: nil, error: nil })
    assert_equal C::SUCCESS, result[:error]
    result = C.parse_fragments([], UTF_8, OPTIONS, false, false, { data: nil, error: nil })
    assert_equal C::SUCCESS, result[:error]

    error = assert_raises(IndexError) do
      C.parse_fragments([{ bytes: '\x\x', after_interpolation: false }], UTF_8, OPTIONS, false, false,
                        { data: nil, error: ->(*) { raise IndexError, 'error' } })
    end
    assert_equal 'error', error.message
    [nil, C::PrismEncoding::UTF_8, Encoding::UTF_8].each do |object|
      assert_raises(TypeError) { C.parse_fragments([], object, OPTIONS, false, false, { data: nil, error: nil }) }
    end
    assert_raises(ArgumentError) { C.parse_fragments([{ bytes: 'a' }], UTF_8, OPTIONS, false, false, { data: nil, error: nil }) }
  end

  def test_prism_parse_regexp_fragments
    events = []
    callbacks = { data: :data, error: ->(*arguments) { events << arguments } }
    fragments = [{ bytes: 'a', after_interpolation: false }, { bytes: '\xE9', after_interpolation: true }]
    result = C.prism_parse_regexp_fragments(fragments, C::PrismEncoding::UTF_8, OPTIONS, false, false, callbacks)
    assert_equal({ error: C::ERR_INCOMPLETE_ESCAPED_BYTE_SEQUENCE, error_fragment_index: 1, error_offset: 0, error_length: 4 },
                 result)
    assert_equal [[:data, C::ERR_INCOMPLETE_ESCAPED_BYTE_SEQUENCE, 1, 0, 4]], events

    no_callbacks = { data: nil, error: nil }
    fragments = [{ bytes: '\xE9', after_interpolation: false }, { bytes: 'a', after_interpolation: true }]
    result = C.prism_parse_regexp_fragments(fragments, C::PrismEncoding::US_ASCII, OPTIONS, false, false, no_callbacks)
    assert_equal C::SUCCESS, result[:error]
    result = C.prism_parse_regexp_fragments(fragments, C::PrismEncoding::US_ASCII, OPTIONS, false, true, no_callbacks)
    assert_equal C::ERR_INVALID_ESCAPED_BYTE_SEQUENCE, result[:error]
    [nil, UTF_8, Encoding::UTF_8].each do |object|
      assert_raises(TypeError) { C.prism_parse_regexp_fragments([], object, OPTIONS, false, false, no_callbacks) }
    end
  end

  def test_prism_parse_regexp
    events = []
    callbacks = {
      data: :data,
      warning: ->(*arguments) { events << [:warning, *arguments] },
      named_capture: ->(*arguments) { events << [:named_capture, *arguments] },
      error: ->(*arguments) { events << [:error, *arguments] },
    }
    pattern = '(?<a>x)\q'.encode(Encoding::Shift_JIS)
    result = C.prism_parse_regexp(pattern, C::PrismEncoding::SHIFT_JIS, OPTIONS, false, false, callbacks)
    assert_equal({ error: C::SUCCESS, error_offset: 0, error_length: 0, num_capture_groups: 1, has_named_captures: true,
                   encoding: C::PARSE_LIGHT_ENCODING_NOT_FIXED }, result)
    assert_equal [[:warning, :data, C::WARN_UNKNOWN_ESCAPE, 7, 2], [:named_capture, :data, 'a'.encode(Encoding::Shift_JIS), 3, 1, [1]]], events
    assert_equal Encoding::Shift_JIS, events.last[2].encoding
    events.clear
    result = C.prism_parse_regexp('(?<>x))', C::PrismEncoding::UTF_8, OPTIONS, false, false, callbacks)
    refute_equal C::SUCCESS, result[:error]
    assert_equal %i[error error], events.map(&:first)
    assert_equal result.except(:error_offset, :error_length), C.prism_parse_regexp('(?<>x))', C::PrismEncoding::UTF_8, OPTIONS, false, false, NO_CALLBACKS)
                                                               .except(:error_offset, :error_length)

    sjis = C::PrismEncoding::SHIFT_JIS
    not_fixed = C::PARSE_LIGHT_ENCODING_NOT_FIXED
    given = C::PARSE_LIGHT_ENCODING_GIVEN
    [['a', false, false, not_fixed], ['a', true, false, given], ["\x82\xA0", false, false, given],
     ['\u3042', false, false, C::PARSE_LIGHT_ENCODING_UTF_8], ['\u3042', false, true, given],
     ['(*unicode_consistent)(*character_names)\N{LF}', false, false, not_fixed],
     ['(*character_names)\N{LF}', false, false, given]].each do |source, fixed_encoding, no_encoding, encoding|
      result = C.prism_parse_regexp(source.b, sjis, OPTIONS, fixed_encoding, no_encoding, NO_CALLBACKS)
      assert_equal encoding, result[:encoding], source
    end
    result = C.prism_parse_regexp('\x80', C::PrismEncoding::US_ASCII, OPTIONS, false, false, NO_CALLBACKS)
    assert_equal [C::SUCCESS, C::PARSE_LIGHT_ENCODING_ASCII_8BIT], result.values_at(:error, :encoding)
  end

  def test_prism_callbacks
    calls = 0
    callbacks = NO_CALLBACKS.merge(warning: ->(*) { raise IndexError, "warning #{calls += 1}" }, named_capture: ->(*) { calls += 1 })
    error = assert_raises(IndexError) { C.prism_parse_regexp('\q\q(?<a>x)', C::PrismEncoding::UTF_8, OPTIONS, false, false, callbacks) }
    assert_equal 'warning 1', error.message
    assert_equal 1, calls
    assert_equal :thrown, catch(:done) { C.prism_parse_regexp('\q', C::PrismEncoding::UTF_8, OPTIONS, false, false, NO_CALLBACKS.merge(warning: ->(*) { throw :done, :thrown })) }
    pattern = +'\q(?<name>x)\q'
    names = []
    callbacks = NO_CALLBACKS.merge(warning: ->(*) { pattern.replace('x' * 4096) }, named_capture: ->(_, name, *) { names << name })
    assert_equal 1, C.prism_parse_regexp(pattern, C::PrismEncoding::UTF_8, OPTIONS, false, false, callbacks)[:num_capture_groups]
    assert_equal %w[name], names
  end

  def test_prism_arguments_that_are_not_ones
    [nil, 'UTF-8', UTF_8, Encoding::UTF_8].each do |object|
      assert_raises(TypeError) { C.prism_parse_regexp('a', object, OPTIONS, false, false, NO_CALLBACKS) }
    end
    assert_raises(TypeError) { C.prism_parse_regexp(nil, C::PrismEncoding::UTF_8, OPTIONS, false, false, NO_CALLBACKS) }
    assert_raises(ArgumentError) { C.prism_parse_regexp('a', C::PrismEncoding::UTF_8, {}, false, false, NO_CALLBACKS) }
    assert_raises(TypeError) { C.prism_parse_regexp('a', C::PrismEncoding::UTF_8, OPTIONS, false, false, nil) }
    assert_raises(ArgumentError) { C.prism_parse_regexp('a', C::PrismEncoding::UTF_8, OPTIONS, false, false, {}) }
    assert_raises(ArgumentError) { C.prism_parse_regexp('a', C::PrismEncoding::UTF_8, OPTIONS, false, false, NO_CALLBACKS.except(:data)) }
    %i[warning named_capture error].each do |name|
      assert_raises(TypeError, name) { C.prism_parse_regexp('a', C::PrismEncoding::UTF_8, OPTIONS, false, false, NO_CALLBACKS.merge(name => 1)) }
      assert_raises(TypeError, name) { C.prism_parse_regexp('a', C::PrismEncoding::UTF_8, OPTIONS, false, false, NO_CALLBACKS.merge(name => :call)) }
    end
    assert_raises(TypeError) { C::PrismEncoding.allocate }
  end

  # ---- The number of the arguments

  def test_number_of_arguments
    C.singleton_methods.each do |name|
      method = C.method(name)
      assert_operator method.arity, :>=, 0, name
      assert_raises(ArgumentError, name) { method.call(*Array.new(method.arity + 1)) }
    end
  end
end
