# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/kikyo/ruby_checks'

# The tests of Kikyo, which translates the compiler from Ruby to C
# (kikyo/lib/kikyo.rb): the C of each construction of the subset, the errors at the
# lines of the Ruby out of it, and the checks in Ruby of what the C takes for
# granted.
class KikyoTest < Minitest::Test
  PATH = 'lib/naraku/compiler/sample.rb'

  # The methods are on the lines from this one of the source of `module_source`.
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
        uint32_t value;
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

  def test_sort_by_and_bsearch_index_call_the_runtime
    header, c = translate(<<~RUBY)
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
    assert_includes header, 'static inline nk_error_t ink_code_range_array_sort('
    assert_includes header, 'return ink_compiler_bsearch_index(array->items, array->len, sizeof(ink_code_range_t), predicate, context);'
    assert_includes c, <<~C
      static int ink_sample_first_after_block(const void* left, const void* right, void* context) {
        (void)context;
        ink_code_range_t item_left = *(const ink_code_range_t*)left;
        ink_code_range_t item_right = *(const ink_code_range_t*)right;
        uint32_t key_left = item_left.first;
        uint32_t key_right = item_right.first;
        return (key_left > key_right) - (key_left < key_right);
      }
    C
    assert_includes c, "typedef struct {\n  uint32_t code;\n} ink_sample_first_after_block_2_context_t;"
    assert_includes c, <<~C
      static bool ink_sample_first_after_block_2(const void* element, void* context) {
        const ink_sample_first_after_block_2_context_t* captured = context;
        uint32_t code = captured->code;
        uint32_t first = ((const ink_code_range_t*)element)->first;
        return first > code;
      }
    C
    assert_includes c, <<~C
      err = ink_code_range_array_dup(compiler, ranges, &sorted);
        if (err != NK_SUCCESS) {
          return err;
        }
        err = ink_code_range_array_sort(compiler, sorted, ink_sample_first_after_block, NULL);
    C
    assert_includes c, <<~C
      ink_sample_first_after_block_2_context_t context = {.code = code};
        *out_result = ink_code_range_array_bsearch_index(sorted, ink_sample_first_after_block_2, &context);
    C
    # A key of two values, compared in order.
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
    assert_includes c, 'return ink_usize_array_sort(compiler, keys, ink_sample_by_size_block, &context);'
  end

  def test_allocations_return_their_errors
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
    assert_includes header, 'nk_error_t ink_sample_single(ink_compiler_t* compiler, uint32_t code, ink_u32_array_t** out_result);'
    assert_includes c, <<~C
      ink_u32_array_t* result;
        err = ink_u32_array_new(compiler, &result);
        if (err != NK_SUCCESS) {
          return err;
        }
        err = ink_u32_array_push(compiler, result, code);
        if (err != NK_SUCCESS) {
          return err;
        }
        *out_result = result;
        return NK_SUCCESS;
    C
    assert_includes c, <<~C
      ink_u32_array_t* single;
        err = ink_sample_single(compiler, code, &single);
        if (err != NK_SUCCESS) {
          return err;
        }
        *out_result = single->len;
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
    assert_includes header, "static inline uint64_t ink_u32_key_hash(const void* key) {\n  " \
                            "return ink_compiler_hash_mix(0, (uint64_t)*(uint32_t const*)key);\n}"
    assert_includes header, 'static inline nk_error_t ink_u32_set_add(ink_compiler_t* compiler, ink_u32_set_t* set, uint32_t item) {'
    assert_includes c, "if (ink_u32_set_include(seen, last)) {\n      continue;\n    }"
    assert_includes c, <<~C
      size_t index = ink_u32_to_u32_array_map_index(result, first);
          if (index < result->len) {
            lasts = result->entries[index].value;
          } else {
            err = ink_u32_array_new(compiler, &lasts);
            if (err != NK_SUCCESS) {
              return err;
            }
            err = ink_u32_to_u32_array_map_put(compiler, result, first, lasts);
    C
    assert_includes c, "for (size_t i = 0; i < value->len; i++) {\n    err = ink_u32_set_add(compiler, seen, value->items[i]);"
    # A key of a tuple, compared by its fields; `||=` as a statement.
    assert_includes header, <<~C
      static inline bool ink_code_range_equal(ink_code_range_t left, ink_code_range_t right) {
        return left.first == right.first && left.last == right.last;
      }
    C
    assert_includes c, <<~C
      ink_code_range_t key = (ink_code_range_t){.first = code, .last = code};
        size_t index = ink_code_range_to_u32_map_index(counts, key);
        if (index == counts->len) {
          err = ink_code_range_to_u32_map_put(compiler, counts, key, 1);
          if (err != NK_SUCCESS) {
            return err;
          }
        }
        return NK_SUCCESS;
    C
  end

  # The loops on the entries and on the values of a Hash, in their order,
  # `include?` of an array of arrays, which compares them by their contents,
  # and the first fields of a tuple assigned to locals.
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

  # A call of a method that may fail whose value is not used writes it to a
  # temporary.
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
      ink_u32_array_t* single;
        err = ink_sample_single(compiler, code, &single);
        if (err != NK_SUCCESS) {
          return err;
        }
        ink_u32_array_t* single_2;
        return ink_sample_single(compiler, code, &single_2);
    C
  end

  def test_types_and_functions_of_the_prelude
    header, c = translate(<<~RUBY)
      #: (Encoding enc, CaseFold case_fold, Array[u32] codes) -> Array[u32]
      def simple_fold(enc, case_fold, codes)
        return codes.freeze if codes.size > Encoding::MAX_FOLD_LEN

        folded = enc.fold(codes[0], case_fold: case_fold.with(kind: :simple), mode: :compat)
        folded == codes ? [codes[0], codes[0]] : folded
      end
    RUBY
    assert_includes header, 'typedef char ink_encoding_max_fold_len_check_t[NK_MAX_FOLD_LEN == 3 ? 1 : -1];'
    assert_includes header, <<~C
      nk_error_t ink_encoding_fold(
        ink_compiler_t* compiler,
        const nk_encoding_t* self,
        uint32_t code,
        nk_case_fold_t case_fold,
        nk_charset_mode_t mode,
        ink_u32_array_t** out_result
      );
    C
    refute_includes header, '} nk_case_fold_t;'
    assert_includes c, "if (codes->len > NK_MAX_FOLD_LEN) {\n    *out_result = codes;"
    assert_includes c, <<~C
      err = ink_encoding_fold(
          compiler,
          enc,
          codes->items[0],
          (nk_case_fold_t){.kind = NK_CASE_FOLD_SIMPLE, .locale = case_fold.locale},
          NK_CHARSET_COMPAT,
          &folded
        );
    C
    assert_includes c, <<~C
      if (ink_u32_array_equal(folded, codes)) {
          err = ink_u32_array_new(compiler, out_result);
          if (err != NK_SUCCESS) {
            return err;
          }
          err = ink_u32_array_push(compiler, *out_result, codes->items[0]);
    C
  end

  def test_raise_of_a_pattern_error
    _, c = translate(<<~RUBY)
      #: (usize offset) -> void
      def fail_at(offset)
        raise PatternError.new(ErrorCode::COMPLEMENT_OF_STRINGS, offset, 1)
      end
    RUBY
    assert_includes c, 'return ink_compiler_error(compiler, NK_ERR_COMPLEMENT_OF_STRINGS, offset, 1);'
  end

  def test_rescue_of_a_function_that_raises_with_a_tuple_and_a_string
    header, c = translate(<<~RUBY)
      #: (Encoding enc, String name, usize offset) -> u32
      def first_code(enc, name, offset)
        _, codes = enc.lookup_char_name(name, mode: :compat, string_escapes: true)
        codes[0]
      rescue Naraku::Error => e
        raise PatternError.new(e.error_code, offset, name.bytesize)
      end
    RUBY
    assert_includes header, "typedef struct {\n  nk_char_name_kind_t kind;\n  ink_u32_array_t* codes;\n} " \
                            'ink_encoding_char_name_t;'
    assert_includes c, <<~C
      nk_error_t ink_sample_first_code(
        ink_compiler_t* compiler,
        const nk_encoding_t* enc,
        ink_u8_array_t* name,
        size_t offset,
        uint32_t* out_result
      ) {
        nk_error_t err;
        ink_encoding_char_name_t char_name;
        err = ink_encoding_lookup_char_name(compiler, enc, name, NK_CHARSET_COMPAT, true, &char_name);
        switch (err) {
          case NK_ERR_INVALID_CHAR_NAME_IN_PATTERN:
          case NK_ERR_CHAR_NAME_NOT_IN_ENCODING_IN_PATTERN:
          case NK_ERR_UNSUPPORTED_CHAR_NAME_IN_PATTERN:
          case NK_ERR_STRING_ESCAPES_REQUIRED:
          {
            nk_error_t e = err;
            return ink_compiler_error(compiler, e, offset, name->len);
          }
          default:
            break;
        }
        if (err != NK_SUCCESS) {
          return err;
        }
        ink_u32_array_t* codes = char_name.codes;
    C
  end

  def test_rescue_of_the_value_of_a_method_and_a_handler_that_goes_on
    _, c = translate(<<~RUBY)
      #: (Encoding enc, String name) -> Encoding::prop_name
      def prop_at(enc, name)
        enc.lookup_prop_name(name, mode: :consistent, class_sets: false, string_escapes: false)
      rescue Naraku::Error
        raise PatternError.new(ErrorCode::COMPLEMENT_OF_STRINGS, 0, name.bytesize)
      end

      #: (Encoding enc, String name, Array[u32] found) -> void
      def note(enc, name, found)
        kind, _number = enc.lookup_prop_name(name, mode: :compat, class_sets: true, string_escapes: true)
        found << 1 if kind == :string
      rescue Naraku::Error
        found << 0
      end
    RUBY
    assert_includes c, <<~C
      err = ink_encoding_lookup_prop_name(compiler, enc, name, NK_CHARSET_CONSISTENT, false, false, out_result);
        switch (err) {
          case NK_ERR_INVALID_CHAR_PROP_NAME_IN_PATTERN:
          case NK_ERR_UNSUPPORTED_CHAR_PROPERTY_IN_PATTERN:
          case NK_ERR_CLASS_SETS_REQUIRED:
          case NK_ERR_STRING_ESCAPES_REQUIRED:
            return ink_compiler_error(compiler, NK_ERR_COMPLEMENT_OF_STRINGS, 0, name->len);
          default:
            break;
        }
        return err;
      }
    C
    assert_includes c, <<~C
      case NK_ERR_STRING_ESCAPES_REQUIRED:
            err = ink_u32_array_push(compiler, found, 0);
            if (err != NK_SUCCESS) {
              return err;
            }
            return NK_SUCCESS;
          default:
            break;
        }
        if (err != NK_SUCCESS) {
          return err;
        }
        nk_prop_name_kind_t kind = prop_name.kind;
    C
  end

  # The exception classes of the methods: `Failed`, and its subclass `Big`.
  EXCEPTIONS = "class Failed < StandardError; end\nclass Big < Failed; end\n"

  def test_exception_classes_raised_and_rescued
    header, c = translate(<<~RUBY, prelude: EXCEPTIONS)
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
    assert_includes c, "  if (x > 10) {\n    return INK_SAMPLE_BIG;\n  }\n  if (x == 0) {\n    return INK_SAMPLE_FAILED;\n  }\n"
    assert_includes c, <<~C
      nk_error_t ink_sample_checked(ink_compiler_t* compiler, uint32_t x, uint32_t* out_result) {
        nk_error_t err;
        err = ink_sample_checked_body(compiler, x, out_result);
        if (err == INK_SAMPLE_BIG) {
          *out_result = 10;
          return NK_SUCCESS;
        }
        if (err == INK_SAMPLE_FAILED) {
          *out_result = 0;
          return NK_SUCCESS;
        }
        return err;
      }
    C
    assert_includes c, <<~C
      nk_error_t ink_sample_note(ink_compiler_t* compiler, uint32_t x, ink_u32_array_t* out) {
        nk_error_t err;
        err = ink_sample_note_body(compiler, x, out);
        if (err == INK_SAMPLE_FAILED || err == INK_SAMPLE_BIG) {
          err = ink_u32_array_push(compiler, out, 0);
          if (err != NK_SUCCESS) {
            return err;
          }
          return NK_SUCCESS;
        }
        return err;
      }
    C
    assert_includes c, 'static nk_error_t ink_sample_checked_body(ink_compiler_t* compiler, uint32_t x, uint32_t* out_result);'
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
        [10, 'or rescue of the exception classes of the translated files (not ArgumentError)'],
      "#{raises}#: (u32 x) -> u32\ndef f(x)\n  check(x)\nrescue Big\n  0\nrescue Failed\n  1\nend\n" =>
        [12, 'f rescues Failed, but its statements before rescue raise none of it'],
      "#{raises}#: (u32 x) -> u32\ndef g(x)\n  check(x)\nrescue Failed\n  0\nend\n" \
      "#: (u32 x) -> u32\ndef f(x)\n  g(x)\nrescue Big\n  0\nend\n" =>
        [16, 'f rescues Big, but its statements before rescue raise none of it'],
    }.each do |body, (line, message)|
      error = assert_raises(Kikyo::Error, body) { translate(body, prelude: EXCEPTIONS) }
      assert error.message.start_with?("#{PATH}:#{FIRST_LINE + EXCEPTIONS.lines.size + line}: "),
             "#{body}: #{error.message}"
      assert_includes error.message, message, body
    end
    {
      "class Odd < ArgumentError; end\n" => 'of StandardError or of an exception class before it',
      "class Late < Later; end\nclass Later < StandardError; end\n" =>
        'of StandardError or of an exception class before it',
      "class Full < StandardError\n  X = 1\nend\n" => 'the exception class Naraku::Compiler::Sample::Full has no body',
    }.each do |prelude, message|
      error = assert_raises(Kikyo::Error, prelude) { translate("#: () -> u32\ndef f = 0\n", prelude:) }
      assert error.message.start_with?("#{PATH}:#{FIRST_LINE - 1}: "), "#{prelude}: #{error.message}"
      assert_includes error.message, message, prelude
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

  # The comment of a statement of Ruby that is several of C is written once.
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

  # A temporary of C named after a method takes `_` after a keyword of C, and
  # a choice of a value of a local is of the range of the type of the local.
  def test_keywords_of_c_and_choices_of_locals
    _, c = translate(<<~RUBY)
      #: (Array[u32] a) -> usize
      def goto(a) = (a << 1).size

      #: (Array[u32] a) -> usize
      def twice(a) = goto(a) * 2

      #: (u32 x, bool b) -> u32
      def pick(x, b) = b ? x : 0
    RUBY
    assert_includes c, "  size_t goto_;\n  err = ink_sample_goto(compiler, a, &goto_);\n"
    assert_includes c, '  return b ? x : 0;'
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

      #: (Counter counter, node_type type) -> bool
      def check(counter, type) = type == :literal && counter.above?(counter.count)
    RUBY
    assert_includes header, "typedef struct {\n  uint32_t count;\n  uint32_t step;\n} ink_sample_counter_t;"
    assert_includes c, "bool ink_sample_check(ink_sample_counter_t* counter, nk_node_type_t type) {\n  " \
                       'return type == NK_NODE_TYPE_LITERAL && ink_sample_counter_above(counter, counter->count);'
  end

  def test_sets_of_bits
    header, c = translate(<<~RUBY, prelude: <<~TYPES)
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
      #   %a{bits: 130}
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

  # The constants of integers computed by Kikyo, and a constant String: a
  # function of its bytes in static arrays.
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

  # The number of the bits of a set and its bit length, a divisor that may be
  # 0, and the sort of arrays of arrays, which are compared with an array
  # literal.
  def test_counts_of_bits_divisors_and_sorts_of_arrays
    header, c = translate(<<~RUBY, prelude: <<~TYPES)
      #: (bits set, u64 a, u64 b) -> usize
      def weigh(set, a, b) = set.to_s(2).count('1') + set.bit_length + (a / b)

      #: (Array[Array[u8]] literals) -> bool
      def sorted?(literals) = literals.sort == literals && literals[0] == [1, 2]
    RUBY
      # @rbs!
      #   %a{bits: 130}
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
      ink_u8_array_t* item_left = *(ink_u8_array_t* const*)left;
        ink_u8_array_t* item_right = *(ink_u8_array_t* const*)right;
        ink_u8_array_t* key_left = item_left;
        ink_u8_array_t* key_right = item_right;
        int order = ink_u8_array_compare(key_left, key_right);
        return order;
    C
    assert_includes c, 'err = ink_u8_array_array_sort(compiler, sorted, ink_sample_sorted_block, NULL);'
    assert_includes c, 'both = ink_u8_array_equal(literals->items[0], array);'
  end

  # `between?` of a variable: two comparisons.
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
    assert_includes c, 'err = ink_u32_array_slice(compiler, a, 1, 2, &part);'
    assert_includes c, <<~C
      void* allocated = NULL;
        err = ink_compiler_alloc(compiler, sizeof(ink_sample_counter_t), &allocated);
        if (err != NK_SUCCESS) {
          return err;
        }
        ink_sample_counter_t* counter = (ink_sample_counter_t*)allocated;
        *counter = (ink_sample_counter_t){0};
        INK_ASSERT(part->len <= UINT32_MAX);
        ink_sample_counter_init(counter, (uint32_t)part->len);
        INK_ASSERT(shift < 32);
        *out_result = (x | 0x80) ^ ((counter->count & 0xFF) >> shift);
    C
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
      ink_sample_counter_t* counter = (ink_sample_counter_t*)allocated;
        *counter = (ink_sample_counter_t){0};
        ink_sample_counter_init(counter, count);
        *out_result = counter;
        return NK_SUCCESS;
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
    # The condition is in an else, which ends after the if in it.
    assert_includes c, "  } else {\n    ink_u32_array_t* copy;\n"
    assert_includes c, "      }\n    }\n  }\n  return NK_SUCCESS;\n"
  end

  def test_a_method_of_a_struct_of_the_prelude_and_negative_integers
    _, c = translate(<<~RUBY)
      #: (CaseFold case_fold, i32 depth) -> u32
      def mode_of(case_fold, depth)
        mode, = case_fold.to_ext_values
        depth.negative? ? 0 : mode
      end
    RUBY
    assert_includes c, "ink_case_fold_ext_t ext = ink_case_fold_to_ext_values(case_fold);\n"
    assert_includes c, "return depth < 0 ? 0 : mode;\n"
  end

  WRAPPINGS = <<~RUBY
    Wrapped = Data.define(
      :inner #: shape
    )

    # @rbs!
    #   type wrapping = Wrapped | Empty
  RUBY

  def test_a_value_of_a_class_of_a_union
    _, c = translate(<<~RUBY, prelude: "#{SHAPES}\n#{WRAPPINGS}")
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
    # A class of a union, where a value of the union goes.
    assert_includes c, "(ink_sample_shape_t){.tag = INK_SAMPLE_SHAPE_MARK, .as.mark.code = 1}\n"
    # A value of a union in one: its fields designated one by one as well.
    assert_includes c, <<~C
      return (ink_sample_wrapping_t){
          .tag = INK_SAMPLE_WRAPPING_WRAPPED,
          .as.wrapped.inner.tag = INK_SAMPLE_SHAPE_LEAF,
          .as.wrapped.inner.as.leaf.code = code
        };
    C
  end

  def test_enums_and_structs
    header, c = translate(<<~RUBY, prelude: <<~TYPES)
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
    RUBY
      # @rbs!
      #   type kind = :small | :large
    TYPES
    assert_includes header, "typedef enum {\n  INK_SAMPLE_KIND_SMALL,\n  INK_SAMPLE_KIND_LARGE,\n} ink_sample_kind_t;"
    assert_includes header, "typedef struct {\n  ink_sample_kind_t kind;\n  size_t size;\n} ink_sample_item_t;"
    assert_includes c, <<~C
      switch (item.kind) {
          case INK_SAMPLE_KIND_SMALL:
            return 1;
          case INK_SAMPLE_KIND_LARGE:
          default:
            return item.size;
        }
    C
  end

  # The classes of Data of a union, and a union of them.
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
    header, c = translate(<<~RUBY, prelude: SHAPES)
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
    # An arm of two classes that reads a field is an arm for each.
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

  def test_values_or_nil
    header, c = translate(<<~RUBY, prelude: "#{SHAPES}\n# @rbs!\n#   %a{fields: low high}\n#   type span = [u32, u32]\n")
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
    # A u32? is held in 64 bits, whose largest value is nil, and every u32 is
    # a value of it; nil of a usize? is SIZE_MAX, which a usize is asserted
    # not to be.
    assert_includes c, "ink_sample_span_optional_t ink_sample_span_below(uint64_t limit, ink_u32_array_t* codes) {\n  " \
                       "if (limit == UINT64_MAX || codes->len == 0) {\n    " \
                       "return (ink_sample_span_optional_t){.present = false};\n  }\n"
    # clang-format puts the type of the compound literal on a line of its own.
    assert_includes c, "  return (\n    ink_sample_span_optional_t\n  ){.present = true, " \
                       ".value = (ink_sample_span_t){.low = codes->items[0], .high = (uint32_t)limit}};\n"
    assert_includes c, "uint64_t ink_sample_some(uint32_t code) {\n  return code;\n}"
    assert_includes c, 'return index != SIZE_MAX ? index : 0;'
    assert_includes c, "size_t ink_sample_some_index(size_t index) {\n  INK_ASSERT(index != SIZE_MAX);\n  return index;\n}"
    assert_includes c, 'return (upper == UINT64_MAX || (uint32_t)upper > 0) && s.tag == INK_SAMPLE_SHAPE_LEAF && ' \
                       's.as.leaf.code % 2 != 0;'
  end

  def test_arrays_of_values_or_nil_strings_of_no_bytes_and_tuples_into_instance_variables
    header, c = translate(<<~RUBY, prelude: "# @rbs!\n#   %a{fields: low high}\n#   type span = [usize, usize?]\n")
      class Bounds
        attr_reader :low #: usize
        attr_reader :high #: usize?

        #: (span s) -> void
        def initialize(s)
          @low, @high = s
        end
      end

      #: (Encoding enc, u32 code) -> String
      def bytes_of(enc, code)
        result = enc.encode_with_status(code)
        status = result.status
        bytes = result.bytes
        status == :ok && !bytes.empty? ? bytes : ''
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
    assert_includes c, "  if (status == NK_ENCODE_OK && bytes->len != 0) {\n    *out_result = bytes;\n  } else {\n    " \
                       "err = ink_u8_array_new(compiler, out_result);\n"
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
    # nil of an Array is NULL, and a block of any? takes the fields of a
    # tuple, as one of each.
    assert_includes c, "      uint32_t first = ranges->items[i].first;\n      uint32_t last = ranges->items[i].last;\n      " \
                       "if (first == 0 || last > 0x7F) {\n"
    assert_includes c, "  if (either) {\n    return NULL;\n  }\n  return small ? ranges : NULL;\n"
    # A String of the bytes of an array of u8 is a copy of it.
    assert_includes c, "  if (ranges == NULL) {\n    *out_result = NULL;\n"
    assert_includes c, 'err = ink_u8_array_dup(compiler, table, &copy);'
    # A case of T? without else is nil where no arm is taken.
    assert_includes c, "    default:\n      *out_result = NULL;\n      return NK_SUCCESS;\n"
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
    # nil of an instance is NULL, as of an Array.
    assert_includes header, "  ink_sample_counter_t* counter;\n} ink_sample_tally_t;"
    assert_includes c, "  self->counter = NULL;\n  if (counted) {\n"
    assert_includes c, "  ink_sample_counter_t* counter = self->counter;\n  if (counter == NULL) {\n    return 0;\n  }\n  " \
                       "return counter->count;\n"
  end

  def test_bit_lengths_keys_of_hashes_and_constants_of_a_case
    header, c = translate(<<~RUBY, prelude: "LOW = 1 #: u32\nHIGH = 2 #: u32\n")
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
    # The bits of a difference, asserted not to be negative, are those of a
    # u64; those of a u32 are a u32.
    assert_includes c, "  INK_ASSERT((int64_t)max - min >= 0);\n  " \
                       "uint64_t total = ink_bit_length_u64((uint64_t)((int64_t)max - min));\n"
    assert_includes header, "static inline uint32_t ink_bit_length_u32(uint32_t x) {\n"
    # each_key reads the keys of the entries.
    assert_includes c, "  for (size_t i = 0; i < counts->len; i++) {\n    uint32_t kind = counts->entries[i].key;\n"
    # The constants of an integer are the values of the arms of a case.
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

  def test_a_compound_literal_too_long_for_its_line_as_an_argument
    _, c = translate(<<~RUBY, prelude: "# @rbs!\n#   %a{fields: low high}\n#   type span = [usize, usize?]\n")
      #: (Array[span] spans, usize lowest_code_of_the_span_that_is_read_first, usize? highest_code_of_the_span_that_is_read_last) -> void
      def add(spans, lowest_code_of_the_span_that_is_read_first, highest_code_of_the_span_that_is_read_last)
        spans << [lowest_code_of_the_span_that_is_read_first, highest_code_of_the_span_that_is_read_last]
      end
    RUBY
    # clang-format puts the type of the compound literal on a line of its own.
    assert_includes c, "    spans,\n    (\n      ink_sample_span_t\n    ){.low = lowest_code_of_the_span_that_is_read_first, " \
                       ".high = highest_code_of_the_span_that_is_read_last}\n  );\n"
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
      error = assert_raises(Kikyo::Error, body) { translate(body, prelude: SHAPES) }
      # The declarations (and a blank line) are before the method.
      assert error.message.start_with?("#{PATH}:#{FIRST_LINE + SHAPES.lines.size + line}: "), "#{body}: #{error.message}"
      assert_includes error.message, message, body
    end
  end

  # The classes and the types of the results of the stages, whose copies
  # share the objects that they share (the keys of the Hash are the elements
  # of the array).
  STAGES = <<~RUBY
    Leaf = Data.define(
      :strs #: Array[String]
    )

    Mark = Data.define(
      :code #: u32
    )

    # @rbs!
    #   %a{fields: strs count}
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

  def test_stages_in_arenas_of_their_own
    header, c = translate(<<~RUBY, prelude: STAGES)
      #: (Array[u32] codes, u32 n) -> u32
      def compile(codes, n)
        table = build(codes)
        made = made_of(table)
        made.count + n
      end

      #: %a{stage} (Array[u32] codes) -> Table
      def build(codes) = Table.new

      #: %a{stage} (Table table) -> Made
      def made_of(table) = Made.new([table.strs, 1], Leaf.new(table.strs), 0)
    RUBY
    assert_includes c, <<~C
      nk_error_t ink_sample_compile(ink_compiler_t* compiler, ink_u32_array_t* codes, uint32_t n, uint32_t* out_result) {
        nk_error_t err;
        ink_sample_table_t* table;
        ink_compiler_begin_stage(compiler);
        err = ink_sample_build(compiler, codes, &table);
        if (err != NK_SUCCESS) {
          ink_compiler_fail_stage(compiler);
          return err;
        }
        ink_compiler_copy_stage(compiler);
        err = ink_sample_table_copy(compiler, table, &table);
        ink_compiler_end_stage(compiler);
        if (err != NK_SUCCESS) {
          return err;
        }
        ink_sample_made_t made;
        ink_compiler_begin_stage(compiler);
        made = ink_sample_made_of(table);
        ink_compiler_copy_stage(compiler);
        err = ink_sample_made_copy(compiler, made, &made);
        ink_compiler_end_stage(compiler);
        if (err != NK_SUCCESS) {
          return err;
        }
    C
    # An object is copied once, with its items as many as they are.
    assert_includes header, <<~C
      static inline nk_error_t
      ink_u8_array_array_copy(ink_compiler_t* compiler, const ink_u8_array_array_t* value, ink_u8_array_array_t** out_value) {
        void* copy;
        bool fresh;
        nk_error_t err = ink_compiler_copy(compiler, value, sizeof(ink_u8_array_array_t), &copy, &fresh);
        if (err != NK_SUCCESS) {
          return err;
        }
        *out_value = (ink_u8_array_array_t*)copy;
        if (!fresh) {
          return NK_SUCCESS;
        }
        ink_u8_array_array_t* array = *out_value;
        *array = (ink_u8_array_array_t){NULL, 0, 0};
        if (value->len == 0) {
          return NK_SUCCESS;
        }
        void* items;
        err = ink_compiler_dup(compiler, value->items, value->len * sizeof(ink_u8_array_t*), &items);
        if (err != NK_SUCCESS) {
          return err;
        }
        array->items = (ink_u8_array_t**)items;
        array->len = value->len;
        array->cap = value->len;
        for (size_t i = 0; i < value->len; i++) {
          err = ink_u8_array_copy(compiler, value->items[i], &array->items[i]);
    C
    # The keys of a Hash, and its hash table as it is.
    assert_includes header, <<~C
        for (size_t i = 0; i < map->len; i++) {
          err = ink_u8_array_copy(compiler, value->entries[i].key, &map->entries[i].key);
          if (err != NK_SUCCESS) {
            return err;
          }
        }
        if (value->slots.len > 0) {
          void* slots;
          err = ink_compiler_dup(compiler, value->slots.items, value->slots.len * sizeof(size_t), &slots);
          if (err != NK_SUCCESS) {
            return err;
          }
          map->slots = (ink_compiler_slots_t){(size_t*)slots, value->slots.len};
        }
        return NK_SUCCESS;
      }
    C
    assert_includes header, <<~C
        ink_sample_table_t* instance = *out_value;
        err = ink_u8_array_array_copy(compiler, value->strs, &instance->strs);
        if (err != NK_SUCCESS) {
          return err;
        }
        err = ink_u8_array_to_u32_map_copy(compiler, value->index, &instance->index);
        if (err != NK_SUCCESS) {
          return err;
        }
        return ink_u32_set_copy(compiler, value->seen, &instance->seen);
      }
    C
    # A tuple or nil, a union, and a Struct of them.
    assert_includes header, <<~C
        *out_value = value;
        if (!value.present) {
          return NK_SUCCESS;
        }
        return ink_sample_counted_copy(compiler, value.value, &out_value->value);
      }
    C
    assert_includes header, <<~C
      ink_sample_shape_copy(ink_compiler_t* compiler, ink_sample_shape_t value, ink_sample_shape_t* out_value) {
        *out_value = value;
        switch (value.tag) {
          case INK_SAMPLE_SHAPE_LEAF:
            return ink_sample_leaf_copy(compiler, value.as.leaf, &out_value->as.leaf);
          default:
            return NK_SUCCESS;
        }
      }
    C
    assert_includes header, <<~C
      ink_sample_made_copy(ink_compiler_t* compiler, ink_sample_made_t value, ink_sample_made_t* out_value) {
        nk_error_t err;
        *out_value = value;
        err = ink_sample_counted_optional_copy(compiler, value.counted, &out_value->counted);
        if (err != NK_SUCCESS) {
          return err;
        }
        return ink_sample_shape_copy(compiler, value.shape, &out_value->shape);
      }
    C
    # The types without objects of the arena have no copies.
    refute_includes header, 'ink_sample_mark_copy'
  end

  def test_errors_of_stages
    stage = "\n#: %a{stage} (Array[u32] codes) -> Array[Array[u32]]\ndef double(codes) = [codes, codes]\n"
    {
      "#: (Array[u32] codes) -> usize\ndef f(codes)\n  doubled = double(codes)\n  codes.size + doubled.size\nend\n" =>
        [4, 'codes is read after the stage double, which frees the arena of the variables of its caller'],
      "#: (Array[u32] codes) -> usize\ndef f(codes) = double(codes).size\n" =>
        [2, 'double is a stage: it is called as a statement of the body of its caller'],
      "#: (Array[u32] codes) -> usize\ndef f(codes)\n  double(codes)\n  0\nend\n" =>
        [3, 'the value of the stage double is assigned to a local'],
      "#: (Array[u32] codes) -> usize\ndef g(codes) = f(codes)\n#: (Array[u32] codes) -> usize\ndef f(codes)\n  " \
      "doubled = double(codes)\n  doubled.size\nend\n" =>
        [2, 'Naraku::Compiler::Sample.f calls a stage, which frees the arena of its caller'],
      "class Counter\n  #: (Array[u32] codes) -> usize\n  def f(codes)\n    doubled = Sample.double(codes)\n    " \
      "doubled.size\n  end\nend\n" =>
        [4, 'f calls a stage: it is a method of a module or a singleton method'],
      "#: %a{fast} (Array[u32] codes) -> Array[Array[u32]]\ndef g(codes) = [codes, codes]\n" =>
        [2, 'an annotation out of the subset of a method: %a{fast}'],
      "class Node\n  attr_reader :next_node #: Node?\n\n  #: () -> void\n  def initialize\n    @next_node = nil\n  " \
      "end\nend\n\n#: %a{stage} () -> Node\ndef make = Node.new\n" =>
        [11, 'the result of the stage make has Naraku::Compiler::Sample::Node, which has itself in it'],
    }.each do |body, (line, message)|
      error = assert_raises(Kikyo::Error, body) { translate(body + stage) }
      assert error.message.start_with?("#{PATH}:#{FIRST_LINE + line - 1}: "), "#{body}: #{error.message}"
      assert_includes error.message, message, body
    end
  end

  def test_two_types_of_a_name_in_c
    prelude = "Range = Data.define(\n  :first #: u32\n)\n\n# @rbs!\n#   %a{fields: first last}\n#   type range = [u32, u32]\n"
    error = assert_raises(Kikyo::Error) { translate("#: (Range a, range b) -> u32\ndef f(a, b) = a.first + b[0]\n", prelude:) }
    assert_includes error.message, 'are ink_sample_range_t in C'
  end

  def test_a_break_of_a_loop_in_a_case_is_an_if_chain
    _, c = translate(<<~RUBY, prelude: "# @rbs!\n#   type kind = :small | :large\n")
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

  def test_errors_at_the_lines_of_the_ruby
    {
      "#: (Array[u32] a) -> void\ndef f(a)\n  a.map { it + 1 }\nend\n" => [3, 'a call with a block out of the subset: map'],
      "def f(a) = a\n" => [1, 'the method f needs its type'],
      "#: (Array[u32] a) -> void\ndef f(a)\n  x = 0\nend\n" => [3, 'the type of x is not known'],
      "#: (string s) -> void\ndef f(s) = nil\n" => [2, 'unknown type: string'],
      "#: (Array[u32] a) -> Array[u32]\ndef f(a) = [1, *a]\n" => [2, 'a splat is out of the subset'],
      "#: () -> Hash[u32, u32]\ndef f = { 1 => 2 }\n" => [2, 'a hash literal of the subset is empty'],
      "#: (Hash[u32, bool] h) -> bool\ndef f(h) = h[1] ||= true\n" => [2, '||= of a Hash of bool'],
      "#: (Hash[Set[u32], u32] h) -> void\ndef f(h)\nend\n" => [2, 'the keys of Hash[Set[u32], u32] are not compared'],
      "#: (Encoding enc, CaseFold case_fold) -> void\ndef f(enc, case_fold)\n  " \
      "enc.unfold([0x61], case_fold:, exact: true, mode: :compat)\nend\n" =>
        [3, 'takes the keywords case_fold:, mode:, exact: in this order'],
      "#: () -> u32\ndef f = nil\n" => [2, 'nil is of T? (not u32)'],
      "#: () -> bool?\ndef f = nil\n" => [2, 'a type out of the subset: bool? (nil of bool)'],
      "#: () -> u64?\ndef f = nil\n" => [2, 'a type out of the subset: u64? (nil of u64)'],
      "#: (i64 x, usize y) -> bool\ndef f(x, y) = x < y\n" => [2, 'i64 that may be negative is compared with usize'],
      "#: (i64 x) -> i64\ndef f(x) = x / 2\n" => [2, '/ of the subset is of a value that is not negative'],
      "#: (u32 x) -> u8\ndef f(x) = 300\n" => [2, '300 is out of u8'],
      "#: (Array[u32] a) -> void\ndef f(a)\n  a.sort!\nend\n" => [3, 'a method of an array out of the subset: sort!'],
      "#: () -> void\ndef f\n  x = {} #: u32\nend\n" => [3, 'a hash literal needs its type from where it goes (u32)'],
      "#: (u32 x) -> u32\ndef f(x) = x.zero? ? 0 : g(x - 1)\n#: (u32 x) -> u32\ndef g(x) = f(x)\n" =>
        [4, 'a recursion: Naraku::Compiler::Sample.g calls Naraku::Compiler::Sample.f'],
      "#: (Array[u32] a) -> usize\ndef f(a)\n  a.bsearch_index { it > 1 }\nend\n" => [3, 'bsearch_index gives nil'],
      "#: (Array[u32] a) -> Array[u32]\ndef f(a)\n  a.sort_by { it > 1 }\nend\n" =>
        [3, 'a key of sort_by is an integer or an array literal of integers, not bool'],
      "#: (Array[u32] a) -> Array[u32]\ndef f(a) = a.sort_by { g(it) }\n#: (u32 x) -> u32\n" \
      "def g(x)\n  raise PatternError.new(ErrorCode::COMPLEMENT_OF_STRINGS, 0, 0) if x.zero?\n\n  x\nend\n" =>
        [2, 'a block of sort_by or bsearch_index cannot fail'],
      "#: (Array[u32] a) -> Array[u32]\ndef f(a) = a.sort_by!(&:itself)\n" => [2, 'sort_by! is a statement'],
      "#: (String s) -> usize\ndef f(s) = s.size\n" => [2, 'a method of a String out of the subset: size'],
      "#: (Encoding enc, String s) -> Encoding::prop_name\ndef f(enc, s)\n  " \
      "enc.lookup_prop_name(s, mode: :compat, class_sets: false, string_escapes: false)\nend\n" =>
        [3, 'raises Naraku::Error: it is called once in a method that ends with rescue Naraku::Error'],
      "#: (Encoding enc, String s) -> Encoding::prop_name\ndef f(enc, s)\n  " \
      "enc.lookup_prop_name(s, mode: :compat, class_sets: false, string_escapes: false)\nrescue StandardError\n  " \
      "raise PatternError.new(ErrorCode::COMPLEMENT_OF_STRINGS, 0, 0)\nend\n" =>
        [4, 'a rescue of the subset ends a method: rescue Naraku::Error'],
      "#: (u32 x) -> u32\ndef f(x)\n  x\nrescue Naraku::Error\n  0\nend\n" =>
        [4, 'f rescues Naraku::Error, but calls no function that raises it'],
      "#: (Encoding enc, String s) -> u32\ndef f(enc, s)\n  a, b, c = enc.lookup_prop_name(s, mode: :compat, " \
      "class_sets: false, string_escapes: false)\n  b\nrescue Naraku::Error\n  0\nend\n" =>
        [3, 'or a tuple of as many fields (not Naraku::Encoding::prop_name)'],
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
    _, functions = Kikyo.translate([PATH], sources: { PATH => source })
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

  # A divisor that may be 0 is checked not to be (Ruby would raise
  # ZeroDivisionError, and C would be undefined).
  def test_ruby_checks_of_divisors
    source = module_source(<<~RUBY)
      #: (u64 a, u64 b) -> u64
      def share(a, b) = a / b
    RUBY
    _, functions = Kikyo.translate([PATH], sources: { PATH => source })
    rewriter = Kikyo::RubyChecks::Rewriter.new(source)
    rewriter.add(functions[0])
    sample = Object.new
    sample.singleton_class.class_eval(rewriter.rewrite(functions[0].decl.node))
    assert_equal 2, sample.share(4, 2)
    error = assert_raises(Kikyo::RubyChecks::CheckError) { sample.share(4, 0) }
    assert_equal "#{PATH}:#{FIRST_LINE + 1}: 0 is out of 1..18446744073709551615", error.message
  end

  private

  # The source of the methods `body` in a module of the compiler, after the
  # declarations `prelude` and the type of the code ranges.
  def module_source(body, prelude: '')
    indent = ->(text) { text.gsub(/^(?=.)/, '      ') }
    # The type of the code ranges and the opening of the module take the
    # lines before `FIRST_LINE` (with `prelude` on the line of the module).
    <<~RUBY
      module Naraku
        class Compiler
          # @rbs!
          #   %a{fields: first last}
          #   type code_range = [u32, u32]

          module Sample #{"\n#{indent.call(prelude)}" unless prelude.empty?}
            module_function
      #{indent.call(body)}
          end
        end
      end
    RUBY
  end

  def translate(body, prelude: '')
    source = module_source(body, prelude:)
    program, functions = Kikyo.translate([PATH], sources: { PATH => source })
    header = Kikyo::CHeader.new(program, functions, path: 'include/naraku/internal/compiler.h').to_s
    [header, Kikyo::CEmitter.new(program, functions, header: 'naraku/internal/compiler.h').source(PATH)]
  end
end
