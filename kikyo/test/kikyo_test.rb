# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/kikyo/ruby_checks'
require_relative 'c_modules'

class KikyoTest < Minitest::Test
  PATH = 'lib/naraku/compiler/sample.rb'

  # The line of the first method of `module_source`.
  FIRST_LINE = 9

  def test_arithmetic_of_32_bits_in_64_bits
    _, c = translate(<<~RUBY)
      #: (u32 x) -> i64
      def next_code(x) = x + 1
    RUBY
    assert_includes c, "int64_t ink_sample_next_code(uint32_t x) {\n  return (int64_t)x + 1;\n}"
  end

  def test_narrowing_with_a_cast
    _, c = translate(<<~RUBY)
      #: (u32 x) -> u32
      def previous(x) = x - 1
    RUBY
    assert_includes c, 'return (uint32_t)((int64_t)x - 1);'
  end

  def test_sequence_map
    _, c = translate(<<~RUBY)
      #: () -> Array[u32]
      def names = (0..0xffff).map { |i| i >> 12 & 7 }

      #: () -> Array[u32]
      def addresses = 0x2001.step(0x3fff, 8).map { |i| i }
    RUBY
    assert_includes c, '65536'
    assert_includes c, '1024'
    assert_includes c, '8193 + (int64_t)'
  end

  def test_loops
    _, c = translate(<<~RUBY)
      #: (Array[code_range] ranges) -> u32
      def count(ranges)
        total = 0 #: u32
        ranges.each do |first, last|
          next if first > last
          break if total > 100

          total += 1
        end
        3.times { |i| total += 1 if i.even? }
        total
      end
    RUBY
    assert_includes c, <<~C
      for (size_t j = 0; j < ranges->len; j++) {
          uint32_t first = ranges->items[j].first;
          uint32_t last = ranges->items[j].last;
          if (first > last) {
            continue;
          }
          if (total > 100) {
            break;
          }
          INK_ASSERT((int64_t)total + 1 <= UINT32_MAX);
          total += 1;
        }
    C
    assert_includes c, "for (size_t i = 0; i < 3; i++) {\n    if (i % 2 == 0) {"
  end

  def test_a_stack_of_pop
    _, c = translate(<<~RUBY)
      #: (Array[u32] stack) -> u64
      def drain(stack)
        sum = 0 #: u64
        until stack.empty?
          sum += stack.pop
          stack.pop if sum.odd?
        end
        sum
      end
    RUBY
    assert_includes c, <<~C
      while (stack->len != 0) {
          INK_ASSERT(stack->len > 0);
          uint32_t last = stack->items[stack->len - 1];
          stack->len--;
          INK_ASSERT(sum <= UINT64_MAX - last);
          sum += last;
          if (sum % 2 != 0) {
            INK_ASSERT(stack->len > 0);
            stack->len--;
          }
        }
    C
  end

  def test_assertions_of_the_values_out_of_their_types
    _, c = translate(<<~RUBY)
      #: (usize i, i64 x) -> u32
      def narrow(i, x)
        j = k = i * 2 #: usize
        j > k - 1 ? x : 0
      end
    RUBY
    assert_includes c, <<~C
      INK_ASSERT(i <= SIZE_MAX / 2);
        size_t k = i * 2;
        size_t j = k;
        uint32_t value = 0;
        INK_ASSERT(k >= 1);
        if (j > k - 1) {
          INK_ASSERT(x >= 0);
          INK_ASSERT(x <= UINT32_MAX);
          value = (uint32_t)x;
        } else {
          value = 0;
        }
        return value;
    C
  end

  def test_sort_by_and_bsearch_index_expand_their_blocks
    _, c = translate(<<~RUBY)
      #: (Array[code_range] ranges, u32 code) -> usize
      def first_after(ranges, code)
        sorted = ranges.sort_by(&:first)
        sorted.bsearch_index { |first, _| first > code } || sorted.size
      end

      #: (Array[usize] keys, Array[u32] sizes) -> void
      def by_size(keys, sizes)
        keys.sort_by! { |k| [-sizes[k], k] }
      end
    RUBY
    assert_includes c, <<~C
      static inline int
      ink_sample_first_after_block(const ink_code_range_t* left, const ink_code_range_t* right, const void* context) {
        (void)context;
        ink_code_range_t item_left = *left;
        ink_code_range_t item_right = *right;
        uint32_t key_left = item_left.first;
        uint32_t key_right = item_right.first;
        return (key_left > key_right) - (key_left < key_right);
      }

      #define INK_SORT_NAME ink_sample_first_after_block_sort
      #define INK_SORT_ITEM ink_code_range_t
      #define INK_SORT_CONTEXT const void*
      #define INK_SORT_COMPARE ink_sample_first_after_block
      #include <naraku/internal/compiler_runtime/sort.h>
    C
    assert_includes c, "typedef struct {\n  uint32_t code;\n} ink_sample_first_after_block_2_context_t;"
    assert_includes c, <<~C
      static inline bool ink_sample_first_after_block_2(
        const ink_code_range_t* element,
        const ink_sample_first_after_block_2_context_t* context
      ) {
        const ink_sample_first_after_block_2_context_t* captured = context;
        uint32_t code = captured->code;
        uint32_t first = element->first;
        return first > code;
      }
    C
    assert_includes c, <<~C
      static inline size_t ink_sample_first_after_block_2_index(
        const ink_code_range_t* items,
        size_t len,
        const ink_sample_first_after_block_2_context_t* context
      ) {
        size_t low = 0;
        size_t high = len;
        while (low < high) {
          size_t middle = low + (high - low) / 2;
          if (ink_sample_first_after_block_2(&items[middle], context)) {
            high = middle;
          } else {
            low = middle + 1;
          }
        }
        return low;
      }
    C
    assert_includes c, <<~C
      sorted = ink_code_range_array_dup(compiler, scratch, ranges);
        ink_sample_first_after_block_sort(compiler, scratch, sorted->items, sorted->len, NULL);
        ink_sample_first_after_block_2_context_t context = {.code = code};
        returned = ink_sample_first_after_block_2_index(sorted->items, sorted->len, &context);
    C
    assert_includes c, <<~C
      int64_t key_left = -(int64_t)sizes->items[k_left];
        int64_t key_right = -(int64_t)sizes->items[k_right];
        if (key_left != key_right) {
          return key_left < key_right ? -1 : 1;
        }
        size_t key_left_2 = k_left;
        size_t key_right_2 = k_right;
        return (key_left_2 > key_right_2) - (key_left_2 < key_right_2);
    C
    assert_includes c, "#define INK_SORT_CONTEXT const ink_sample_by_size_block_context_t*\n"
    assert_includes c, "ink_sample_by_size_block_sort(compiler, arena, keys->items, keys->len, &context);\n}"
  end

  def test_allocations_return_their_values
    header, c = translate(<<~RUBY)
      #: (u32 code) -> Array[u32]
      def single(code)
        result = [] #: Array[u32]
        result << code
        result
      end

      #: (u32 code) -> usize
      def size_of_single(code) = single(code).size
    RUBY
    assert_includes header, 'ink_u32_array_t* ink_sample_single(ink_compiler_t* compiler, ink_arena_t* arena, uint32_t code);'
    assert_includes c, <<~C
      ink_u32_array_t* result = ink_u32_array_new(compiler, arena);
        ink_u32_array_push(compiler, arena, result, code);
        return result;
    C
    assert_includes c, <<~C
      size_t returned = 0;
        ink_u32_array_t* single = ink_sample_single(compiler, scratch, code);
        returned = single->len;
        ink_arena_release(scratch, scratch_mark);
        return returned;
    C
  end

  def test_hashes_and_sets
    header, c = translate(<<~RUBY)
      #: (Array[code_range] ranges) -> Hash[u32, Array[u32]]
      def lasts_by_first(ranges)
        result = {} #: Hash[u32, Array[u32]]
        seen = Set.new #: Set[u32]
        ranges.each do |first, last|
          next if seen.include?(last)

          seen << last
          lasts = result[first] ||= []
          lasts << last
        end
        seen.merge(result.key?(0) ? [1, 2] : [])
        result
      end

      #: (Hash[code_range, u32] counts, u32 code) -> void
      def count_once(counts, code)
        counts[[code, code]] ||= 1
      end
    RUBY
    assert_includes header, <<~C
      typedef struct {
        ink_u32_to_u32_array_map_entry_t* entries;
        size_t len;
        size_t cap;
        ink_compiler_slots_t slots;
      } ink_u32_to_u32_array_map_t;
    C
    assert_includes header, "static inline uint64_t ink_u32_key_hash(uint32_t key) {\n  return ink_compiler_hash_mix(0, (uint64_t)key);\n}"
    # The tables of a type of keys hash and compare their keys directly.
    assert_includes header, <<~C.gsub(/^/, '  ')
      for (size_t i = ink_compiler_first_slot(hash, mask);; i = (i + 1) & mask) {
        size_t slot = slots->items[i];
        if (slot == 0) {
          return len;
        }
        const unsigned char* entry = data + (slot - 1) * entry_size;
        uint32_t entry_key = *(uint32_t const*)entry;
        if (entry_key == key) {
          return slot - 1;
        }
      }
    C
    assert_includes header, <<~C.gsub(/^/, '  ')
      if (ink_compiler_slots_reserve(compiler, arena, slots, len)) {
        const unsigned char* data = entries;
        for (size_t i = 0; i + 1 < len; i++) {
          const unsigned char* entry = data + i * entry_size;
          uint32_t entry_key = *(uint32_t const*)entry;
          ink_compiler_slots_put(slots, ink_u32_key_hash(entry_key), i);
        }
      }
      ink_compiler_slots_put(slots, hash, len - 1);
    C
    assert_includes header, <<~C.gsub(/^/, '  ')
      uint64_t hash = ink_u32_key_hash(item);
      size_t index = ink_u32_table_find(&set->slots, set->entries, set->len, sizeof(uint32_t), item, hash);
      if (index < set->len) {
    C
    assert_includes header, 'static inline void ink_u32_set_add(ink_compiler_t* compiler, ink_arena_t* arena, ink_u32_set_t* set, uint32_t item) {'
    assert_includes c, "if (ink_u32_set_include(seen, last)) {\n      continue;\n    }"
    # `||=` hashes a new key once.
    assert_includes c, <<~C
      uint64_t hash;
          size_t index = ink_u32_to_u32_array_map_find(result, first, &hash);
          if (index < result->len) {
            lasts = result->entries[index].value;
          } else {
            lasts = ink_u32_array_new(compiler, arena);
            ink_u32_to_u32_array_map_put_with_hash(compiler, arena, result, first, hash, lasts);
          }
    C
    assert_includes c, "for (size_t i = 0; i < value->len; i++) {\n    ink_u32_set_add(compiler, scratch, seen, value->items[i]);"
    assert_includes header, <<~C
      static inline bool ink_code_range_equal(ink_code_range_t left, ink_code_range_t right) {
        return left.first == right.first && left.last == right.last;
      }
    C
    assert_includes c, <<~C
      ink_code_range_t key = (ink_code_range_t){.first = code, .last = code};
        uint64_t hash;
        size_t index = ink_code_range_to_u32_map_find(counts, key, &hash);
        if (index == counts->len) {
          ink_code_range_to_u32_map_put_with_hash(compiler, arena, counts, key, hash, 1);
        }
      }
    C
  end

  def test_hashes_of_arrays_of_bytes
    header, = translate(<<~RUBY)
      #: (Set[Array[u8]] seen, Set[Array[u32]] codes, Array[u8] bytes) -> bool
      def seen?(seen, codes, bytes) = seen.include?(bytes) && codes.include?([1])
    RUBY
    assert_includes header, "hash = ink_compiler_hash_mix(hash, (uint64_t)value->len);\n  " \
                            "hash = ink_compiler_hash_bytes(hash, value->items, value->len);\n  return hash;"
    assert_includes header, "for (size_t i = 0; i < value->len; i++) {\n    " \
                            'hash = ink_compiler_hash_mix(hash, (uint64_t)value->items[i]);'
  end

  def test_loops_on_a_hash_and_include_of_arrays
    header, c = translate(<<~RUBY)
      #: (Hash[u32, Array[u32]] folds, Array[Array[u32]] seen) -> Array[u32]
      def unseen_codes(folds, seen)
        result = [] #: Array[u32]
        folds.each do |code, codes|
          result << code unless seen.include?(codes)
        end
        folds.each_value { result << it.size }
        result
      end

      #: (Array[code_range] ranges) -> u32
      def first_of(ranges)
        first, = ranges[0]
        first
      end
    RUBY
    assert_includes c, <<~C
      for (size_t i = 0; i < folds->len; i++) {
          uint32_t code = folds->entries[i].key;
          ink_u32_array_t* codes = folds->entries[i].value;
          if (!ink_u32_array_array_include(seen, codes)) {
    C
    assert_includes c, <<~C
      for (size_t i = 0; i < folds->len; i++) {
          ink_u32_array_t* item = folds->entries[i].value;
    C
    assert_includes header, <<~C
      static inline bool ink_u32_array_array_include(const ink_u32_array_array_t* array, ink_u32_array_t* item) {
        for (size_t i = 0; i < array->len; i++) {
          if (ink_u32_array_equal(array->items[i], item)) {
    C
    assert_includes c, "ink_code_range_t code_range = ranges->items[0];\n  uint32_t first = code_range.first;\n  return first;"
  end

  def test_the_value_of_a_call_not_used
    _, c = translate(<<~RUBY)
      #: (u32 code) -> Array[u32]
      def single(code) = [code]

      #: (u32 code) -> void
      def check(code)
        single(code)
        single(code)
      end
    RUBY
    assert_includes c, <<~C
      ink_sample_single(compiler, scratch, code);
        ink_sample_single(compiler, scratch, code);
        ink_arena_release(scratch, scratch_mark);
      }
    C
  end

  def test_constants_and_enums_of_the_c_api
    header, c = translate(<<~RUBY)
      #: (C::char_status_t status, u32 len) -> u32
      def weight(status, len)
        return C::MAX_FOLD_LEN if len > C::MAX_FOLD_LEN

        case status
        when C::CHAR_VALID then 1
        when C::CHAR_INVALID, C::CHAR_INCOMPLETE then Internal::NFA_STATE_SIZE
        end
      end

      #: (C::case_fold_locale_t locale) -> bool
      def turkic?(locale)
        case locale
        when C::CASE_FOLD_LOCALE_TURKIC then true
        else false
        end
      end

      #: (Internal::prefilter_flag_t flags) -> u8
      def low(flags) = flags
    RUBY
    refute_includes header, '_check_t[NK_'
    assert_includes c, "if (len > NK_MAX_FOLD_LEN) {\n    return NK_MAX_FOLD_LEN;\n  }\n"
    assert_includes c, <<~C
      switch (status) {
          case NK_CHAR_VALID:
            return 1;
          case NK_CHAR_INVALID:
          case NK_CHAR_INCOMPLETE:
          default:
            return INK_NFA_STATE_SIZE;
        }
    C
    assert_includes c, "bool ink_sample_turkic(nk_case_fold_locale_t locale) {\n  switch (locale) {\n    " \
                       "case NK_CASE_FOLD_LOCALE_TURKIC:\n      return true;\n    default:\n      return false;\n"
    assert_includes c, "uint8_t ink_sample_low(ink_prefilter_flag_t flags) {\n  return flags;\n}"
  end

  def test_structs_of_the_c_api_as_hashes
    header, c = translate(<<~RUBY)
      #: (C::case_fold_t case_fold) -> C::case_fold_t
      def simple(case_fold) = case_fold.merge(kind: C::CASE_FOLD_SIMPLE)

      #: () -> C::case_fold_t
      def full = { locale: C::CASE_FOLD_LOCALE_NONE, kind: C::CASE_FOLD_FULL }

      #: (C::Encoding enc) -> bool
      def ascii?(enc)
        info = C.scheme_info(C.encoding_t(enc)[:scheme])
        (info[:flags] & C::SCHEME_FLAG_ASCII_COMPATIBLE) != 0 && C.scheme_info(C.encoding_t(enc)[:scheme])[:max_len] == 1
      end

      #: (C::Encoding enc) -> Array[u64]
      def single_bytes(enc) = C.scheme_info(C.encoding_t(enc)[:scheme])[:single_byte_chars]
    RUBY
    refute_includes header, '} nk_case_fold_t;'
    assert_includes c, "nk_case_fold_t ink_sample_simple(const nk_case_fold_t* case_fold) {\n  " \
                       "return (nk_case_fold_t){.kind = NK_CASE_FOLD_SIMPLE, .locale = case_fold->locale};\n}"
    assert_includes c, 'return (nk_case_fold_t){.kind = NK_CASE_FOLD_FULL, .locale = NK_CASE_FOLD_LOCALE_NONE};'
    assert_includes c, "nk_scheme_info_t info = *nk_scheme_info(enc->scheme);\n"
    assert_includes c, '(info.flags & NK_SCHEME_FLAG_ASCII_COMPATIBLE) != 0 && nk_scheme_info(enc->scheme)->max_len == 1'
    assert_includes c, 'return ink_u64_array_from(compiler, arena, nk_scheme_info(enc->scheme)->single_byte_chars, 4);'
    assert_includes header, "static inline ink_u64_array_t*\n" \
                            'ink_u64_array_from(ink_compiler_t* compiler, ink_arena_t* arena, const uint64_t* items, size_t len) {'
  end

  def test_strings_appended
    header, c = translate(<<~RUBY)
      #: (String a, String b) -> String
      def joined(a, b)
        s = ''.b
        s << a
        s << b
        s
      end
    RUBY
    assert_includes c, "ink_u8_array_append(compiler, arena, s, a);\n  ink_u8_array_append(compiler, arena, s, b);"
    assert_includes header, 'ink_u8_array_append(ink_compiler_t* compiler, ink_arena_t* arena, ink_u8_array_t* array, const ink_u8_array_t* other) {'
  end

  def test_a_shift_assigned
    _, c = translate(<<~RUBY)
      #: (u32 len) -> u64
      def key(len)
        key = len #: u64
        key <<= 16
        key
      end
    RUBY
    assert_includes c, 'key = key << 16;'
  end

  def test_a_fixed_array_of_a_struct_of_the_c_api
    _, c = translate(<<~RUBY)
      #: (u32 a, u32 b) -> Internal::insn_t
      def insn(a, b) = { words: [a, b] }

      #: (Internal::insn_t insn) -> u32
      def second(insn) = insn[:words][1]
    RUBY
    assert_includes c, "ink_insn_t ink_sample_insn(uint32_t a, uint32_t b) {\n  return (ink_insn_t){.words = {a, b}};\n}"
    assert_includes c, "uint32_t ink_sample_second(const ink_insn_t* insn) {\n  return insn->words[1];\n}"
  end

  def test_arrays_of_a_struct_of_the_c_api_that_change
    _, c = translate(<<~RUBY)
      #: (Array[Internal::nfa_state_t] states, u32 arg) -> void
      def add(states, arg)
        states << { op: Internal::NFA_CODE, arg:, next: 0 }
      end

      #: (Array[Internal::nfa_state_t] states) -> u32
      def first_arg(states)
        states.each { |state| return state[:arg] }
        0
      end
    RUBY
    assert_includes c, 'states->items[states->len] = (ink_nfa_state_t){.op = INK_NFA_CODE, .arg = arg, .next = 0};'
    assert_includes c, "ink_nfa_state_t state = states->items[i];\n    return state.arg;"
    refute_includes c, 'const ink_nfa_state_t*'
  end

  def test_calls_of_the_c_api_with_outputs
    header, c = translate(<<~RUBY)
      #: (C::Encoding enc, C::case_fold_t case_fold, u32 code) -> Array[u32]
      def fold(enc, case_fold, code) = C.encoding_fold(enc, C::CHARSET_COMPAT, case_fold, code)

      #: (C::Encoding enc, C::case_fold_t case_fold, Array[u32] codes) -> usize
      def unfolded(enc, case_fold, codes)
        total = 0 #: usize
        C.encoding_unfold_prefixes(enc, C::CHARSET_COMPAT, case_fold, codes).each { total += it[:folded_len] }
        total
      end

      #: (C::Encoding enc, C::EncodingCache cache, C::case_fold_t case_fold) -> Array[u32]
      def classes(enc, cache, case_fold) = C.encoding_fold_classes(enc, C::CHARSET_COMPAT, case_fold, cache)

      #: (C::scheme_t scheme, u32 code) -> String
      def encode(scheme, code)
        result, bytes = C.scheme_encode(scheme, code, 4)
        result[:status] == C::ENCODE_OK ? bytes : ''
      end
    RUBY
    assert_includes c, <<~C
      uint32_t codes[NK_MAX_FOLD_LEN];
        size_t count = nk_encoding_fold(enc, NK_CHARSET_COMPAT, *case_fold, code, codes);
        INK_ASSERT(count <= NK_MAX_FOLD_LEN);
        encoding_fold = ink_u32_array_from(compiler, arena, codes, count);
        return encoding_fold;
    C
    assert_includes c, <<~C
      nk_unfold_prefix_t prefixes[NK_MAX_UNFOLD_PREFIXES];
        size_t count = nk_encoding_unfold_prefixes(enc, NK_CHARSET_COMPAT, *case_fold, codes->items, codes->len, prefixes);
    C
    assert_includes header, "typedef struct {\n  nk_unfold_prefix_t* items;\n  size_t len;\n  size_t cap;\n} ink_unfold_prefix_array_t;"
    assert_includes c, <<~C
      nk_fold_classes_t classes = {0};
        err = nk_encoding_fold_classes(enc, NK_CHARSET_COMPAT, *case_fold, cache, &classes);
        if (err != NK_SUCCESS) {
          ink_compiler_throw(compiler, err);
        }
        encoding_fold_classes = ink_u32_array_view(compiler, arena, classes.elements, classes.len);
    C
    assert_includes header, "  result->items = (uint32_t*)items;\n  result->len = len;\n  result->cap = len;\n  return result;\n"
    assert_includes c, <<~C
      size_t cap = 4;
        ink_u8_array_t* bytes = NULL;
        bytes = ink_u8_array_new_capacity(compiler, arena, cap);
        nk_encode_t result = nk_scheme_encode(scheme, code, bytes->items, cap);
        bytes->len = result.written < cap ? result.written : cap;
    C
  end

  def test_errors_of_the_c_api_and_their_rescue
    header, c = translate(<<~RUBY)
      #: (C::Encoding enc, String name, usize offset) -> C::prop_name_t
      def prop(enc, name, offset)
        C.encoding_prop_name_lookup(enc, C::CHARSET_COMPAT, name)
      rescue C::Error => e
        raise PatternError.new(e.code, offset, name.bytesize)
      end

      #: (C::Encoding enc, String name, Array[u32] found) -> void
      def note(enc, name, found)
        prop = C.encoding_prop_name_lookup(enc, C::CHARSET_CONSISTENT, name)
        found << 1 if prop[:kind] == C::PROP_NAME_STRING
      rescue Naraku::C::Error
        found << 0
      end

      #: (C::Encoding enc, C::EncodingCache cache, C::char_prop_t prop) -> Array[C::range]
      def ranges(enc, cache, prop) = C.encoding_prop_ranges(enc, C::CHARSET_COMPAT, prop, cache)

      #: (C::Encoding enc, C::EncodingCache cache, C::string_prop_t prop) -> Array[Array[u32]]
      def strings(enc, cache, prop) = C.encoding_string_prop_strings(enc, C::CHARSET_COMPAT, prop, cache)

      #: (C::Encoding enc, C::EncodingCache cache, C::char_prop_t prop) -> usize
      def count(enc, cache, prop) = ranges(enc, cache, prop).size

      #: () -> bool
      def cache_made
        cache = C.encoding_cache_new
        return false unless cache

        C.encoding_cache_free(cache)
        true
      end
    RUBY
    assert_includes c, <<~C
      nk_prop_name_t encoding_prop_name_lookup = (nk_prop_name_t){0};
        err = nk_encoding_prop_name_lookup(enc, NK_CHARSET_COMPAT, name->items, name->len, &encoding_prop_name_lookup);
        if (err != NK_SUCCESS) {
          nk_error_t e = err;
          ink_compiler_error(compiler, e, offset, name->len);
        }
        return encoding_prop_name_lookup;
    C
    assert_includes c, <<~C
      nk_prop_name_t prop = (nk_prop_name_t){0};
        err = nk_encoding_prop_name_lookup(enc, NK_CHARSET_CONSISTENT, name->items, name->len, &prop);
        if (err != NK_SUCCESS) {
          ink_u32_array_push(compiler, arena, found, 0);
          return;
        }
        if (prop.kind == NK_PROP_NAME_STRING) {
    C
    refute_includes header, '} nk_range_t;'
    assert_includes header, "typedef struct {\n  nk_range_t* items;\n  size_t len;\n  size_t cap;\n} ink_range_array_t;"
    assert_includes c, <<~C
      nk_ranges_t ranges = {0};
        err = nk_encoding_prop_ranges(enc, NK_CHARSET_COMPAT, prop, cache, &ranges);
        if (err != NK_SUCCESS) {
          ink_compiler_throw(compiler, err);
        }
        encoding_prop_ranges = ink_range_array_view(compiler, arena, ranges.ranges, ranges.len);
        return encoding_prop_ranges;
    C
    assert_includes c, 'encoding_string_prop_strings = ink_u32_array_array_of_strings(compiler, arena, strings);'
    assert_includes header, 'ink_u32_array_t* string = ink_u32_array_from(compiler, arena, &strings.data[i + 1], strings.data[i]);'
    assert_includes c, "ink_range_array_t* ranges = ink_sample_ranges(compiler, scratch, enc, cache, prop);\n  returned = ranges->len;\n"
    assert_includes c, "nk_encoding_cache_t* cache = nk_encoding_cache_new();\n  if (cache == NULL) {\n    return false;\n"
  end

  def test_views_of_bytes_and_fixed_arrays_of_fields
    _, c = translate(<<~RUBY)
      #: (C::scheme_t scheme, String s, usize i, usize n) -> u8
      def length(scheme, s, i, n) = C.scheme_next(scheme, s.byteslice(i, n))[:len]

      #: (C::Encoding enc, String name) -> Array[u32]
      def char_name(enc, name)
        C.encoding_char_name_lookup(enc, C::CHARSET_COMPAT, name)[:codes]
      end
    RUBY
    assert_includes c, <<~C
      INK_ASSERT(i <= s->len);
        INK_ASSERT(n <= s->len - i);
        return nk_scheme_next(scheme, ink_u8_array_at(s, i), n).len;
    C
    assert_includes c, 'return ink_u32_array_from(compiler, arena, encoding_char_name_lookup.codes, encoding_char_name_lookup.codes_len);'
  end

  def test_views_of_the_items_that_fields_point_to
    _, c = translate(<<~RUBY)
      #: (Array[Internal::flat_node_t] nodes, usize i) -> u32
      def first_num(nodes, i)
        node = nodes[i]
        nums = node[:capture_nums]
        nums.empty? ? 0 : nums[0]
      end
    RUBY
    assert_includes c, "  ink_u32_array_t capture_nums_view;\n"
    assert_includes c, "const ink_flat_node_t* node = &nodes->items[i];\n"
    assert_includes c, 'capture_nums_view = (ink_u32_array_t){.items = (uint32_t*)node->capture_nums, ' \
                       '.len = node->capture_nums_len, .cap = node->capture_nums_len};'
    _, c = translate(<<~RUBY)
      #: (Internal::flat_node_t node) -> String
      def buf(node) = node[:buf]

      #: (Array[Internal::flat_node_t] nodes, usize i) -> Array[String]
      def bufs(nodes, i)
        node = nodes[i]
        kept = [] #: Array[String]
        kept << node[:buf]
        kept
      end
    RUBY
    assert_includes c, 'return ink_u8_array_view(compiler, arena, node->buf, node->buf_len);'
    assert_includes c, 'ink_u8_array_t* buf = ink_u8_array_view(compiler, arena, node->buf, node->buf_len);'
  end

  def test_enums_of_the_enums_of_the_c_api
    declarations = <<~RUBY
      # @rbs!
      #   # @kikyo c_enum: ink_opcode_t
      #   type op = :match | :jump | :push
    RUBY
    header, c = translate(<<~RUBY, declarations:)
      #: (bool back) -> op
      def op(back) = back ? :jump : :push

      #: (op x) -> bool
      def jump?(x) = x == :jump
    RUBY
    refute_includes header, 'typedef enum'
    assert_includes header, "ink_opcode_t ink_sample_op(bool back);\n"
    assert_includes c, 'return back ? INK_OP_JUMP : INK_OP_PUSH;'
    assert_includes c, 'return x == INK_OP_JUMP;'
    error = assert_raises(Kikyo::Error) do
      translate("#: () -> op\ndef op = :jump\n", declarations: declarations.sub(':push', ':pop'))
    end
    assert_includes error.message, ':pop of Naraku::Compiler::Sample::op has no enumerator INK_OP_POP of ink_opcode_t'

    fixture = "\n# @kikyo c_header: ../kikyo/test/fixtures/opcodes.h, c_prefix: fx\nmodule Fixture\nend\n"
    _, c = translate(<<~RUBY, declarations: declarations + fixture)
      #: (op x) -> usize
      def units(x) = Fixture.units(Fixture.inverse(x)) + Fixture.units(:jump)
    RUBY
    assert_includes c, 'return fx_units(fx_inverse(x)) + fx_units(INK_OP_JUMP);'
  end

  def test_optional_enums
    body = <<~RUBY
      #: (usize n) -> op?
      def op_of(n)
        case n
        when 0 then :match
        when 1 then :jump
        end
      end

      #: (usize n) -> bool
      def jump?(n)
        op = op_of(n)
        return false if op.nil?

        op == :jump
      end
    RUBY
    header, c = translate(body, declarations: "# @rbs!\n#   type op = :match | :jump | :push\n")
    assert_includes header, "ink_sample_op_t ink_sample_op_of(size_t n);\n"
    assert_includes c, 'return (ink_sample_op_t)3;'
    assert_includes c, 'if (op == (ink_sample_op_t)3) {'

    header, c = translate(body, declarations: "# @rbs!\n#   # @kikyo c_enum: ink_opcode_t\n#   type op = :match | :jump\n")
    none = Integer(c[/return \(ink_opcode_t\)(\d+);/, 1])
    assert_operator none, :>, 0
    assert_includes header, "ink_opcode_t ink_sample_op_of(size_t n);\n"
    assert_includes c, "if (op == (ink_opcode_t)#{none}) {"

    fixture = "\n# @kikyo c_header: ../kikyo/test/fixtures/opcodes.h, c_prefix: fx\nmodule Fixture\nend\n"
    error = assert_raises(Kikyo::Error) do
      translate("#: () -> wide\ndef wide = :first\n",
                declarations: "# @rbs!\n#   # @kikyo c_enum: fx_wide_t\n#   type wide = :first | :last\n#{fixture}")
    end
    assert_includes error.message, 'fx_wide_t has no value for nil above its enumerators within int'
  end

  def test_integer_types_of_the_enums_of_the_c_api
    _, c = translate(<<~RUBY)
      #: (Internal::flat_node_t node) -> bool
      def char_class_with_sets?(node)
        flags = node[:flags]
        node[:type] == C::NODE_TYPE_CHAR_CLASS && flags.anybits?(Internal::FLAT_NODE_FLAG_CLASS_SETS) &&
          flags.allbits?(Internal::FLAT_NODE_FLAG_IGNORE_CASE | Internal::FLAT_NODE_FLAG_STRING_ESCAPES) &&
          !flags.zero?
      end
    RUBY
    assert_includes c, 'ink_flat_node_flag_set_t flags = node->flags;'
    assert_includes c, 'return node->type == NK_NODE_TYPE_CHAR_CLASS && (flags & INK_FLAT_NODE_FLAG_CLASS_SETS) != 0 &&'
    assert_includes c, '(flags & (ink_flat_node_flag_set_t)(INK_FLAT_NODE_FLAG_IGNORE_CASE | INK_FLAT_NODE_FLAG_STRING_ESCAPES)) == ' \
                       '(ink_flat_node_flag_set_t)(INK_FLAT_NODE_FLAG_IGNORE_CASE | INK_FLAT_NODE_FLAG_STRING_ESCAPES) &&'
    assert_includes c, '!(flags == 0);'
    error = assert_raises(Kikyo::Error) { translate(<<~RUBY) }
      #: (Internal::flat_node_t node) -> usize
      def width(node) = node[:flags].bit_length
    RUBY
    assert_match(/bit_length of Naraku::Internal::flat_node_flag_set_t, a set of the C API/, error.message)
    error = assert_raises(Kikyo::Error) { translate(<<~RUBY) }
      #: (Internal::flat_node_t node) -> bool
      def literal?(node) = node[:type] == Internal::FLAT_NODE_FLAG_IGNORE_CASE
    RUBY
    assert_match(/Internal::flat_node_flag_set_t/, error.message)
  end

  def test_raise_of_a_pattern_error
    _, c = translate(<<~RUBY)
      #: (usize offset) -> void
      def fail_at(offset)
        raise PatternError.new(C::ERR_COMPLEMENT_OF_STRINGS, offset, 1)
      end
    RUBY
    assert_includes c, "ink_compiler_error(compiler, NK_ERR_COMPLEMENT_OF_STRINGS, offset, 1);\n}"
  end

  def test_ranges_of_the_c_api_made
    header, c = translate(<<~RUBY)
      #: (Array[C::range] ranges, u32 code) -> Array[C::range]
      def added(ranges, code)
        result = [code..code] #: Array[C::range]
        ranges.each { result << (it.first..(it.last + 1)) }
        result
      end
    RUBY
    refute_includes header, '} nk_range_t;'
    assert_includes c, 'ink_range_array_push(compiler, arena, result, (nk_range_t){.first = code, .last = code});'
    assert_includes c, <<~C
      nk_range_t item = ranges->items[i];
          INK_ASSERT((int64_t)item.last + 1 <= UINT32_MAX);
          ink_range_array_room(compiler, arena, result);
          result->items[result->len] = (nk_range_t){.first = item.first, .last = (uint32_t)((int64_t)item.last + 1)};
          result->len++;
    C
  end

  def test_returning_the_array_after_push
    _, c = translate(<<~RUBY)
      #: (Array[u32] items, u32 item) -> Array[u32]
      def append(items, item) = items << item
    RUBY
    assert_includes c, "ink_u32_array_push(compiler, arena, items, item);\n  return items;"
  end

  def test_a_struct_pushed_in_place
    _, c = translate(<<~RUBY, declarations: "# @rbs!\n#   # @kikyo fields: low high\n#   type span = [usize, usize]\n")
      #: (Array[span] spans, usize low) -> void
      def add(spans, low)
        spans << [low, spans.size]
        spans << [low, last_high(spans)]
      end

      #: (Array[span] spans) -> usize
      def last_high(spans) = spans.empty? ? 0 : spans.last[1]
    RUBY
    assert_includes c, <<~C
      ink_sample_span_array_room(compiler, arena, spans);
        spans->items[spans->len] = (ink_sample_span_t){.low = low, .high = spans->len};
        spans->len++;
    C
    assert_includes c, "    spans,\n    (ink_sample_span_t){.low = low, .high = ink_sample_last_high(spans)}\n  );\n"
  end

  def test_raise_of_an_error_of_the_c_api
    _, c = translate(<<~RUBY)
      #: (C::case_fold_t case_fold) -> u32
      def checked(case_fold)
        raise C::Error.from_code(C::ERR_INVALID_CASE_FOLD) unless C.case_fold_valid(case_fold)

        1
      end
    RUBY
    assert_includes c, "if (!nk_case_fold_valid(*case_fold)) {\n    ink_compiler_throw(compiler, NK_ERR_INVALID_CASE_FOLD);\n  }"
  end

  EXCEPTIONS = "class Failed < StandardError; end\nclass Big < Failed; end\n"

  def test_exception_classes_raised_and_rescued
    header, c = translate(<<~RUBY, declarations: EXCEPTIONS)
      #: (u32 x) -> u32
      def check(x)
        raise Big, 'too big' if x > 10
        raise Failed if x.zero?

        x
      end

      #: (u32 x) -> u32
      def checked(x)
        y = check(x)
        y + 1
      rescue Big
        10
      rescue Failed
        0
      end

      #: (u32 x) -> u32
      def only_big(x) = check(x)

      #: (u32 x, Array[u32] out) -> void
      def note(x, out)
        out << only_big(x)
      rescue Failed
        out << 0
      end
    RUBY
    assert_includes header, <<~C
      /**
       * The error code of `raise Sample::Failed`.
       */
      #define INK_SAMPLE_FAILED ((nk_error_t)(INK_COMPILER_EXCEPTIONS + 0))

      /**
       * The error code of `raise Sample::Big`.
       */
      #define INK_SAMPLE_BIG ((nk_error_t)(INK_COMPILER_EXCEPTIONS + 1))

      // The codes of the exception classes are those of the internal errors.
      typedef char ink_compiler_exceptions_check_t[INK_COMPILER_EXCEPTIONS + 2 <= 200 ? 1 : -1];
    C
    assert_includes c, "  if (x > 10) {\n    ink_compiler_throw(compiler, INK_SAMPLE_BIG);\n  }\n  " \
                       "if (x == 0) {\n    ink_compiler_throw(compiler, INK_SAMPLE_FAILED);\n  }\n"
    assert_includes c, <<~C
      typedef struct {
        ink_arena_t* arena;
        uint32_t x;
        uint32_t result;
      } ink_sample_checked_rescued_t;

      static void ink_sample_checked_rescued(ink_compiler_t* compiler, void* context) {
        ink_sample_checked_rescued_t* rescued = (ink_sample_checked_rescued_t*)context;
        rescued->result = ink_sample_checked_body(compiler, rescued->arena, rescued->x);
      }

      uint32_t ink_sample_checked(ink_compiler_t* compiler, ink_arena_t* arena, uint32_t x) {
        nk_error_t err;
        ink_sample_checked_rescued_t rescued = (ink_sample_checked_rescued_t){.arena = arena, .x = x};
        err = ink_compiler_run(compiler, ink_sample_checked_rescued, &rescued);
        if (err == NK_SUCCESS) {
          return rescued.result;
        }
        if (err == INK_SAMPLE_BIG) {
          return 10;
        }
        if (err == INK_SAMPLE_FAILED) {
          return 0;
        }
        ink_compiler_throw(compiler, err);
      }
    C
    assert_includes c, <<~C
      void ink_sample_note(ink_compiler_t* compiler, ink_arena_t* arena, uint32_t x, ink_u32_array_t* out) {
        nk_error_t err;
        ink_sample_note_rescued_t rescued = (ink_sample_note_rescued_t){.arena = arena, .x = x, .out = out};
        err = ink_compiler_run(compiler, ink_sample_note_rescued, &rescued);
        if (err == NK_SUCCESS) {
          return;
        }
        if (err == INK_SAMPLE_FAILED || err == INK_SAMPLE_BIG) {
          ink_u32_array_push(compiler, arena, out, 0);
          return;
        }
        ink_compiler_throw(compiler, err);
      }
    C
    assert_includes c, 'static uint32_t ink_sample_checked_body(ink_compiler_t* compiler, ink_arena_t* arena, uint32_t x);'
  end

  def test_scratch_arenas_in_frames_before_a_rescue
    _, c = translate(<<~RUBY, declarations: EXCEPTIONS)
      #: (u32 x) -> u32
      def check(x)
        raise Failed if x.zero?

        x
      end

      #: (Array[u32] a) -> usize
      def counted(a)
        t = a.dup
        t << check(t[0])
        t.size
      end

      #: (Array[u32] a) -> usize
      def safe(a)
        counted(a)
      rescue Failed
        0
      end

      #: (Array[u32] a) -> usize
      def unsafe(a) = counted(a.dup)
    RUBY
    assert_includes c, <<~C
      size_t ink_sample_counted(ink_compiler_t* compiler, ink_arena_t* arena, ink_u32_array_t* a) {
        ink_arena_t* scratch = ink_compiler_scratch(compiler, arena);
        ink_compiler_frame_t scratch_frame;
        ink_compiler_enter(compiler, &scratch_frame, scratch);
        size_t returned = 0;
        ink_u32_array_t* t = ink_u32_array_dup(compiler, scratch, a);
        uint32_t check = ink_sample_check(compiler, arena, t->items[0]);
        ink_u32_array_push(compiler, scratch, t, check);
        returned = t->len;
        ink_compiler_leave(compiler, &scratch_frame);
        return returned;
      }
    C
    assert_includes c, "ink_arena_mark_t scratch_mark = ink_arena_mark(scratch);\n  size_t returned = 0;\n  " \
                       "ink_u32_array_t* copy = ink_u32_array_dup(compiler, scratch, a);\n"
  end

  def test_errors_of_exception_classes
    raises = "#: (u32 x) -> u32\ndef check(x)\n  raise Big if x > 10\n\n  x\nend\n"
    {
      "#: (u32 x) -> u32\ndef f(x)\n  raise Failed.new if x.zero?\n\n  x\nend\n" =>
        [3, 'an exception class is raised as raise Failed (or with a message), not by new'],
      "#: (u32 x) -> u32\ndef f(x)\n  raise Failed, \"x \#{x}\" if x.zero?\n\n  x\nend\n" =>
        [3, 'raise Failed takes a string literal as its message, or none'],
      "#{raises}#: (u32 x) -> u32\ndef f(x)\n  check(x)\nrescue Big\n  0\nelse\n  1\nend\n" =>
        [12, 'a rescue of the subset has no else'],
      "#{raises}#: (u32 x) -> u32\ndef f(x)\n  check(x)\nrescue Big\n  0\nensure\n  x\nend\n" =>
        [12, 'ensure is out of the subset'],
      "#{raises}#: (u32 x) -> u32\ndef f(x)\n  check(x)\nrescue Big => e\n  0\nend\n" =>
        [10, 'a rescue of exception classes names them, and takes no variable'],
      "#{raises}#: (u32 x) -> u32\ndef f(x)\n  check(x)\nrescue ArgumentError\n  0\nend\n" =>
        [10, 'of the exception classes of the translated files (not ArgumentError)'],
      "#{raises}#: (u32 x) -> u32\ndef f(x)\n  check(x)\nrescue Big\n  0\nrescue Failed\n  1\nend\n" =>
        [12, 'f rescues Failed, but its statements before rescue raise none of it'],
      "#{raises}#: (u32 x) -> u32\ndef g(x)\n  check(x)\nrescue Failed\n  0\nend\n" \
      "#: (u32 x) -> u32\ndef f(x)\n  g(x)\nrescue Big\n  0\nend\n" =>
        [16, 'f rescues Big, but its statements before rescue raise none of it'],
    }.each do |body, (line, message)|
      error = assert_raises(Kikyo::Error, body) { translate(body, declarations: EXCEPTIONS) }
      assert error.message.start_with?("#{PATH}:#{FIRST_LINE + EXCEPTIONS.lines.size + line}: "),
             "#{body}: #{error.message}"
      assert_includes error.message, message, body
    end
    {
      "class Odd < ArgumentError; end\n" => 'unknown superclass ArgumentError',
      "class Late < Later; end\nclass Later < StandardError; end\n" =>
        'unknown superclass Later',
      "class Full < StandardError\n  X = 1\nend\n" => 'the exception class Naraku::Compiler::Sample::Full has no body',
    }.each do |declarations, message|
      error = assert_raises(Kikyo::Error, declarations) { translate("#: () -> u32\ndef f = 0\n", declarations:) }
      assert error.message.start_with?("#{PATH}:#{FIRST_LINE - 1}: "), "#{declarations}: #{error.message}"
      assert_includes error.message, message, declarations
    end
  end

  # A chain of `&&` too long for its line is broken after the operators, and
  # aligned with its first operand, as clang-format does.
  def test_a_chain_too_long_for_its_line
    _, c = translate(<<~RUBY)
      #: (u32 first_code_of_the_range, u32 last_code_of_the_range, u32 code_that_is_read) -> bool
      def inside_and_odd(first_code_of_the_range, last_code_of_the_range, code_that_is_read)
        first_code_of_the_range <= code_that_is_read && code_that_is_read <= last_code_of_the_range && code_that_is_read.odd?
      end
    RUBY
    assert_includes c, <<~C
      return first_code_of_the_range <= code_that_is_read && code_that_is_read <= last_code_of_the_range &&
               code_that_is_read % 2 != 0;
    C
  end

  # A comparison of comparisons has them in parentheses, as GCC wants them.
  def test_a_comparison_of_comparisons
    _, c = translate(<<~RUBY)
      #: (u32 code, u32 limit) -> bool
      def odd_below(code, limit) = code.odd? == (code < limit)
    RUBY
    assert_includes c, 'return (code % 2 != 0) == (code < limit);'
  end

  def test_signed_and_unsigned_comparisons
    _, c = translate(<<~RUBY)
      #: (i32 a, u32 b) -> bool
      def less(a, b) = a < b

      #: (i32 a, u32 b) -> bool
      def equal(a, b) = b == a

      #: (u32 b) -> bool
      def above_minus_one(b) = b > -1
    RUBY
    assert_includes c, 'return (int64_t)a < (int64_t)b;'
    assert_includes c, 'return (int64_t)b == (int64_t)a;'
    assert_includes c, 'return (int64_t)b > (int64_t)-1;'
  end

  def test_chained_array_write
    _, c = translate(<<~RUBY)
      #: (i64 x) -> i64
      def half(x) = x / 2

      #: (Array[i64] a, usize i, i64 x) -> i64
      def write(a, i, x)
        result = a[i] = half(x)
        result
      end
    RUBY
    assert_includes c, '-1 - ((-1 - (int64_t)x) >> 1)'
    assert_equal 1, c.scan('ink_sample_half(x)').size
    assert_includes c, 'items->items[index] = assigned;'
  end

  def test_nested_field_assignment_in_a_ternary
    _, c = translate(<<~RUBY)
      class Clock
        # @rbs @target: u32
        # @rbs @irq: u32

        #: (bool masked) -> u32
        def schedule(masked)
          @irq = masked ? 100 : @target = 0
        end
      end
    RUBY
    assert_match(/if .*masked.*self->irq = 100;.*else.*self->target = 0;.*self->irq = self->target;.*return self->irq;/m, c)
  end

  def test_signed_shifts_and_xor
    _, c = translate(<<~RUBY)
      #: (i32 x) -> i64
      def scale(x) = x << 15

      #: (i64 x) -> i64
      def unscale(x) = x >> 15

      #: (i64 x, u32 y) -> i64
      def flip(x, y) = x ^ y

      #: (i32 x, u32 y) -> i64
      def combine(x, y) = x | y
    RUBY
    assert_includes c, '(int64_t)x * (INT64_C(1) << 15)'
    assert_includes c, '-1 - ((-1 - (int64_t)x) >> 15)'
    assert_includes c, '(int64_t)x ^ (int64_t)y'
    assert_includes c, '(int64_t)x | (int64_t)y'
  end

  def test_arithmetic_orders_calls_to_the_same_receiver
    _, c = translate(<<~RUBY)
      #: () -> u8
      def read = 1

      #: () -> u32
      def word = read + 256 * read
    RUBY
    assert_equal 2, c.scan('ink_sample_read()').size
    assert_match(/uint8_t value = ink_sample_read\(\);.*return .*value.*ink_sample_read\(\)/m, c)
  end

  def test_post_test_loops
    _, c = translate(<<~RUBY)
      #: (u32 x) -> u32
      def count(x)
        begin
          x += 1
          n = x
          next if x == 1
        end while n < 3
        begin
          x += 1
        end until x[0] == 1
        x
      end
    RUBY
    assert_includes c, 'do {'
    assert_includes c, 'continue;'
    assert_includes c, '} while (n < 3);'
    assert_equal 2, c.scan('} while (').length
    assert_match(/uint32_t n = 0;.*do \{/m, c)
  end

  def test_post_test_condition_with_temporaries
    _, c = translate(<<~RUBY)
      #: (u32 x, i64 bit) -> u32
      def scan(x, bit)
        begin
          x += 1
          next if x == 1
        end while x[bit] == 1
        x
      end
    RUBY
    assert_match(/for \(bool first = true;; first = false\).*if \(!first\).*uint64_t word.*break;.*continue;/m, c)
  end

  def test_multiple_assignment_infers_new_locals_after_checking_all_values
    _, c = translate(<<~RUBY)
      #: (u32 n, bool flag) -> u32
      def choose(n, flag)
        old, enabled, n = n, flag, 0
        enabled ? old : n
      end
    RUBY
    assert_includes c, 'uint32_t old = 0;'
    assert_includes c, 'bool enabled = false;'
    assert_includes c, 'return enabled ? old : n;'
    error = assert_raises(Kikyo::Error) do
      translate("#: (u32 n) -> u32\ndef read(n)\n  x, y = n, x\n  y\nend")
    end
    assert_match(/read before it is written/, error.message)
  end

  def test_a_multiple_assignment_saves_its_array_and_index_before_the_values
    _, c = translate(<<~RUBY)
      #: (Array[u32] a, usize i) -> void
      def assign(a, i)
        i, a[i] = 1, 2
      end
    RUBY
    assert_includes c, <<~C
      void ink_sample_assign(ink_u32_array_t* a, size_t i) {
        ink_u32_array_t* array = a;
        size_t index = i;
        size_t value = 1;
        uint32_t value_2 = 2;
        i = value;
        array->items[index] = value_2;
      }
    C
  end

  def test_a_comment_of_a_tuple_assigned_to_locals
    _, c = translate(<<~RUBY)
      #: (code_range r) -> u32
      def width(r)
        # The ends of the range.
        first, last = r
        last - first
      end
    RUBY
    assert_equal 1, c.scan('// The ends of the range.').size, c
  end

  def test_keywords_of_c_and_choices_of_locals
    _, c = translate(<<~RUBY)
      #: (Array[u32] a) -> usize
      def goto(a) = (a << 1).size

      #: (Array[u32] a) -> usize
      def twice(a) = goto(a) * 2

      #: (u32 x, bool b) -> u32
      def pick(x, b) = b ? x : 0
    RUBY
    assert_includes c, "  size_t goto_ = ink_sample_goto(compiler, arena, a);\n"
    assert_includes c, '  return b ? x : 0;'
  end

  def test_explicit_writer_method
    _, c = translate(<<~RUBY)
      class Clock
        # @rbs @limit: u32

        #: (u32 time) -> void
        def limit=(time)
          @limit = time if time < @limit
        end
      end

      #: (Clock clock) -> void
      def stop(clock)
        clock.limit = 0
      end
    RUBY
    assert_includes c, 'ink_sample_clock_set_limit(clock, 0);'
  end

  def test_field_with_an_array_of_instances
    header, c = translate(<<~RUBY)
      class Bank
        # @rbs @items: Array[Item]

        #: (usize index) -> u32
        def read(index) = @items[index].code
      end

      class Item
        attr_reader :code #: u32
      end
    RUBY
    assert_includes header, 'typedef struct ink_sample_item_t ink_sample_item_t;'
    assert_includes header, 'ink_sample_item_t** items;'
    assert_includes c, 'self->items->items[index]->code'
  end

  def test_nested_arrays_of_tuples_with_instance_references
    header, = translate(<<~RUBY)
      class Table
        # @rbs!
        #   # @kikyo fields: offset entries
        #   type row = [u32, Array[Item]?]

        # @rbs @banks: Array[Array[row]]

        #: (usize bank, usize i) -> row
        def read(bank, i) = @banks[bank][i]
      end

      class Item
        attr_reader :code #: u32
      end
    RUBY
    assert_includes header, 'ink_sample_item_t** items;'
    assert_includes header, 'ink_sample_table_row_array_array_t* banks;'
  end

  def test_instances_of_the_translated_classes
    header, c = translate(<<~RUBY)
      class Counter
        attr_reader :count #: u32

        # @rbs @step: u32

        #: (u32 count) -> void
        def initialize(count)
          @count = count
          @step = 1
        end

        #: (u32 x) -> bool
        def above?(x) = @count > x + @step
      end

      #: (Counter counter, C::node_type_t type) -> bool
      def check(counter, type) = type == C::NODE_TYPE_LITERAL && counter.above?(counter.count)
    RUBY
    assert_includes header, "typedef struct {\n  uint32_t count;\n  uint32_t step;\n} ink_sample_counter_t;"
    assert_includes c, "bool ink_sample_check(ink_sample_counter_t* counter, nk_node_type_t type) {\n  " \
                       'return type == NK_NODE_TYPE_LITERAL && ink_sample_counter_above(counter, counter->count);'
  end

  def test_sets_of_bits
    header, c = translate(<<~RUBY, declarations: <<~TYPES)
      LOW = (1 << 64) - 1 #: bits
      HIGH = LOW << 64 #: bits

      #: (bits set, u32 code) -> bool
      def check(set, code)
        bits = 0 #: bits
        bits |= 1 << code
        bits = (bits ^ HIGH) >> 3
        !(set & bits).zero? && set.anybits?(LOW)
      end
    RUBY
      # @rbs!
      #   # @kikyo bits: 130
      #   type bits = Integer
    TYPES
    assert_includes header, "typedef struct {\n  uint64_t words[3];\n} ink_sample_bits_t;"
    assert_includes header, '#define INK_SAMPLE_HIGH ((ink_sample_bits_t){{0, UINT64_MAX, 0}})'
    assert_includes header, "static inline ink_sample_bits_t ink_sample_bits_bit(size_t index) {\n  INK_ASSERT(index < 130);"
    assert_includes c, <<~C
      bool ink_sample_check(ink_sample_bits_t set, uint32_t code) {
        ink_sample_bits_t bits = (ink_sample_bits_t){{0}};
        bits = ink_sample_bits_or(bits, ink_sample_bits_bit(code));
        bits = ink_sample_bits_shift_right(ink_sample_bits_xor(bits, INK_SAMPLE_HIGH), 3);
        return !ink_sample_bits_zero_bits(ink_sample_bits_and(set, bits)) && ink_sample_bits_any_bits(set, INK_SAMPLE_LOW);
      }
    C
  end

  def test_sets_of_bits_to_the_c_api
    _, c = translate(<<~RUBY, declarations: <<~TYPES)
      #: (bits a, bits b) -> String
      def table(a, b) = Internal.peek_table(a, a | b)
    RUBY
      # @rbs!
      #   # @kikyo bits: 130
      #   type bits = Integer
    TYPES
    assert_includes c, <<~C
      ink_sample_bits_t bits = ink_sample_bits_or(a, b);
        ink_u8_array_t* peek_table = NULL;
        uint8_t table[INK_PEEK_TABLE_LEN];
        size_t count = ink_peek_table(a.words, 3, bits.words, 3, table);
        INK_ASSERT(count <= INK_PEEK_TABLE_LEN);
        peek_table = ink_u8_array_from(compiler, arena, table, count);
    C
  end

  def test_tests_of_a_single_bit
    header, c = translate(<<~RUBY, declarations: <<~TYPES)
      #: (bits set, u32 code) -> bool
      def check(set, code) = set.anybits?(1 << code) && set.nobits?(1 << 2) && set.allbits?(1 << 3)
    RUBY
      # @rbs!
      #   # @kikyo bits: 130
      #   type bits = Integer
    TYPES
    assert_includes header, "static inline bool ink_sample_bits_has_bit(ink_sample_bits_t bits, size_t index) {\n  " \
                            "INK_ASSERT(index < 130);\n  return ((bits.words[index / 64] >> (index % 64)) & 1) != 0;\n}"
    assert_includes c, 'return ink_sample_bits_has_bit(set, code) && !ink_sample_bits_has_bit(set, 2) && ' \
                       'ink_sample_bits_has_bit(set, 3);'
  end

  def test_optional_sets_of_bits
    types = "# @rbs!\n#   # @kikyo bits: 130\n#   type bits = Integer\n"
    _, c = translate(<<~RUBY, declarations: types)
      FULL = (1 << 130) - 1 #: bits

      #: (bits set, usize n) -> bits?
      def flipped(set, n)
        return nil if n.zero?

        (set ^ FULL) | (1 << 129)
      end

      #: (bits set, usize n) -> bool
      def flips?(set, n)
        flipped = flipped(set, n)
        !flipped.nil?
      end
    RUBY
    none = '(ink_sample_bits_t){{0, 0, UINT64_C(1) << 2}}'
    assert_includes c, "return #{none};"
    assert_includes c, "return !ink_sample_bits_equal(flipped, #{none});"
    assert_includes c, 'return ink_sample_bits_or(ink_sample_bits_xor(set, INK_SAMPLE_FULL), ink_sample_bits_bit(129));'

    error = assert_raises(Kikyo::Error) { translate("#: (bits set) -> bits\ndef flip(set) = ~set\n", declarations: types) }
    assert_match(/~/, error.message)
    error = assert_raises(Kikyo::Error) do
      translate("#: () -> bits?\ndef none = nil\n", declarations: "# @rbs!\n#   # @kikyo bits: 128\n#   type bits = Integer\n")
    end
    assert_includes error.message, 'a type out of the subset: bits? (nil of Naraku::Compiler::Sample::bits)'
  end

  def test_hashes_keyed_by_sets_of_bits
    header, = translate(<<~RUBY, declarations: <<~TYPES)
      #: (Hash[pair, u32] counts, bits a, bits b) -> u32
      def count(counts, a, b) = counts[[a, b]] ||= 1
    RUBY
      # @rbs!
      #   # @kikyo bits: 130
      #   type bits = Integer
      #
      #   # @kikyo fields: first second
      #   type pair = [bits, bits]
    TYPES
    assert_includes header, <<~C
      static inline uint64_t ink_sample_bits_hash(uint64_t hash, ink_sample_bits_t value) {
        for (size_t i = 0; i < 3; i++) {
          hash = ink_compiler_hash_mix(hash, value.words[i]);
        }
        return hash;
      }
    C
    assert_includes header, 'return ink_sample_bits_equal(left.first, right.first) && ink_sample_bits_equal(left.second, right.second);'
    assert_equal 1, header.scan('static inline bool ink_sample_bits_equal(').size
  end

  def test_integer_table_constants
    header, c = translate(<<~RUBY)
      SCALE = 12 #: u32
      TICKS = [1, 3, 5].map { |n| n * SCALE } #: Array[u32]

      #: (usize index) -> u32
      def ticks(index) = TICKS[index]
    RUBY
    assert_includes header, 'static const uint32_t items[]'
    assert_includes header, 'UINT32_C(12), UINT32_C(36), UINT32_C(60)'
    assert_includes c, 'return INK_SAMPLE_TICKS(index);'
  end

  def test_computed_constants_and_strings
    header, c = translate(<<~'RUBY')
      FRACTION_BITS = 30 #: usize
      ONE = 1 << FRACTION_BITS #: u64
      MIN = 8 * ONE #: u64
      COMMON = " e\"\\\x01" #: String

      #: (u8 byte) -> u64
      def rank(byte)
        COMMON.bytesize.times { |i| return i if COMMON.getbyte(i) == byte }
        MIN / ONE
      end
    RUBY
    assert_includes header, '#define INK_SAMPLE_ONE UINT64_C(1073741824)'
    assert_includes header, '#define INK_SAMPLE_MIN UINT64_C(8589934592)'
    assert_includes header, '#define INK_SAMPLE_COMMON (ink_sample_common_string())'
    assert_includes header, <<~'C'
      static inline ink_u8_array_t* ink_sample_common_string(void) {
        static uint8_t bytes[] = " e\042\134\001";
        static ink_u8_array_t string = {.items = bytes, .len = 5, .cap = 5};
        return &string;
      }
    C
    assert_includes c, <<~C
      for (size_t i = 0, count = INK_SAMPLE_COMMON->len; i < count; i++) {
          if (INK_SAMPLE_COMMON->items[i] == byte) {
            return i;
          }
        }
        return INK_SAMPLE_MIN / INK_SAMPLE_ONE;
    C
  end

  def test_counts_of_bits_divisors_and_sorts_of_arrays
    header, c = translate(<<~RUBY, declarations: <<~TYPES)
      #: (bits set, u64 a, u64 b) -> usize
      def weigh(set, a, b) = set.to_s(2).count('1') + set.bit_length + (a / b)

      #: (Array[Array[u8]] literals) -> bool
      def sorted?(literals) = literals.sort == literals && literals[0] == [1, 2]
    RUBY
      # @rbs!
      #   # @kikyo bits: 130
      #   type bits = Integer
    TYPES
    assert_includes header, 'static inline size_t ink_sample_bits_count(ink_sample_bits_t bits) {'
    assert_includes header, 'static inline size_t ink_sample_bits_bit_length(ink_sample_bits_t bits) {'
    assert_includes header, 'static inline int ink_u8_array_compare(const ink_u8_array_t* left, const ink_u8_array_t* right) {'
    assert_includes c, <<~C
      INK_ASSERT(b != 0);
        INK_ASSERT(ink_sample_bits_count(set) + ink_sample_bits_bit_length(set) <= SIZE_MAX - a / b);
        return ink_sample_bits_count(set) + ink_sample_bits_bit_length(set) + a / b;
    C
    assert_includes c, <<~C
      ink_u8_array_t* item_left = *left;
        ink_u8_array_t* item_right = *right;
        ink_u8_array_t* key_left = item_left;
        ink_u8_array_t* key_right = item_right;
        int order = ink_u8_array_compare(key_left, key_right);
        return order;
    C
    assert_includes c, "#define INK_SORT_ITEM ink_u8_array_t*\n"
    assert_includes c, '  ink_sample_sorted_block_sort(compiler, scratch, sorted->items, sorted->len, NULL);'
    assert_includes c, 'both = ink_u8_array_equal(literals->items[0], array);'
  end

  def test_between
    _, c = translate(<<~RUBY)
      #: (u8 byte) -> bool
      def letter?(byte) = byte.between?(0x61, 0x7A) || !byte.between?(0x30, 0x39)
    RUBY
    assert_includes c, 'return (0x61 <= byte && byte <= 0x7A) || !(0x30 <= byte && byte <= 0x39);'
    error = assert_raises(Kikyo::Error) { translate("#: (u8 byte) -> bool\ndef f(byte) = (byte + 1).between?(1, 2)\n") }
    assert_includes error.message, 'the receiver of between? is a variable'
  end

  def test_bitwise_operations_of_integers_parts_of_arrays_and_new_instances
    _, c = translate(<<~RUBY)
      class Counter
        attr_reader :count #: u32

        #: (u32 count) -> void
        def initialize(count)
          @count = count
        end
      end

      #: (Array[u32] a, u32 x, u32 shift) -> u32
      def mix(a, x, shift)
        part = a[1, 2]
        counter = Counter.new(part.size)
        (x | 0x80) ^ ((counter.count & 0xFF) >> shift)
      end
    RUBY
    assert_includes c, 'ink_u32_array_t* part = ink_u32_array_slice(compiler, scratch, a, 1, 2);'
    assert_includes c, <<~C
      ink_sample_counter_t* counter =
          (ink_sample_counter_t*)ink_compiler_alloc(compiler, scratch, sizeof(ink_sample_counter_t));
        *counter = (ink_sample_counter_t){0};
        INK_ASSERT(part->len <= UINT32_MAX);
        ink_sample_counter_init(counter, (uint32_t)part->len);
        INK_ASSERT(shift < 32);
        returned = (x | 0x80) ^ ((counter->count & 0xFF) >> shift);
    C
  end

  def test_shift_left_of_integers
    _, c = translate(<<~RUBY)
      #: (u64 x, u32 n) -> u64
      def up(x, n) = x << n

      #: (u8 n) -> u32
      def bit(n)
        k = n & 7
        1 << k
      end
    RUBY
    assert_includes c, <<~C
      INK_ASSERT(n < 64);
        INK_ASSERT(x <= UINT64_MAX >> n);
        return x << n;
    C
    assert_includes c, "  return 1 << k;\n"
  end

  def test_bits_tests_of_integers
    _, c = translate(<<~RUBY)
      FLAG = 0x04 #: u32

      #: (u32 flags, u32 mask) -> bool
      def flagged(flags, mask) = flags.anybits?(FLAG) && flags.nobits?(mask)
    RUBY
    assert_includes c, 'return (flags & INK_SAMPLE_FLAG) != 0 && (flags & mask) == 0;'
  end

  def test_a_new_instance_as_the_value_of_a_method
    _, c = translate(<<~RUBY)
      class Counter
        attr_reader :count #: u32

        #: (u32 count) -> void
        def initialize(count)
          @count = count
        end

        #: (u32 count) -> Counter
        def self.of(count)
          Counter.new(count)
        end
      end
    RUBY
    assert_includes c, <<~C
      ink_sample_counter_t* counter =
          (ink_sample_counter_t*)ink_compiler_alloc(compiler, arena, sizeof(ink_sample_counter_t));
        *counter = (ink_sample_counter_t){0};
        ink_sample_counter_init(counter, count);
        return counter;
    C
  end

  def test_writers_of_the_attributes_of_an_instance
    _, c = translate(<<~RUBY)
      class Counter
        attr_accessor :count #: u32
        attr_reader :limit #: u32

        #: (u32 count) -> void
        def initialize(count)
          @count = count
          @limit = count
        end
      end

      #: (Counter counter) -> void
      def reset(counter)
        counter.count = counter.limit
      end
    RUBY
    assert_includes c, 'counter->count = counter->limit;'
    error = assert_raises(Kikyo::Error) { translate(<<~RUBY) }
      class Counter
        attr_reader :count #: u32

        #: (u32 count) -> void
        def initialize(count)
          @count = count
        end
      end

      #: (Counter counter) -> void
      def reset(counter)
        counter.count = 0
      end
    RUBY
    assert_match(/Counter#count= is not a writer of an attribute/, error.message)
  end

  def test_disabled_debug_branch_in_generated_code
    _, c = translate(<<~RUBY)
      #: (Array[u32] codes) -> void
      def record(codes)
        if false
          @logger.debug("debug only")
        else
          codes << 42
        end
      end
    RUBY
    refute_includes c, 'logger'
    assert_includes c, 'ink_u32_array_push(compiler, arena, codes, 42);'
  end

  def test_known_boolean_guard
    _, c = translate(<<~RUBY)
      #: () -> bool
      def enabled? = true

      #: (Array[u32] codes) -> void
      def record(codes)
        if enabled?
          codes << 42
        else
          unknown_debug
        end
      end
    RUBY
    refute_includes c, 'unknown_debug'
    assert_includes c, 'ink_sample_enabled()'
  end

  def test_disabled_branch_from_literal_getter
    source = <<~RUBY
      #: () -> u32
      def level = 0

      #: (Array[u32] codes) -> void
      def record(codes)
        if level >= 2
          debug_only
        else
          codes << 42
        end
      end
    RUBY
    _, c = translate(source)
    refute_includes c, 'debug_only'
    assert_includes c, 'ink_u32_array_push(compiler, arena, codes, 42);'
    error = assert_raises(Kikyo::Error) { translate(source.sub('level = 0', 'level = 2')) }
    assert_includes error.message, 'unknown method debug_only'
  end

  def test_an_elsif_whose_condition_needs_statements
    _, c = translate(<<~RUBY)
      #: (Array[u32] codes, u32 code) -> void
      def add(codes, code)
        if codes.empty?
          codes << code
        elsif codes.dup.include?(code)
          codes << 0
        end
      end
    RUBY
    assert_includes c, "  } else {\n    ink_u32_array_t* copy = ink_u32_array_dup(compiler, scratch, codes);\n"
    assert_includes c, "      ink_u32_array_push(compiler, arena, codes, 0);\n    }\n  }\n  ink_arena_release(scratch, scratch_mark);\n}\n"
  end

  def test_a_field_of_a_struct_of_the_c_api_and_negative_integers
    _, c = translate(<<~RUBY)
      #: (C::case_fold_t case_fold, i32 depth) -> u32
      def locale_of(case_fold, depth)
        locale = case_fold[:locale]
        depth.negative? ? 0 : locale
      end
    RUBY
    assert_includes c, "nk_case_fold_locale_t locale = case_fold->locale;\n"
    assert_includes c, "return depth < 0 ? 0 : locale;\n"
  end

  WRAPPINGS = <<~RUBY
    Wrapped = Data.define(
      :inner #: shape
    )

    # @rbs!
    #   type wrapping = Wrapped | Empty
  RUBY

  def test_a_value_of_a_class_of_a_union
    _, c = translate(<<~RUBY, declarations: "#{SHAPES}\n#{WRAPPINGS}")
      #: (u32 code, bool pair) -> shape
      def shape_of(code, pair)
        return Pair.new(code, code) if pair
        return Empty.new if code.zero?

        Leaf.new(code)
      end

      #: (Array[shape] shapes) -> void
      def add_mark(shapes)
        shapes << Mark.new(1)
      end

      #: (u32 code) -> wrapping
      def wrap(code) = Wrapped.new(Leaf.new(code))
    RUBY
    assert_includes c, 'return (ink_sample_shape_t){.tag = INK_SAMPLE_SHAPE_PAIR, .as.pair.left = code, .as.pair.right = code};'
    assert_includes c, 'return (ink_sample_shape_t){.tag = INK_SAMPLE_SHAPE_EMPTY};'
    assert_includes c, 'return (ink_sample_shape_t){.tag = INK_SAMPLE_SHAPE_LEAF, .as.leaf.code = code};'
    assert_includes c, "(ink_sample_shape_t){.tag = INK_SAMPLE_SHAPE_MARK, .as.mark.code = 1}\n"
    assert_includes c, <<~C
      return (ink_sample_wrapping_t){
          .tag = INK_SAMPLE_WRAPPING_WRAPPED,
          .as.wrapped.inner.tag = INK_SAMPLE_SHAPE_LEAF,
          .as.wrapped.inner.as.leaf.code = code,
        };
    C
  end

  def test_enums_and_structs
    header, c = translate(<<~RUBY, declarations: <<~TYPES)
      Item = Struct.new(
        :kind, #: kind
        :size #: usize
      )

      #: (Item item) -> usize
      def weight(item)
        case item.kind
        when :small then 1
        when :large then item.size
        end
      end

      #: (Array[Item] items, Item first) -> usize
      def total(items, first)
        item = items[0]
        weight(item) + weight(items[1]) + weight(first) + weight(Item.new(:small, 0))
      end

      #: (Item item) -> Item
      def other(item)
        item = Item.new(:large, item.size)
        item
      end
    RUBY
      # @rbs!
      #   type kind = :small | :large
    TYPES
    assert_includes header, "typedef enum {\n  INK_SAMPLE_KIND_SMALL,\n  INK_SAMPLE_KIND_LARGE,\n} ink_sample_kind_t;"
    assert_includes header, "typedef struct {\n  ink_sample_kind_t kind;\n  size_t size;\n} ink_sample_item_t;"
    # A Struct that the method does not assign is a pointer.
    assert_includes c, "size_t ink_sample_weight(const ink_sample_item_t* item) {\n"
    assert_includes c, <<~C
      switch (item->kind) {
          case INK_SAMPLE_KIND_SMALL:
            return 1;
          case INK_SAMPLE_KIND_LARGE:
          default:
            return item->size;
        }
    C
    # A local is passed as it is, and another Struct as a copy.
    assert_includes c, "size_t ink_sample_total(ink_sample_item_array_t* items, const ink_sample_item_t* first) {\n"
    assert_includes c, "  size_t value = ink_sample_weight(&item);\n"
    assert_includes c, "  ink_sample_item_t item_2 = items->items[1];\n"
    assert_includes c, "  size_t value_2 = ink_sample_weight(&item_2);\n"
    assert_includes c, "  size_t value_4 = ink_sample_weight(first);\n"
    assert_includes c, <<~C.gsub(/^/, '  ')
      size_t value_5 = value_3 + value_4;
      ink_sample_item_t item_3 = (ink_sample_item_t){.kind = INK_SAMPLE_KIND_SMALL, .size = 0};
      size_t value_6 = ink_sample_weight(&item_3);
    C
    assert_includes c, "ink_sample_item_t ink_sample_other(ink_sample_item_t item) {\n"
  end

  SHAPES = <<~RUBY
    Leaf = Data.define(
      :code #: u32
    ) do
      def kind = :leaf
    end

    Mark = Data.define(
      :code #: u32
    )

    Pair = Data.define(
      :left, #: u32
      :right #: u32
    )

    Empty = Data.define

    # @rbs!
    #   # A shape.
    #   type shape = Leaf | Mark | Pair | Empty
  RUBY

  def test_unions_of_the_classes_of_data
    header, c = translate(<<~RUBY, declarations: SHAPES)
      #: (shape s) -> u32
      def first(s)
        case s
        when Leaf, Mark then s.code
        when Pair then s.left
        when Empty then 0
        end
      end

      #: (Array[shape?] shapes) -> u64
      def lefts(shapes)
        sum = 0 #: u64
        shapes.each do |s|
          next unless s.is_a?(Pair)

          sum += s.left
        end
        sum
      end
    RUBY
    assert_includes header, "typedef struct {\n  uint32_t left;\n  uint32_t right;\n} ink_sample_pair_t;"
    refute_includes header, 'ink_sample_empty_t'
    assert_includes header, "typedef enum {\n  INK_SAMPLE_SHAPE_NONE,\n  INK_SAMPLE_SHAPE_LEAF,\n  " \
                            "INK_SAMPLE_SHAPE_MARK,\n  INK_SAMPLE_SHAPE_PAIR,\n  INK_SAMPLE_SHAPE_EMPTY,\n} " \
                            'ink_sample_shape_tag_t;'
    assert_includes header, "/**\n * A shape.\n */\ntypedef struct {\n  ink_sample_shape_tag_t tag;\n  union {\n    " \
                            "ink_sample_leaf_t leaf;\n    ink_sample_mark_t mark;\n    ink_sample_pair_t pair;\n  " \
                            "} as;\n} ink_sample_shape_t;"
    assert_includes c, <<~C
      switch (s.tag) {
          case INK_SAMPLE_SHAPE_LEAF:
            return s.as.leaf.code;
          case INK_SAMPLE_SHAPE_MARK:
            return s.as.mark.code;
          case INK_SAMPLE_SHAPE_PAIR:
            return s.as.pair.left;
          case INK_SAMPLE_SHAPE_EMPTY:
          default:
            return 0;
        }
    C
    assert_includes c, "if (s.tag != INK_SAMPLE_SHAPE_PAIR) {\n      continue;\n    }\n"
    assert_includes c, 'sum += s.as.pair.left;'
  end

  def test_quantifiers_of_a_class_of_a_union
    _, c = translate(<<~RUBY, declarations: SHAPES)
      #: (Array[shape] shapes) -> bool
      def pairs?(shapes) = shapes.any?(Pair) && !shapes.all?(Leaf)
    RUBY
    assert_includes c, "if (item.tag == INK_SAMPLE_SHAPE_PAIR) {\n      found = true;\n      break;\n    }"
    assert_includes c, "if (item.tag != INK_SAMPLE_SHAPE_LEAF) {\n        all = false;\n        break;\n      }"
    error = assert_raises(Kikyo::Error) { translate("#: (Array[u32] codes) -> bool\ndef f(codes) = codes.any?(Pair)\n") }
    assert_includes error.message, 'any? of the subset takes a block or a class of a union'
  end

  def test_quantifiers_of_an_array_literal
    header, c = translate(<<~RUBY)
      #: (u32 first, usize second) -> bool
      def large?(first, second) = [first, second, 3].any? { it > 100 }
    RUBY
    refute_includes header, 'ink_arena_t* arena'
    assert_includes c, "const size_t items[] = {first, second, 3};\n  for (size_t i = 0; i < 3; i++) {"
    error = assert_raises(Kikyo::Error) { translate("#: (bool a) -> bool\ndef f(a) = [a, true].all? { it }\n") }
    assert_includes error.message, 'an array literal of any?, all? or none? is of integers'
  end

  def test_values_or_nil
    header, c = translate(<<~RUBY, declarations: "#{SHAPES}\n# @rbs!\n#   # @kikyo fields: low high\n#   type span = [u32, u32]\n")
      #: (u32? limit, Array[u32] codes) -> span?
      def span_below(limit, codes)
        return nil if limit.nil? || codes.empty?

        [codes.first, limit]
      end

      #: (u32 code) -> u32?
      def some(code) = code

      #: (usize? index) -> usize
      def or_zero(index) = index ? index : 0

      #: (usize index) -> usize?
      def some_index(index) = index

      #: (u32? upper, shape s) -> bool
      def open?(upper, s) = (upper.nil? || upper.positive?) && s.is_a?(Leaf) && s.code.odd?
    RUBY
    assert_includes header, "typedef struct {\n  bool present;\n  ink_sample_span_t value;\n} ink_sample_span_optional_t;"
    assert_includes c, "ink_sample_span_optional_t ink_sample_span_below(uint64_t limit, ink_u32_array_t* codes) {\n  " \
                       "if (limit == UINT64_MAX || codes->len == 0) {\n    " \
                       "return (ink_sample_span_optional_t){.present = false};\n  }\n"
    assert_includes c, "  return (ink_sample_span_optional_t){\n    .present = true,\n    " \
                       ".value = (ink_sample_span_t){.low = codes->items[0], .high = (uint32_t)limit},\n  };\n"
    assert_includes c, "uint64_t ink_sample_some(uint32_t code) {\n  return code;\n}"
    assert_includes c, 'return index != SIZE_MAX ? index : 0;'
    assert_includes c, "size_t ink_sample_some_index(size_t index) {\n  INK_ASSERT(index != SIZE_MAX);\n  return index;\n}"
    assert_includes c, 'return (upper == UINT64_MAX || (uint32_t)upper > 0) && s.tag == INK_SAMPLE_SHAPE_LEAF && ' \
                       's.as.leaf.code % 2 != 0;'
  end

  def test_arrays_of_values_or_nil_strings_of_no_bytes_and_tuples_into_instance_variables
    header, c = translate(<<~RUBY, declarations: "# @rbs!\n#   # @kikyo fields: low high\n#   type span = [usize, usize?]\n")
      class Bounds
        attr_reader :low #: usize
        attr_reader :high #: usize?

        #: (span s) -> void
        def initialize(s)
          @low, @high = s
        end
      end

      #: (C::Encoding enc, u32 code) -> String
      def bytes_of(enc, code)
        result, bytes = C.scheme_encode(C.encoding_t(enc)[:scheme], code, 4)
        status = result[:status]
        status == C::ENCODE_OK && !bytes.empty? ? bytes : ''
      end

      #: (Array[usize?] dists) -> usize
      def reached(dists)
        count = 0 #: usize
        dists.each { count += 1 if it }
        count
      end
    RUBY
    assert_includes header, "typedef struct {\n  size_t* items;\n  size_t len;\n  size_t cap;\n} ink_usize_optional_array_t;"
    assert_includes c, "  ink_sample_span_t span = s;\n  self->low = span.low;\n  self->high = span.high;\n"
    assert_includes c, "  if (status == NK_ENCODE_OK && bytes->len != 0) {\n    value = bytes;\n  } else {\n    " \
                       "value = ink_u8_array_new(compiler, arena);\n"
    assert_includes c, 'size_t ink_sample_reached(ink_usize_optional_array_t* dists) {'
  end

  def test_arrays_and_strings_or_nil
    _, c = translate(<<~RUBY)
      #: (Array[code_range] ranges, bool small) -> Array[code_range]?
      def ascii_ranges(ranges, small)
        return nil if ranges.empty? || ranges.any? { |first, last| first.zero? || last > 0x7F }

        small ? ranges : nil
      end

      #: (Array[code_range]? ranges) -> String?
      def table(ranges)
        return nil if ranges.nil?

        table = Array.new(4, 0) #: Array[u8]
        ranges.each { |first, _| table[first % 4] = 1 }
        table.pack('C*')
      end

      #: (u32 code) -> Array[u32]?
      def odd(code)
        case code % 3
        when 0 then [code]
        when 1 then nil
        end
      end
    RUBY
    assert_includes c, "      uint32_t first = ranges->items[i].first;\n      uint32_t last = ranges->items[i].last;\n      " \
                       "if (first == 0 || last > 0x7F) {\n"
    assert_includes c, "  if (either) {\n    return NULL;\n  }\n  return small ? ranges : NULL;\n"
    assert_includes c, "  if (ranges == NULL) {\n    returned = NULL;\n    goto leave;\n"
    assert_includes c, 'ink_u8_array_t* copy = ink_u8_array_dup(compiler, arena, table);'
    assert_includes c, "    default:\n      return NULL;\n"
  end

  def test_instances_or_nil
    header, c = translate(<<~RUBY)
      class Counter
        attr_reader :count #: u32

        #: (u32 count) -> void
        def initialize(count)
          @count = count
        end
      end

      class Tally
        # @rbs @counter: Counter?

        #: (bool counted) -> void
        def initialize(counted)
          @counter = nil
          @counter = Counter.new(1) if counted
        end

        #: () -> u32
        def count
          counter = @counter
          return 0 if counter.nil?

          counter.count
        end
      end
    RUBY
    assert_includes header, "  ink_sample_counter_t* counter;\n} ink_sample_tally_t;"
    assert_includes c, "  self->counter = NULL;\n  if (counted) {\n"
    assert_includes c, "  ink_sample_counter_t* counter = self->counter;\n  if (counter == NULL) {\n    return 0;\n  }\n  " \
                       "return counter->count;\n"
  end

  def test_bit_lengths_keys_of_hashes_and_constants_of_a_case
    header, c = translate(<<~RUBY, declarations: "LOW = 1 #: u32\nHIGH = 2 #: u32\n")
      #: (Hash[u32, u32] counts, u32 min, u32 max) -> u64
      def bits(counts, min, max)
        total = (max - min).bit_length #: u64
        counts.each_key do |kind|
          case kind
          when LOW, HIGH then total += kind.bit_length
          end
        end
        total
      end
    RUBY
    assert_includes c, "  INK_ASSERT((int64_t)max - min >= 0);\n  " \
                       "uint64_t total = ink_bit_length_u64((uint64_t)((int64_t)max - min));\n"
    assert_includes header, "static inline uint32_t ink_bit_length_u32(uint32_t x) {\n"
    assert_includes c, "  for (size_t i = 0; i < counts->len; i++) {\n    uint32_t kind = counts->entries[i].key;\n"
    assert_includes c, "      case INK_SAMPLE_LOW:\n      case INK_SAMPLE_HIGH:\n"
  end

  def test_a_condition_too_long_for_its_line
    _, c = translate(<<~RUBY)
      #: (Array[code_range] ranges_of_the_first_set, Array[code_range] ranges_of_the_second_set) -> u32
      def compare(ranges_of_the_first_set, ranges_of_the_second_set)
        return 0 if ranges_of_the_first_set.empty? || ranges_of_the_second_set.empty? || ranges_of_the_first_set.size > 10 ||
                    ranges_of_the_second_set.size > 10
        return 1 unless ranges_of_the_first_set.size == ranges_of_the_second_set.size

        2
      end
    RUBY
    # clang-format puts a condition that does not fit between `if (` and
    # `) {`, broken after the operators.
    assert_includes c, "  if (\n    ranges_of_the_first_set->len == 0 || ranges_of_the_second_set->len == 0 || " \
                       "ranges_of_the_first_set->len > 10 ||\n    ranges_of_the_second_set->len > 10\n  ) {\n"
  end

  def test_a_compound_literal_too_long_for_its_line
    _, c = translate(<<~RUBY, declarations: "# @rbs!\n#   # @kikyo fields: low high\n#   type span = [usize, usize?]\n")
      #: (Array[span] spans, usize lowest_code_of_the_span_that_is_read_first, usize? highest_code_of_the_span_that_is_read_last) -> void
      def add(spans, lowest_code_of_the_span_that_is_read_first, highest_code_of_the_span_that_is_read_last)
        spans << [lowest_code_of_the_span_that_is_read_first, highest_code_of_the_span_that_is_read_last]
      end
    RUBY
    assert_includes c, "  spans->items[spans->len] = (ink_sample_span_t){\n    .low = lowest_code_of_the_span_that_is_read_first,\n    " \
                       ".high = highest_code_of_the_span_that_is_read_last,\n  };\n"
  end

  def test_errors_of_unions
    {
      "#: (shape s) -> u32\ndef f(s) = s.code\n" => [2, 'code of a value of Naraku::Compiler::Sample::shape: its class is told first'],
      "#: (shape s, Array[shape] all) -> u32\ndef f(s, all)\n  return 0 unless s.is_a?(Leaf)\n\n  " \
      "all.each { s = it }\n  s.code\nend\n" => [5, 's is assigned in a loop where it is narrowed from out of the loop'],
      "#: (Leaf l) -> void\ndef f(l)\n  l.code = 1\nend\n" => [3, 'Naraku::Compiler::Sample::Leaf is a Data'],
      "#: (shape s) -> bool\ndef f(s) = s.is_a?(Array)\n" => [2, 'Array is not a class of Naraku::Compiler::Sample::shape'],
      "#: (shape s) -> u32\ndef f(s)\n  case s\n  when Leaf, Leaf then 0\n  else 1\n  end\nend\n" =>
        [4, 'Naraku::Compiler::Sample::Leaf is in two arms'],
    }.each do |body, (line, message)|
      error = assert_raises(Kikyo::Error, body) { translate(body, declarations: SHAPES) }
      assert error.message.start_with?("#{PATH}:#{FIRST_LINE + SHAPES.lines.size + line}: "), "#{body}: #{error.message}"
      assert_includes error.message, message, body
    end
  end

  ARENA_BOUNDARIES = <<~RUBY
    Leaf = Data.define(
      :strs #: Array[String]
    )

    Mark = Data.define(
      :code #: u32
    )

    # @rbs!
    #   # @kikyo fields: strs count
    #   type counted = [Array[String], u32]
    #
    #   type shape = Leaf | Mark

    Made = Data.define(
      :counted, #: counted?
      :shape, #: shape
      :count #: u32
    )

    class Table
      attr_reader :strs #: Array[String]
      attr_reader :index #: Hash[String, u32]

      # @rbs @seen: Set[u32]

      #: () -> void
      def initialize
        @strs = []
        @index = {}
        @seen = Set.new
      end
    end
  RUBY

  def test_arena_boundaries_in_arenas_of_their_own
    header, c = translate(<<~RUBY, declarations: ARENA_BOUNDARIES)
      #: (Array[u32] codes, u32 n) -> u32
      def compile(codes, n)
        table = build(codes)
        made = made_of(table)
        made.count + n
      end

      # @kikyo arena_boundary
      #: (Array[u32] codes) -> Table
      def build(codes) = Table.new

      # @kikyo arena_boundary
      #: (Table table) -> Made
      def made_of(table) = Made.new([table.strs, 1], Leaf.new(table.strs), 0)
    RUBY
    assert_includes c, <<~C
      uint32_t ink_sample_compile(ink_compiler_t* compiler, ink_arena_t* arena, ink_u32_array_t* codes, uint32_t n) {
        ink_compiler_begin_arena_boundary(compiler);
        ink_sample_table_t* table = ink_sample_build(compiler, arena, codes);
        ink_compiler_prepare_arena_boundary_copy(compiler);
        table = ink_sample_table_copy(compiler, arena, table);
        ink_compiler_end_arena_boundary(compiler);
        ink_compiler_begin_arena_boundary(compiler);
        ink_sample_made_t made = ink_sample_made_of(table);
        ink_compiler_prepare_arena_boundary_copy(compiler);
        made = ink_sample_made_copy(compiler, arena, made);
        ink_compiler_end_arena_boundary(compiler);
    C
    assert_includes header, <<~C
      static inline void ink_u8_array_array_copy_into(
        ink_compiler_t* compiler,
        ink_arena_t* arena,
        ink_u8_array_array_t* copy,
        const ink_u8_array_array_t* value
      ) {
        *copy = (ink_u8_array_array_t){NULL, 0, 0};
        if (value->len == 0) {
          return;
        }
        copy->items = (ink_u8_array_t**)ink_compiler_dup(compiler, arena, value->items, value->len * sizeof(ink_u8_array_t*));
        copy->len = value->len;
        copy->cap = value->len;
        for (size_t i = 0; i < value->len; i++) {
          copy->items[i] = ink_u8_array_copy(compiler, arena, value->items[i]);
        }
      }
    C
    assert_includes header, <<~C
      static inline ink_u8_array_array_t*
      ink_u8_array_array_copy(ink_compiler_t* compiler, ink_arena_t* arena, const ink_u8_array_array_t* value) {
        bool fresh;
        ink_u8_array_array_t* copy =
          (ink_u8_array_array_t*)ink_compiler_copy(compiler, arena, value, sizeof(ink_u8_array_array_t), &fresh);
        if (!fresh) {
          return copy;
        }
        ink_u8_array_array_copy_into(compiler, arena, copy, value);
        return copy;
      }
    C
    assert_includes header, <<~C
        for (size_t i = 0; i < copy->len; i++) {
          copy->entries[i].key = ink_u8_array_copy(compiler, arena, value->entries[i].key);
        }
        if (value->slots.len > 0) {
          void* slots = ink_compiler_dup(compiler, arena, value->slots.items, value->slots.len * sizeof(size_t));
          copy->slots = (ink_compiler_slots_t){(size_t*)slots, value->slots.len};
        }
      }
    C
    # The containers that the instance has in its struct are copied there.
    assert_includes header, <<~C
        instance->strs = ink_u8_array_array_copy(compiler, arena, value->strs);
        ink_u8_array_to_u32_map_copy_into(compiler, arena, &instance->index, &value->index);
        ink_u32_set_copy_into(compiler, arena, &instance->seen, &value->seen);
        return instance;
      }
    C
    assert_includes header, <<~C
        if (value.present) {
          value.value = ink_sample_counted_copy(compiler, arena, value.value);
        }
        return value;
      }
    C
    assert_includes header, <<~C
      static inline ink_sample_shape_t
      ink_sample_shape_copy(ink_compiler_t* compiler, ink_arena_t* arena, ink_sample_shape_t value) {
        switch (value.tag) {
          case INK_SAMPLE_SHAPE_LEAF:
            value.as.leaf = ink_sample_leaf_copy(compiler, arena, value.as.leaf);
            break;
          default:
            break;
        }
        return value;
      }
    C
    assert_includes header, <<~C
      static inline ink_sample_made_t
      ink_sample_made_copy(ink_compiler_t* compiler, ink_arena_t* arena, ink_sample_made_t value) {
        value.counted = ink_sample_counted_optional_copy(compiler, arena, value.counted);
        value.shape = ink_sample_shape_copy(compiler, arena, value.shape);
        return value;
      }
    C
    refute_includes header, 'ink_sample_mark_copy'
  end

  def test_errors_of_arena_boundaries
    boundary = "\n# @kikyo arena_boundary\n#: (Array[u32] codes) -> Array[Array[u32]]\ndef double(codes) = [codes, codes]\n"
    {
      "#: (Array[u32] codes) -> usize\ndef f(codes)\n  doubled = double(codes)\n  codes.size + doubled.size\nend\n" =>
        [4, 'codes is read after double released its arena at the boundary'],
      "#: (Array[u32] codes) -> usize\ndef f(codes) = double(codes).size\n" =>
        [2, 'call double at the top level of the method body because it crosses an arena boundary'],
      "#: (Array[u32] codes) -> usize\ndef f(codes)\n  double(codes)\n  0\nend\n" =>
        [3, 'assign the result of double to a local at the arena boundary'],
      "#: (Array[u32] codes) -> usize\ndef g(codes) = f(codes)\n#: (Array[u32] codes) -> usize\ndef f(codes)\n  " \
      "doubled = double(codes)\n  doubled.size\nend\n" =>
        [2, 'Naraku::Compiler::Sample.f crosses an arena boundary and can only be called from C'],
      "class Counter\n  #: (Array[u32] codes) -> usize\n  def f(codes)\n    doubled = Sample.double(codes)\n    " \
      "doubled.size\n  end\nend\n" =>
        [4, 'instance method f cannot cross an arena boundary because it releases self'],
      "#: %a{fast} (Array[u32] codes) -> Array[Array[u32]]\ndef g(codes) = [codes, codes]\n" =>
        [2, 'an annotation out of the subset of a method: %a{fast}'],
      "class Node\n  attr_reader :next_node #: Node?\n\n  #: () -> void\n  def initialize\n    @next_node = nil\n  " \
      "end\nend\n\n# @kikyo arena_boundary\n#: () -> Node\ndef make = Node.new\n" =>
        [12, 'make cannot copy recursive type Naraku::Compiler::Sample::Node across an arena boundary'],
    }.each do |body, (line, message)|
      error = assert_raises(Kikyo::Error, body) { translate(body + boundary) }
      assert error.message.start_with?("#{PATH}:#{FIRST_LINE + line - 1}: "), "#{body}: #{error.message}"
      assert_includes error.message, message, body
    end
  end

  def test_no_arena_methods_without_the_compiler_and_an_arena
    _, c = translate(<<~RUBY)
      # @kikyo no_arena
      #: (Array[code_range] ranges, u32 code) -> bool
      def covers?(ranges, code)
        found = false
        ranges.each { |first, last| found = true if first <= code && code <= last }
        found
      end

      # @kikyo no_arena
      #: (u32 code) -> code_range
      def pair(code) = [code, code]

      # @kikyo no_arena
      #: (C::case_fold_t case_fold) -> bool
      def valid?(case_fold) = C.case_fold_valid(case_fold)

      #: (Array[code_range] ranges, u32 code, C::case_fold_t case_fold) -> Array[code_range]
      def collect(ranges, code, case_fold)
        found = [] #: Array[code_range]
        found << pair(code) if covers?(ranges, code) && valid?(case_fold)
        found
      end
    RUBY
    assert_includes c, "bool ink_sample_covers(ink_code_range_array_t* ranges, uint32_t code) {\n"
    assert_includes c, "ink_code_range_t ink_sample_pair(uint32_t code) {\n  return (ink_code_range_t){.first = code, .last = code};\n}"
    assert_includes c, "bool ink_sample_valid(const nk_case_fold_t* case_fold) {\n  return nk_case_fold_valid(*case_fold);\n}"
    assert_includes c, "  if (ink_sample_covers(ranges, code) && ink_sample_valid(case_fold)) {\n    " \
                       "ink_code_range_array_push(compiler, arena, found, ink_sample_pair(code));\n"
  end

  def test_no_arena_methods_that_raise_take_only_the_compiler
    header, c = translate(<<~RUBY, declarations: "class Unsupported < StandardError; end\n")
      # @kikyo no_arena
      #: (u32 x) -> u32
      def checked(x)
        raise Unsupported if x.zero?

        x
      end

      # @kikyo no_arena
      #: (u32 x) -> u32
      def twice(x) = checked(x) + checked(x)

      # @kikyo no_arena
      #: (u32 x) -> u32
      def or_zero(x)
        twice(x)
      rescue Unsupported
        0
      end

      #: (Array[u32] codes, u32 x) -> Array[u32]
      def collect(codes, x)
        codes << twice(x)
        codes << or_zero(x)
        codes
      end
    RUBY
    assert_includes header, "uint32_t ink_sample_checked(ink_compiler_t* compiler, uint32_t x);\n"
    assert_includes header, "uint32_t ink_sample_twice(ink_compiler_t* compiler, uint32_t x);\n"
    assert_includes header, "uint32_t ink_sample_or_zero(ink_compiler_t* compiler, uint32_t x);\n"
    assert_includes c, <<~C
      uint32_t ink_sample_checked(ink_compiler_t* compiler, uint32_t x) {
        if (x == 0) {
          ink_compiler_throw(compiler, INK_SAMPLE_UNSUPPORTED);
        }
        return x;
      }
    C
    assert_includes c, <<~C.gsub(/^/, '  ')
      uint32_t value = ink_sample_checked(compiler, x);
      int64_t value_2 = (int64_t)value + ink_sample_checked(compiler, x);
    C
    assert_includes c, <<~C
      static uint32_t ink_sample_or_zero_body(ink_compiler_t* compiler, uint32_t x) {
        return ink_sample_twice(compiler, x);
      }

      typedef struct {
        uint32_t x;
        uint32_t result;
      } ink_sample_or_zero_rescued_t;

      static void ink_sample_or_zero_rescued(ink_compiler_t* compiler, void* context) {
        ink_sample_or_zero_rescued_t* rescued = (ink_sample_or_zero_rescued_t*)context;
        rescued->result = ink_sample_or_zero_body(compiler, rescued->x);
      }

      uint32_t ink_sample_or_zero(ink_compiler_t* compiler, uint32_t x) {
        nk_error_t err;
        ink_sample_or_zero_rescued_t rescued = (ink_sample_or_zero_rescued_t){.x = x};
        err = ink_compiler_run(compiler, ink_sample_or_zero_rescued, &rescued);
    C
    assert_includes c, <<~C
      ink_u32_array_t* ink_sample_collect(ink_compiler_t* compiler, ink_arena_t* arena, ink_u32_array_t* codes, uint32_t x) {
        ink_u32_array_push(compiler, arena, codes, ink_sample_twice(compiler, x));
        ink_u32_array_push(compiler, arena, codes, ink_sample_or_zero(compiler, x));
        return codes;
      }
    C
  end

  def test_no_arena_methods_with_views_of_fields
    header, c = translate(<<~RUBY)
      # @kikyo no_arena
      #: (Array[Internal::flat_node_t] nodes, usize i) -> u8
      def first_byte(nodes, i)
        buf = nodes[i][:buf]
        buf.bytesize.zero? ? 0 : buf.getbyte(0)
      end
    RUBY
    assert_includes header, "uint8_t ink_sample_first_byte(ink_flat_node_array_t* nodes, size_t i);\n"
    assert_includes c, "  ink_u8_array_t buf_view;\n"
    error = assert_raises(Kikyo::Error) { translate(<<~RUBY) }
      # @kikyo no_arena
      #: (Internal::flat_node_t node) -> String
      def buf(node) = node[:buf]
    RUBY
    assert_includes error.message, "#{PATH}:#{FIRST_LINE + 2}: buf is @kikyo no_arena, but keeps the view `node[:buf]` in an arena"
  end

  def test_no_arena_methods_that_write_fields_of_their_own_structs
    declarations = "Counts = Struct.new(\n  :ones, #: u32\n  :others #: u32\n)\n"
    _, c = translate(<<~RUBY, declarations:)
      # @kikyo no_arena
      #: (Array[u32] codes) -> Counts
      def counts(codes)
        counts = Counts.new(0, 0)
        codes.each do |code|
          if code == 1
            counts.ones = counts.ones + 1
          else
            counts.others = counts.others + 1
          end
        end
        counts
      end
    RUBY
    assert_includes c, "ink_sample_counts_t ink_sample_counts(ink_u32_array_t* codes) {\n"
    assert_includes c, 'counts.ones = (uint32_t)((int64_t)counts.ones + 1);'
    first_line = FIRST_LINE + declarations.lines.size + 2
    no_arena = "# @kikyo no_arena\n#: (Counts given) -> u32\n"
    {
      "def f(given)\n  given.ones = 1\n  0\nend\n" => [3, 'the fields of the parameter given are written'],
      "def f(given)\n  counts = given\n  counts.ones = 1\n  0\nend\n" => [3, 'counts, whose fields are written, is set to other than a new'],
      "def f(given)\n  counts = Counts.new(0, 0)\n  counts.ones = 1\n  other = counts\n  other.others\nend\n" =>
        [5, 'counts, whose fields are written, is read as a whole'],
    }.each do |body, (line, message)|
      error = assert_raises(Kikyo::Error, body) { translate(no_arena + body, declarations:) }
      assert error.message.start_with?("#{PATH}:#{first_line + line - 1}: "), "#{body}: #{error.message}"
      assert_includes error.message, message, body
    end
    error = assert_raises(Kikyo::Error) { translate(<<~RUBY, declarations:) }
      #: (Array[u32] codes) -> u32
      def f(codes)
        counts = Counts.new(0, 0)
        counts.ones = codes.size
        counts.ones
      end
    RUBY
    assert_includes error.message, 'a field is written in an element of an array or an instance variable, not in a copy'
  end

  def test_errors_of_no_arena_methods
    declarations = "class Counter\n  attr_reader :count #: u32\n\n  #: () -> void\n  def initialize\n    @count = 0\n  end\nend\n\n" \
                   "class Unsupported < StandardError; end\n"
    first_line = FIRST_LINE + declarations.lines.size + 2
    no_arena = "# @kikyo no_arena\n#: (Array[u32] codes, u32 x) -> u32\n"
    {
      "def f(codes, x)\n  codes << x\n  x\nend\n" => [3, 'f is @kikyo no_arena, but `codes << x` grows an array in an arena'],
      "def f(codes, x)\n  ys = [x] #: Array[u32]\n  ys.size\nend\n" => [3, 'f is @kikyo no_arena, but `[x]` makes an array in an arena'],
      "def f(codes, x) = codes.dup.size\n" => [2, 'f is @kikyo no_arena, but `codes.dup` copies an array into an arena'],
      "def f(codes, x) = codes.map { it + 1 }.size\n" => [2, 'f is @kikyo no_arena, but `codes.map { it + 1 }` makes an array in an arena'],
      "def f(codes, x)\n  seen = Set.new #: Set[u32]\n  seen.size\nend\n" => [3, 'f is @kikyo no_arena, but `Set.new` makes a Set in an arena'],
      "def f(codes, x) = Counter.new.count\n" =>
        [2, 'f is @kikyo no_arena, but `Counter.new` makes an instance of Naraku::Compiler::Sample::Counter in an arena'],
      "def f(codes, x)\n  codes.clear\n  x\nend\n" => [3, 'f is @kikyo no_arena, but `codes.clear` puts the items of a collection back into its arena'],
      "def f(codes, x) = g(codes, x)\n#: (Array[u32] codes, u32 x) -> u32\ndef g(codes, x)\n  codes << x\n  x\nend\n" =>
        [2, 'f is @kikyo no_arena, but `g(codes, x)` calls g, which takes an arena'],
      "def f(codes, x)\n  codes << x\n  raise Unsupported if x.zero?\n\n  x\nrescue Unsupported\n  0\nend\n" =>
        [3, 'f is @kikyo no_arena, but `codes << x` grows an array in an arena'],
    }.each do |body, (line, message)|
      error = assert_raises(Kikyo::Error, body) { translate(no_arena + body, declarations:) }
      assert error.message.start_with?("#{PATH}:#{first_line + line - 1}: "), "#{body}: #{error.message}"
      assert_includes error.message, message, body
    end

    error = assert_raises(Kikyo::Error) { translate(<<~RUBY) }
      # @kikyo no_arena
      #: (C::Encoding enc, C::case_fold_t case_fold, Array[u32] codes) -> usize
      def unfolded(enc, case_fold, codes)
        total = 0 #: usize
        C.encoding_unfold_prefixes(enc, C::CHARSET_COMPAT, case_fold, codes).each { total += it[:folded_len] }
        total
      end
    RUBY
    assert_includes error.message, "#{PATH}:#{FIRST_LINE + 4}: unfolded is @kikyo no_arena, but " \
                                   '`C.encoding_unfold_prefixes(enc, C::CHARSET_COMPAT, case_fold, codes)` puts the results of ' \
                                   'nk_encoding_unfold_prefixes in an arena'

    error = assert_raises(Kikyo::Error) do
      translate("# @kikyo c: ink_{T}_array_new_capacity\n# @kikyo no_arena\n#: [T] (usize capacity) -> Array[T]\n" \
                "def with_capacity(capacity) = []\n")
    end
    assert_includes error.message, 'with_capacity of @kikyo c: ink_{T}_array_new_capacity cannot use @kikyo no_arena'
  end

  def test_two_types_of_a_name_in_c
    declarations = "Range = Data.define(\n  :first #: u32\n)\n\n# @rbs!\n#   # @kikyo fields: first last\n#   type range = [u32, u32]\n"
    error = assert_raises(Kikyo::Error) { translate("#: (Range a, range b) -> u32\ndef f(a, b) = a.first + b[0]\n", declarations:) }
    assert_includes error.message, 'are ink_sample_range_t in C'
  end

  def test_a_break_of_a_loop_in_a_case_is_an_if_chain
    _, c = translate(<<~RUBY, declarations: "# @rbs!\n#   type kind = :small | :large\n")
      #: (Array[kind] kinds) -> usize
      def small_ones(kinds)
        count = 0 #: usize
        kinds.each do |kind|
          case kind
          when :small then count += 1
          when :large then break
          end
        end
        count
      end
    RUBY
    assert_includes c, "if (kind == INK_SAMPLE_KIND_SMALL) {\n      INK_ASSERT(count <= SIZE_MAX - 1);\n      count += 1;\n    " \
                       '} else if (kind == INK_SAMPLE_KIND_LARGE) {'
  end

  def test_map_and_array_new_with_a_block_allocate_the_items_once
    header, c = translate(<<~RUBY)
      #: (Array[u32] a) -> Array[u64]
      def squares(a)
        a.map do |x|
          y = x #: u64
          y * y
        end
      end

      #: (usize n) -> Array[usize]
      def evens(n) = Array.new(n) { |i| i * 2 }

      #: (Array[u32] a) -> usize
      def sizes(a)
        b = a.map { [it] } #: Array[Array[u32]]
        b.size
      end
    RUBY
    assert_includes header, <<~C
      static inline void
      ink_u64_array_init_sized(ink_compiler_t* compiler, ink_arena_t* arena, ink_u64_array_t* result, size_t len) {
        *result = (ink_u64_array_t){NULL, 0, 0};
        if (len > 0) {
          result->items = (uint64_t*)ink_compiler_alloc_items(compiler, arena, &result->cap, len, sizeof(uint64_t));
        }
        result->len = len;
      }
    C
    assert_includes c, <<~C.gsub(/^/, '  ')
      ink_u64_array_t* mapped = ink_u64_array_new_sized(compiler, arena, a->len);
      for (size_t i = 0; i < mapped->len; i++) {
        uint32_t x = a->items[i];
        uint64_t y = x;
        INK_ASSERT(y == 0 || y <= UINT64_MAX / y);
        mapped->items[i] = y * y;
      }
      return mapped;
    C
    assert_includes c, <<~C.gsub(/^/, '  ')
      ink_usize_array_t* array = ink_usize_array_new_sized(compiler, arena, n);
      for (size_t i = 0; i < array->len; i++) {
        INK_ASSERT(i <= SIZE_MAX / 2);
        array->items[i] = i * 2;
      }
      return array;
    C
    assert_includes c, 'ink_u32_array_array_t* b = ink_u32_array_array_new_sized(compiler, scratch, a->len);'
  end

  def test_frozen_arrays_are_one_object_with_their_items
    header, c = translate(<<~RUBY)
      #: (Array[u32] a) -> Array[u32]
      def copy(a)
        frozen = a.dup.freeze
        frozen
      end

      #: (u32 x) -> Array[Array[u32]]
      def nested(x) = [[x, x].freeze, Array.new(2) { x }.freeze].freeze
    RUBY
    assert_includes header, <<~C
      static inline ink_u32_array_t* ink_u32_array_new_frozen(ink_compiler_t* compiler, ink_arena_t* arena, size_t len) {
        if (len == 0) {
          return ink_u32_array_new(compiler, arena);
        }
        void* items;
        ink_u32_array_t* result = (ink_u32_array_t*)
          ink_compiler_alloc_with_items(compiler, arena, sizeof(ink_u32_array_t), len, sizeof(uint32_t), &items);
        *result = (ink_u32_array_t){(uint32_t*)items, len, len};
        return result;
      }
    C
    assert_includes c, '  ink_u32_array_t* frozen = ink_u32_array_frozen_dup(compiler, arena, a);'
    assert_includes c, <<~C.gsub(/^/, '  ')
      ink_u32_array_array_t* array = ink_u32_array_array_new_frozen(compiler, arena, 2);
      ink_u32_array_t* array_2 = ink_u32_array_new_frozen(compiler, arena, 2);
      array_2->items[0] = x;
      array_2->items[1] = x;
      array->items[0] = array_2;
      ink_u32_array_t* array_3 = ink_u32_array_new_frozen(compiler, arena, 2);
      for (size_t i = 0; i < array_3->len; i++) {
        array_3->items[i] = x;
      }
      array->items[1] = array_3;
      return array;
    C
  end

  def test_errors_of_frozen_arrays
    {
      "#: (Array[u32] a) -> Array[u32]\ndef f(a) = a.freeze\n" => [2, 'freeze of the subset is of an expression that makes a new array'],
      "#: (Array[u32] a) -> Array[u32]\ndef f(a) = g(a).freeze\n#: (Array[u32] a) -> Array[u32]\ndef g(a) = a\n" =>
        [2, 'freeze of the subset is of an expression that makes a new array'],
      "#: (Array[u32] a) -> void\ndef f(a)\n  b = a.dup.freeze\n  b.freeze\nend\n" =>
        [4, 'freeze of the subset is of an expression that makes a new array'],
      "#: (Array[u32] a) -> void\ndef f(a)\n  b = a.dup.freeze\n  b << 1\nend\n" => [4, '<< of a frozen array'],
      "#: (Array[u32] a) -> u32\ndef f(a)\n  b = a.dup.freeze\n  b.pop\nend\n" => [4, 'pop of a frozen array'],
      "#: (Array[u32] a) -> void\ndef f(a)\n  b = a.dup.freeze\n  b[0] = 1\nend\n" => [4, '[]= of a frozen array'],
      "#: (Array[u32] a) -> void\ndef f(a)\n  b = a.dup.freeze\n  b.sort_by! { it }\nend\n" => [4, 'sort_by! of a frozen array'],
      "#: (Array[u32] a) -> void\ndef f(a)\n  b = a.dup.freeze\n  b.clear\nend\n" => [4, 'clear of a frozen array'],
      "#: (Array[u32] a) -> Array[u32]\ndef f(a)\n  a.map do\n    break if it.zero?\n\n    it\n  end\nend\n" =>
        [4, 'break and next of the block of map or Array.new are out of the subset'],
      "#: (usize n) -> Array[u32]\ndef f(n) = Array.new(n) { |i, j| 0 }\n" => [2, 'the block of Array.new takes the index'],
      "#: (Array[u32] a) -> usize\ndef f(a) = a.map { 1 }.size\n" => [2, 'the items of map need their type from where it goes'],
    }.each do |body, (line, message)|
      error = assert_raises(Kikyo::Error, body) { translate(body) }
      assert error.message.start_with?("#{PATH}:#{FIRST_LINE + line - 1}: "), "#{body}: #{error.message}"
      assert_includes error.message, message, body
    end
  end

  def test_errors_at_the_lines_of_the_ruby
    {
      "T = [256] #: Array[u8]\n" => [1, 'constant array element 256 is out of u8'],
      "T = [1] #: Array[u8]\n#: () -> Array[u8]\ndef f = T\n" => [3, 'a constant array can only be indexed'],
      "#: (Array[u32] a) -> void\ndef f(a)\n  a.map { it + 1 }\nend\n" => [3, 'a call with a block out of the subset: map'],
      "def f(a) = a\n" => [1, 'the method f needs its type'],
      "#: (Array[u32] a) -> void\ndef f(a)\n  x = 0\nend\n" => [3, 'the type of x is not known'],
      "#: (string s) -> void\ndef f(s) = nil\n" => [2, 'unknown type: string'],
      "#: (Array[u32] a) -> Array[u32]\ndef f(a) = [1, *a]\n" => [2, 'a splat is out of the subset'],
      "#: () -> Hash[u32, u32]\ndef f = { 1 => 2 }\n" => [2, 'a hash literal of the subset is empty'],
      "#: (Hash[u32, bool] h) -> bool\ndef f(h) = h[1] ||= true\n" => [2, '||= of a Hash of bool'],
      "#: (Hash[Set[u32], u32] h) -> void\ndef f(h)\nend\n" => [2, 'the keys of Hash[Set[u32], u32] are not compared'],
      "#: () -> u32\ndef f = nil\n" => [2, 'nil is of T? (not u32)'],
      "#: () -> bool?\ndef f = nil\n" => [2, 'a type out of the subset: bool? (nil of bool)'],
      "#: () -> u64?\ndef f = nil\n" => [2, 'a type out of the subset: u64? (nil of u64)'],
      "#: (i64 x, usize y) -> bool\ndef f(x, y) = x < y\n" => [2, 'i64 that may be negative is compared with usize'],
      "#: (i64 x, u64 y) -> bool\ndef f(x, y) = x < y\n" => [2, 'i64 and u64 have no common type'],
      "#: (u32 x, u64 y) -> bool\ndef f(x, y) = y == x + 1\n" => [2, 'i64 and u64 have no common type'],
      "#: (i64 x) -> i64\ndef f(x) = x % 3\n" => [2, '% requires a non-negative dividend'],
      "#: (u32 x) -> u8\ndef f(x) = 300\n" => [2, '300 is out of u8'],
      "#: (Array[u32] a) -> void\ndef f(a)\n  a.sort!\nend\n" => [3, 'a method of an array out of the subset: sort!'],
      "#: () -> void\ndef f\n  x = {} #: u32\nend\n" => [3, 'a hash literal needs its type from where it goes (u32)'],
      "#: (u32 x) -> u32\ndef f(x) = x.zero? ? 0 : g(x - 1)\n#: (u32 x) -> u32\ndef g(x) = f(x)\n" =>
        [4, 'a recursion: Naraku::Compiler::Sample.g calls Naraku::Compiler::Sample.f'],
      "#: (Array[u32] a) -> usize\ndef f(a)\n  a.bsearch_index { it > 1 }\nend\n" => [3, 'bsearch_index gives nil'],
      "#: (Array[u32] a) -> Array[u32]\ndef f(a)\n  a.sort_by { it > 1 }\nend\n" =>
        [3, 'a key of sort_by is an integer or an array literal of integers, not bool'],
      "#: (Array[u32] a) -> Array[u32]\ndef f(a) = a.sort_by { g(it) }\n#: (u32 x) -> u32\n" \
      "def g(x)\n  raise PatternError.new(C::ERR_COMPLEMENT_OF_STRINGS, 0, 0) if x.zero?\n\n  x\nend\n" =>
        [2, 'a block of sort_by or bsearch_index cannot fail'],
      "#: (Array[u32] a) -> Array[u32]\ndef f(a) = a.sort_by!(&:itself)\n" => [2, 'sort_by! is a statement'],
      "#: (String s) -> usize\ndef f(s) = s.size\n" => [2, 'a method of a String out of the subset: size'],
      "#: (u32 x) -> u32\ndef f(x)\n  x\nrescue Naraku::Error\n  0\nend\n" =>
        [4, 'a rescue of the subset ends a method, of Naraku::C::Error or of the exception classes of the translated files ' \
            '(not Naraku::Error)'],
      "#: (u32 x) -> u32\ndef f(x) = C.nothing(x)\n" =>
        [2, 'unknown function C.nothing (nk_nothing is not a function of the headers)'],
      "#: (u32 x) -> u32\ndef f(x) = C::NOTHING\n" => [2, 'unknown constant C::NOTHING'],
      "#: (C::nothing_t x) -> void\ndef f(x) = nil\n" => [2, 'unknown type: C::nothing_t'],
      "#: (C::scheme_t s) -> u8\ndef f(s) = C.scheme_info(s, 1)[:min_len]\n" => [2, 'C.scheme_info takes 1 argument, not 2'],
      "#: (C::scheme_t s, u32 c) -> String\ndef f(s, c) = C.scheme_encode(s, c, 4)\n" =>
        [2, 'C.scheme_encode gives 2 results: they are assigned to locals (a, b = C.scheme_encode(...))'],
      "#: (C::scheme_t s, u32 c) -> void\ndef f(s, c)\n  a, b, d = C.scheme_encode(s, c, 4)\nend\n" =>
        [3, 'C.scheme_encode gives 2 results, not 3'],
      "#: (C::case_fold_t f) -> u32\ndef f(f) = f.kind\n" =>
        [2, 'a struct of the C API (nk_case_fold_t) is a Hash: struct[:name] reads a field'],
      "#: () -> C::case_fold_t\ndef f = { kind: C::CASE_FOLD_FULL }\n" =>
        [2, 'a Hash of nk_case_fold_t has all its fields (not locale)'],
      "#: (String a) -> String\ndef f(a) = a << a\n" => [2, '<< of a String of the subset is a statement'],
      "#: (u32 a) -> Internal::insn_t\ndef f(a) = { words: [a] }\n" =>
        [2, 'the field words of ink_insn_t is u32[2]: an array literal of 2 items'],
      "#: (C::Encoding enc) -> void\ndef f(enc)\n  x = C.encoding_t(enc)[:compat_charset]\nend\n" =>
        [3, 'the field compat_charset of nk_encoding_t is const struct ink_charset *, out of the values that Kikyo translates'],
      "#: (C::Encoding enc, String name) -> usize\ndef f(enc, name) = C.encoding_char_name_lookup(enc, C::CHARSET_COMPAT, name)[:codes_len]\n" =>
        [2, 'the field codes_len of nk_char_name_t is the size of codes, struct[:codes].size'],
      "#: (Internal::flat_node_t node) -> usize\ndef f(node) = node[:buf_len]\n" =>
        [2, 'the field buf_len of ink_flat_node_t is the size of buf, struct[:buf].size'],
      "#: (String s) -> String\ndef f(s) = s.byteslice(0, 1)\n" =>
        [2, 'byteslice of the subset is an argument of bytes of a function of the C API'],
      "#: (C::Encoding enc) -> u32\ndef f(enc) = enc.scheme\n" => [2, 'an object of the C API (Naraku::C::Encoding) has no methods'],
      "#: (Array[C::range] ranges) -> u32\ndef f(ranges)\n  ranges.each { |first, last| return first }\n  0\nend\n" =>
        [3, 'a range of the C API is a Range of Ruby: its ends are read by first and last'],
      "#: (u32 a, u32 b) -> Array[C::range]\ndef f(a, b) = [[a, b]]\n" => [2, 'a range of the C API is a Range of Ruby: first..last makes one'],
      "#: (u32 a, u32 b) -> Array[C::range]\ndef f(a, b) = [a...b]\n" =>
        [2, 'a range of the C API has its last: first..last (not first...last)'],
      "#: (u32 a) -> Array[C::range]\ndef f(a) = [a..]\n" => [2, 'a range of the C API has both ends: first..last'],
      "#: (u32 a, u32 b) -> u32\ndef f(a, b)\n  r = a..b\n  r.first\nend\n" =>
        [3, 'a range literal of the subset is a range of the C API, C::range (not unknown)'],
      "#: (Array[C::range] ranges) -> void\ndef f(ranges)\n  ranges[0][1] = 0\nend\n" =>
        [3, 'a range of the C API is a Range of Ruby, whose ends are not written'],
      "#: (u32 x) -> u32\ndef f(x)\n  x\nrescue C::Error\n  0\nend\n" =>
        [4, 'f rescues Naraku::C::Error, but no statement of its body calls a function of the C API that returns an error code'],
      "#: (u32 x) -> u32\ndef f(x)\n  x\nrescue C::Error, StandardError\n  0\nend\n" =>
        [4, 'a rescue of Naraku::C::Error ends a method, of it alone and without else and ensure'],
      "#: (C::Encoding enc, String a) -> u32\ndef f(enc, a)\n  C.encoding_prop_name_lookup(enc, C::CHARSET_COMPAT, a)\n  " \
      "0\nrescue C::Error => e\n  e.message\nend\n" => [6, 'a method of Naraku::C::Error out of the subset: message'],
      "#: (C::Encoding enc, String a, String b) -> void\ndef f(enc, a, b)\n  " \
      "C.encoding_prop_name_lookup(enc, C::CHARSET_COMPAT, a)\n  " \
      "C.encoding_prop_name_lookup(enc, C::CHARSET_COMPAT, b)\nrescue C::Error\n  return\nend\n" =>
        [4, 'C.encoding_prop_name_lookup may raise Naraku::C::Error, which f rescues only of its call of ' \
            'C.encoding_prop_name_lookup'],
      "#: (C::Encoding enc, String a) -> void\ndef f(enc, a)\n  g(enc, a)\n  " \
      "C.encoding_prop_name_lookup(enc, C::CHARSET_COMPAT, a)\nrescue C::Error\n  return\nend\n" \
      "#: (C::Encoding enc, String a) -> void\ndef g(enc, a)\n  C.encoding_prop_name_lookup(enc, C::CHARSET_COMPAT, a)\nend\n" =>
        [3, 'Naraku::Compiler::Sample.g may raise Naraku::C::Error, which f rescues only of its call of'],
      "#: (C::Encoding enc, String a) -> void\ndef f(enc, a)\n  raise C::Error.from_code(C::ERR_INVALID_CASE_FOLD) if a.empty?\n  " \
      "C.encoding_prop_name_lookup(enc, C::CHARSET_COMPAT, a)\nrescue C::Error\n  return\nend\n" =>
        [3, 'raise may raise Naraku::C::Error, which f rescues only of its call of C.encoding_prop_name_lookup'],
      "#: () -> void\ndef f = raise C::Error.from_code(C::ERR_INVALID_CASE_FOLD, 0)\n" =>
        [2, 'Naraku::C::Error.from_code takes the code'],
      "#: (i64 x) -> i64\ndef f(x) = x * x\n" => [2, '* of i64 that may overflow is out of the subset'],
      "#: (Integer x) -> void\ndef f(x) = nil\n" => [2, 'unknown type: Integer'],
      "#: () -> String\ndef f = 'a'\n" => [2, "a string literal of the subset is '', a String of no bytes"],
    }.each do |body, (line, message)|
      error = assert_raises(Kikyo::Error, body) { translate(body) }
      assert error.message.start_with?("#{PATH}:#{FIRST_LINE + line - 1}: "), "#{body}: #{error.message}"
      assert_includes error.message, message, body
    end
  end

  def test_ruby_checks
    source = module_source(<<~RUBY)
      #: (Array[u32] a, usize i) -> u32
      def pick(a, i) = a[i] - 1
    RUBY
    _, functions = CompilerTranslation::PROJECT.translate([PATH], sources: { PATH => source })
    rewriter = Kikyo::RubyChecks::Rewriter.new(source)
    rewriter.add(functions[0])
    sample = Object.new
    sample.singleton_class.class_eval(rewriter.rewrite(functions[0].decl.node))
    assert_equal 4, sample.pick([5], 0)
    error = assert_raises(Kikyo::RubyChecks::CheckError) { sample.pick([5], 1) }
    assert_equal "#{PATH}:#{FIRST_LINE + 1}: the index 1 is out of the array of 1", error.message
    error = assert_raises(Kikyo::RubyChecks::CheckError) { sample.pick([0], 0) }
    assert_equal "#{PATH}:#{FIRST_LINE + 1}: -1 is out of 0..4294967295", error.message
  end

  def test_ruby_checks_of_divisors
    source = module_source(<<~RUBY)
      #: (u64 a, u64 b) -> u64
      def share(a, b) = a / b
    RUBY
    _, functions = CompilerTranslation::PROJECT.translate([PATH], sources: { PATH => source })
    rewriter = Kikyo::RubyChecks::Rewriter.new(source)
    rewriter.add(functions[0])
    sample = Object.new
    sample.singleton_class.class_eval(rewriter.rewrite(functions[0].decl.node))
    assert_equal 2, sample.share(4, 2)
    error = assert_raises(Kikyo::RubyChecks::CheckError) { sample.share(4, 0) }
    assert_equal "#{PATH}:#{FIRST_LINE + 1}: 0 is out of 1..18446744073709551615", error.message
  end

  def test_ruby_checks_of_views_of_bytes
    source = module_source(<<~RUBY)
      #: (C::scheme_t scheme, String s, usize i, usize n) -> u8
      def length(scheme, s, i, n) = C.scheme_next(scheme, s.byteslice(i, n))[:len]
    RUBY
    _, functions = CompilerTranslation::PROJECT.translate([PATH], sources: { PATH => source })
    rewriter = Kikyo::RubyChecks::Rewriter.new(source)
    rewriter.add(functions[0])
    sample = Object.new
    sample.singleton_class.const_set(:C, Module.new { def self.scheme_next(_scheme, bytes) = { len: bytes.bytesize } })
    sample.singleton_class.class_eval(rewriter.rewrite(functions[0].decl.node))
    assert_equal 2, sample.length(0, 'abc', 1, 2)
    error = assert_raises(Kikyo::RubyChecks::CheckError) { sample.length(0, 'abc', 2, 2) }
    assert_equal "#{PATH}:#{FIRST_LINE + 1}: the bytes from 2, 2 of them, are out of the String of 3", error.message
  end

  def test_ruby_checks_of_nonempty_arrays
    sample = checked_sample(<<~RUBY)
      #: (Array[u32] a) -> u32
      def head(a) = a.first

      #: (Array[u32] a) -> u32
      def tail(a) = a.last

      #: (Array[u32] a) -> u32
      def most(a) = a.max

      #: (Array[u32] a) -> u32
      def take(a) = a.pop

      #: (Array[u32] a) -> void
      def drop(a)
        a.pop
      end
    RUBY
    assert_equal [1, 2, 2, 2], [sample.head([1, 2]), sample.tail([1, 2]), sample.most([1, 2]), sample.take([1, 2])]
    assert_equal 1, sample.drop([1])
    { head: 1, tail: 4, most: 7, take: 10, drop: 14 }.each do |name, line|
      error = assert_raises(Kikyo::RubyChecks::CheckError, name) { sample.public_send(name, []) }
      assert_equal "#{PATH}:#{FIRST_LINE + line}: the array is empty", error.message
    end
  end

  def test_ruby_checks_of_bytes_of_strings
    sample = checked_sample(<<~RUBY)
      #: (String s, usize i) -> u8
      def byte(s, i) = s.getbyte(i)
    RUBY
    assert_equal 0x63, sample.byte('abc', 2)
    error = assert_raises(Kikyo::RubyChecks::CheckError) { sample.byte('abc', 3) }
    assert_equal "#{PATH}:#{FIRST_LINE + 1}: the index 3 is out of the array of 3", error.message
  end

  def test_ruby_checks_of_optional_sizes
    sample = checked_sample(<<~RUBY)
      #: (usize i) -> usize?
      def some(i) = i
    RUBY
    max = (1 << 64) - 1
    assert_equal max - 1, sample.some(max - 1)
    error = assert_raises(Kikyo::RubyChecks::CheckError) { sample.some(max) }
    assert_equal "#{PATH}:#{FIRST_LINE + 1}: #{max} is out of 0..#{max - 1}", error.message
  end

  def test_ruby_checks_of_shifts
    types = <<~TYPES
      # @rbs!
      #   # @kikyo bits: 130
      #   type bits = Integer
    TYPES
    sample = checked_sample(<<~RUBY, declarations: types)
      #: (usize i) -> bits
      def bit(i) = 1 << i

      #: (bits set, usize n) -> bits
      def shift(set, n) = set >> n

      #: (u32 x, usize n) -> u32
      def down(x, n) = x >> n
    RUBY
    first = FIRST_LINE + types.lines.size + 1
    assert_equal 1 << 129, sample.bit(129)
    error = assert_raises(Kikyo::RubyChecks::CheckError) { sample.bit(130) }
    assert_equal "#{PATH}:#{first + 1}: 130 is out of 0..129", error.message
    assert_equal 0, sample.shift(1 << 129, 130)
    error = assert_raises(Kikyo::RubyChecks::CheckError) { sample.shift(1 << 129, 131) }
    assert_equal "#{PATH}:#{first + 4}: 131 is out of 0..130", error.message
    assert_equal 1, sample.down(0x80000000, 31)
    error = assert_raises(Kikyo::RubyChecks::CheckError) { sample.down(0x80000000, 32) }
    assert_equal "#{PATH}:#{first + 7}: 32 is out of 0..31", error.message
  end

  def test_ruby_checks_of_shifts_left
    sample = checked_sample(<<~RUBY)
      #: (u32 x, usize n) -> u32
      def up(x, n) = x << n
    RUBY
    assert_equal 0x80000000, sample.up(1, 31)
    error = assert_raises(Kikyo::RubyChecks::CheckError) { sample.up(1, 32) }
    assert_equal "#{PATH}:#{FIRST_LINE + 1}: 32 is out of 0..31", error.message
    error = assert_raises(Kikyo::RubyChecks::CheckError) { sample.up(3, 31) }
    assert_equal "#{PATH}:#{FIRST_LINE + 1}: #{3 << 31} is out of 0..4294967295", error.message
  end

  def test_ruby_checks_of_starts_of_parts
    sample = checked_sample(<<~RUBY)
      #: (Array[u32] a, usize i) -> usize
      def rest(a, i) = a[i, 2].size
    RUBY
    assert_equal 0, sample.rest([1, 2], 2)
    error = assert_raises(Kikyo::RubyChecks::CheckError) { sample.rest([1, 2], 3) }
    assert_equal "#{PATH}:#{FIRST_LINE + 1}: the start 3 is out of the array of 2", error.message
  end

  private

  def checked_sample(body, declarations: '')
    source = module_source(body, declarations:)
    _, functions = CompilerTranslation::PROJECT.translate([PATH], sources: { PATH => source })
    rewriter = Kikyo::RubyChecks::Rewriter.new(source)
    functions.each { rewriter.add(it) }
    sample = Object.new
    functions.each { sample.singleton_class.class_eval(rewriter.rewrite(it.decl.node)) }
    sample
  end

  def module_source(body, declarations: '')
    indent = ->(text) { text.gsub(/^(?=.)/, '      ') }
    # These take the lines before `FIRST_LINE`.
    <<~RUBY
      module Naraku
        class Compiler
          # @rbs!
          #   # @kikyo fields: first last
          #   type code_range = [u32, u32]

          module Sample #{"\n#{indent.call(declarations)}" unless declarations.empty?}
            module_function
      #{indent.call(body)}
          end
        end
      #{TestSources::C_MODULES.gsub(/^(?=.)/, '  ')}
      end
    RUBY
  end

  def translate(body, declarations: '')
    source = module_source(body, declarations:)
    program, functions = CompilerTranslation::PROJECT.translate([PATH], sources: { PATH => source })
    header = Kikyo::CHeader.new(program, functions, path: 'include/naraku/internal/compiler/generated.h').to_s
    [header, Kikyo::CEmitter.new(program, functions, header: 'naraku/internal/compiler/generated.h').source(PATH)]
  end
end
