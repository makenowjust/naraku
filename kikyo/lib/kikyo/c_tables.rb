# frozen_string_literal: true

require_relative 'c_code'
require_relative 'escapes'
require_relative 'ir'

module Kikyo
  # Writes the functions of the Hashes and the Sets of the header, and those
  # that compare and hash their keys by their contents, as Ruby does: an
  # integer, an enum or a bool by its value, a tuple or a Struct by its
  # fields, and an array by its length and its elements (`==` of two arrays
  # compares them so too).
  #
  # The entries of a Hash or a Set are in an array, in the order in which
  # they were added, and the slots of a hash table hold their indices
  # (`ink_compiler_table_find` and `ink_compiler_table_add` of
  # src/compiler/runtime.c, which take the functions of the keys). It also
  # writes the functions of `clear` of the Arrays, the Hashes and the Sets
  # that the functions clear (`Escapes::Clears.types`).
  class CTables
    include CCode

    def initialize(types, functions)
      @types = types
      @functions = functions
    end

    def write(out)
      tables = @types.select { it.is_a?(Types::Map) || it.is_a?(Types::Set) }
      uniqs = uniq_arrays
      included = included_arrays
      # A String is hashed as the array of its bytes.
      keys = [*tables.map(&:key), *uniqs.map(&:elem)].map { Types.storage(it) }.uniq
      hashed = closure(keys)
      compared = closure([*compared_arrays, *included.map(&:elem)])
      @types.each do |type|
        next if Types.scalar?(type)

        hash_function(out, type) if hashed.include?(type)
        equal_function(out, type) if hashed.include?(type) || compared.include?(type)
      end
      keys.each { key_functions(out, it) }
      used = used_functions
      tables.each do |type|
        table_new(out, type)
        table_index(out, type)
        type.is_a?(Types::Map) ? map_put(out, type) : set_add(out, type)
        table_include(out, type) if used.include?(type)
      end
      uniqs.each { array_uniq(out, it) }
      included.each { array_include(out, it) }
      Escapes::Clears.types(@functions).each { it.is_a?(Types::Array) ? array_clear(out, it) : table_clear(out, it) }
    end

    private

    # The types of the arrays whose `include?` the functions call, of the
    # elements compared by a function of their contents (those of the
    # integers, the enums and the bools are with the other functions of the
    # arrays).
    def included_arrays
      found = []
      @functions.each do |function|
        IR.walk(function.body) do |ir|
          found << Types.storage(ir.array.type) if ir.is_a?(IR::Contains) && !Types.scalar?(ir.array.type.elem)
        end
      end
      found.uniq
    end

    # The types of the arrays that the functions compare by `==` or `!=`.
    def compared_arrays
      found = []
      @functions.each do |function|
        IR.walk(function.body) do |ir|
          found << ir.left.type if ir.is_a?(IR::Compare) && ir.left.type.is_a?(Types::Array)
        end
      end
      found.uniq
    end

    # The types of the arrays whose `uniq` the functions call.
    def uniq_arrays
      found = []
      @functions.each do |function|
        IR.walk(function.body) { found << Types.storage(it.type) if it.is_a?(IR::Uniq) }
      end
      found.uniq
    end

    # The types of `types` and of their parts.
    def closure(types)
      found = []
      visit = lambda do |type|
        return if found.include?(type)

        found << type
        case type
        when Types::Tuple, Types::Record then type.types.each { visit.call(it) }
        when Types::Array then visit.call(type.elem)
        end
      end
      types.each { visit.call(it) }
      found
    end

    # The tables whose `key?` or `include?` the functions call.
    def used_functions
      found = []
      @functions.each do |function|
        IR.walk(function.body) { found << it.map.type if it.is_a?(IR::MapHas) }
      end
      found
    end

    def stem(type) = Types.c_stem(type)

    # The C of the hash `hash` with the value `value` of `type` mixed in.
    def hash_of(type, hash, value)
      return Call.new('ink_compiler_hash_mix', [text(hash), text("(uint64_t)#{value}")]) if Types.scalar?(type)

      Call.new("#{stem(type)}_hash", [text(hash), text(value)])
    end

    # The C of whether the values `left` and `right` of `type` are equal.
    def equal_of(type, left, right)
      return text("#{left} == #{right}", EQUALITY) if Types.scalar?(type)

      Call.new("#{stem(type)}_equal", [text(left), text(right)])
    end

    def hash_function(out, type)
      c = Types.c_value(type)
      const_c = type.is_a?(Types::Array) ? "const #{c}" : c
      out.line
      out.doc(['Mixes `value` into `hash`, by its contents.'])
      params = [text('uint64_t hash'), text("#{const_c} value")]
      out.function_head('static inline uint64_t', Call.new("#{stem(type)}_hash", params), ' {')
      out.indented do
        case type
        when Types::Array
          out.line('hash = ink_compiler_hash_mix(hash, (uint64_t)value->len);')
          out.line('for (size_t i = 0; i < value->len; i++) {')
          out.indented { out.statement('hash = ', hash_of(type.elem, 'hash', 'value->items[i]'), ';') }
          out.line('}')
        else
          type.fields.zip(type.types).each { |field, t| out.statement('hash = ', hash_of(t, 'hash', "value.#{field}"), ';') }
        end
        out.line('return hash;')
      end
      out.line('}')
    end

    def equal_function(out, type)
      c = Types.c_value(type)
      const_c = type.is_a?(Types::Array) ? "const #{c}" : c
      out.line
      out.doc(['Whether `left` and `right` are equal, by their contents (`left == right`).'])
      params = [text("#{const_c} left"), text("#{const_c} right")]
      out.function_head('static inline bool', Call.new("#{stem(type)}_equal", params), ' {')
      out.indented do
        case type
        when Types::Array
          out.line('if (left->len != right->len) {')
          out.indented { out.line('return false;') }
          out.line('}')
          out.line('for (size_t i = 0; i < left->len; i++) {')
          out.indented do
            unequal =
              if Types.scalar?(type.elem) then 'left->items[i] != right->items[i]'
              else "!#{equal_of(type.elem, 'left->items[i]', 'right->items[i]').flat}"
              end
            out.line("if (#{unequal}) {")
            out.indented { out.line('return false;') }
            out.line('}')
          end
          out.line('}')
          out.line('return true;')
        else
          tests = type.fields.zip(type.types).map { |field, t| operand(equal_of(t, "left.#{field}", "right.#{field}"), AND) }
          out.statement('return ', Chain.new('&&', tests, AND), ';')
        end
      end
      out.line('}')
    end

    # The functions of the keys at pointers that the hash table takes
    # (`ink_compiler_hash_t` and `ink_compiler_equal_t`).
    def key_functions(out, type)
      c = Types.c_value(type)
      out.line
      out.doc(['The hash of the key at `key` (`ink_compiler_hash_t`).'])
      out.line("static inline uint64_t #{stem(type)}_key_hash(const void* key) {")
      out.indented { out.statement('return ', hash_of(type, '0', "*(#{c} const*)key"), ';') }
      out.line('}')
      out.line
      out.doc(['Whether the keys at `left` and `right` are equal (`ink_compiler_equal_t`).'])
      out.line("static inline bool #{stem(type)}_key_equal(const void* left, const void* right) {")
      out.indented { out.statement('return ', equal_of(type, "*(#{c} const*)left", "*(#{c} const*)right"), ';') }
      out.line('}')
    end

    def table_new(out, type)
      out.line
      out.doc(["Makes an empty #{type.is_a?(Types::Map) ? 'Hash (`{}`)' : 'Set (`Set.new`)'}."])
      params = [text('ink_compiler_t* compiler'), text('nk_arena_t* arena'), text("#{type.c}** out_table")]
      out.function_head('static inline nk_error_t', Call.new(array_fn(type, :new), params), ' {')
      out.indented do
        out.line('void* table;')
        call_line(out, 'nk_error_t err = ', 'ink_compiler_alloc', ['compiler', 'arena', "sizeof(#{type.c})", '&table'])
        return_on_error(out)
        out.line("*out_table = (#{type.c}*)table;")
        out.line("**out_table = (#{type.c}){NULL, 0, 0, {NULL, 0}};")
        out.line('return NK_SUCCESS;')
      end
      out.line('}')
    end

    def array_clear(out, type)
      out.line
      out.doc(['Empties `array` (`array.clear`): its items are put back into the arena of `compiler` that has them.'])
      params = [text('ink_compiler_t* compiler'), text("#{type.c}* array")]
      out.function_head('static inline void', Call.new(array_fn(type, :clear), params), ' {')
      out.indented do
        call_line(out, '', 'ink_compiler_put_back', ['compiler', 'array->items', "array->cap * sizeof(#{Types.c_value(type.elem)})"])
        out.line("*array = (#{type.c}){NULL, 0, 0};")
      end
      out.line('}')
    end

    def table_clear(out, type)
      out.line
      out.doc(["Empties `table` (`#{type.is_a?(Types::Map) ? 'hash' : 'set'}.clear`): its entries and its hash table are put " \
               'back into the arena of `compiler` that has them.'])
      params = [text('ink_compiler_t* compiler'), text("#{type.c}* table")]
      out.function_head('static inline void', Call.new(array_fn(type, :clear), params), ' {')
      out.indented do
        call_line(out, '', 'ink_compiler_put_back', ['compiler', 'table->entries', "table->cap * sizeof(#{type.entry_c})"])
        call_line(out, '', 'ink_compiler_put_back', ['compiler', 'table->slots.items', 'table->slots.len * sizeof(size_t)'])
        out.line("*table = (#{type.c}){NULL, 0, 0, {NULL, 0}};")
      end
      out.line('}')
    end

    def table_index(out, type)
      out.line
      out.doc(['The index of the entry of `key` in `table`, or the number of its entries if it has none.'])
      params = [text("const #{type.c}* table"), text("#{Types.c_value(type.key)} key")]
      out.function_head('static inline size_t', Call.new(array_fn(type, :index), params), ' {')
      out.indented do
        args = ['&table->slots', 'table->entries', 'table->len', "sizeof(#{type.entry_c})", '&key',
                "#{stem(type.key)}_key_hash", "#{stem(type.key)}_key_equal"]
        out.statement('return ', Call.new('ink_compiler_table_find', args.map { text(it) }), ';')
      end
      out.line('}')
    end

    def map_put(out, type)
      out.line
      out.doc(['Sets `value` for `key` in `map` (`map[key] = value`).'])
      params = [text('ink_compiler_t* compiler'), text('nk_arena_t* arena'), text("#{type.c}* map"), text("#{Types.c_value(type.key)} key"),
                text("#{Types.c_value(type.value)} value")]
      out.function_head('static inline nk_error_t', Call.new(array_fn(type, :put), params), ' {')
      out.indented do
        out.line("size_t index = #{array_fn(type, :index)}(map, key);")
        out.line('if (index < map->len) {')
        out.indented do
          out.line('map->entries[index].value = value;')
          out.line('return NK_SUCCESS;')
        end
        out.line('}')
        append(out, type, 'map', "(#{type.entry_c}){key, value}")
      end
      out.line('}')
    end

    def set_add(out, type)
      out.line
      out.doc(['Adds `item` to `set` if it does not have it (`set << item`).'])
      params = [text('ink_compiler_t* compiler'), text('nk_arena_t* arena'), text("#{type.c}* set"), text("#{Types.c_value(type.elem)} item")]
      out.function_head('static inline nk_error_t', Call.new(array_fn(type, :add), params), ' {')
      out.indented do
        out.line("if (#{array_fn(type, :index)}(set, item) < set->len) {")
        out.indented { out.line('return NK_SUCCESS;') }
        out.line('}')
        append(out, type, 'set', 'item')
      end
      out.line('}')
    end

    # Adds the entry `entry` at the end of the entries of `table`, and to its
    # hash table.
    def append(out, type, table, entry)
      out.line("if (#{table}->len == #{table}->cap) {")
      out.indented do
        out.line("void* entries = #{table}->entries;")
        args = ['compiler', 'arena', '&entries', "&#{table}->cap", "#{table}->len + 1", "sizeof(#{type.entry_c})"]
        out.statement('nk_error_t err = ', Call.new('ink_compiler_grow', args.map { text(it) }), ';')
        return_on_error(out)
        out.line("#{table}->entries = (#{type.entry_c}*)entries;")
      end
      out.line('}')
      out.line("#{table}->entries[#{table}->len++] = #{entry};")
      args = %W[compiler arena &#{table}->slots #{table}->entries #{table}->len sizeof(#{type.entry_c}) #{stem(type.key)}_key_hash]
      out.statement('return ', Call.new('ink_compiler_table_add', args.map { text(it) }), ';')
    end

    # `array.uniq`: the items are added to a new array, with a hash table of
    # them, but those that it has. The hash table is in the arena of the
    # temporary objects (`ink_compiler_scratch`), released before it returns.
    def array_uniq(out, type)
      elem = Types.c_value(type.elem)
      key = stem(type.elem)
      out.line
      out.doc(['Makes an array of the items of `array` but those equal to one before them (`array.uniq`).'])
      params = [text('ink_compiler_t* compiler'), text('nk_arena_t* arena'), text("const #{type.c}* array"), text("#{type.c}** out_array")]
      out.function_head('static inline nk_error_t', Call.new(array_fn(type, :uniq), params), ' {')
      out.indented do
        out.line("nk_error_t err = #{array_fn(type, :new)}(compiler, arena, out_array);")
        return_on_error(out)
        out.line('nk_arena_t* scratch = ink_compiler_scratch(compiler, arena);')
        out.line('ink_arena_mark_t mark = ink_arena_mark(scratch);')
        out.line('ink_compiler_slots_t slots = {NULL, 0};')
        out.line('for (size_t i = 0; i < array->len; i++) {')
        out.indented do
          out.line("#{type.c}* result = *out_array;")
          args = %W[&slots result->items result->len sizeof(#{elem}) &array->items[i] #{key}_key_hash #{key}_key_equal]
          out.statement('size_t found = ', Call.new('ink_compiler_table_find', args.map { text(it) }), ';')
          out.line('if (found < result->len) {')
          out.indented { out.line('continue;') }
          out.line('}')
          call_line(out, 'err = ', array_fn(type, :push), %w[compiler arena result array->items[i]])
          break_on_error(out)
          args = %W[compiler scratch &slots result->items result->len sizeof(#{elem}) #{key}_key_hash]
          call_line(out, 'err = ', 'ink_compiler_table_add', args)
          break_on_error(out)
        end
        out.line('}')
        out.line('ink_arena_release(scratch, mark);')
        out.line('return err;')
      end
      out.line('}')
    end

    def break_on_error(out)
      out.line('if (err != NK_SUCCESS) {')
      out.indented { out.line('break;') }
      out.line('}')
    end

    # `array.include?(item)` of the elements compared by their contents.
    def array_include(out, type)
      out.line
      out.doc(['Whether `array` has `item`, by its contents (`array.include?(item)`).'])
      params = [text("const #{type.c}* array"), text("#{Types.c_value(type.elem)} item")]
      out.function_head('static inline bool', Call.new(array_fn(type, :include), params), ' {')
      out.indented do
        out.line('for (size_t i = 0; i < array->len; i++) {')
        out.indented do
          out.line("if (#{equal_of(type.elem, 'array->items[i]', 'item').flat}) {")
          out.indented { out.line('return true;') }
          out.line('}')
        end
        out.line('}')
        out.line('return false;')
      end
      out.line('}')
    end

    def table_include(out, type)
      out.line
      out.doc(["Whether `table` has `key` (`#{type.is_a?(Types::Map) ? 'map.key?(key)' : 'set.include?(key)'}`)."])
      params = [text("const #{type.c}* table"), text("#{Types.c_value(type.key)} key")]
      out.function_head('static inline bool', Call.new(array_fn(type, :include), params), ' {')
      out.indented { out.line("return #{array_fn(type, :index)}(table, key) < table->len;") }
      out.line('}')
    end
  end
end
