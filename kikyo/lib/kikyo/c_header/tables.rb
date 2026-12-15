# frozen_string_literal: true

require_relative '../c_code'
require_relative '../escapes'
require_relative '../ir'

module Kikyo
  class CHeader
    # Writes the functions of the Hashes and the Sets, and those that compare and
    # hash their keys by their contents, as Ruby does.
    class Tables
      include CCode

      def initialize(types, functions)
        @types = types
        @functions = functions
      end

      def write(out)
        tables = @types.select { it.is_a?(Types::Map) || it.is_a?(Types::Set) }
        uniqs = uniq_arrays
        included = included_arrays
        keys = [*tables.map(&:key), *uniqs.map(&:elem)].map { Types.storage(it) }.uniq
        hashed = closure(keys)
        compared = closure([*compared_arrays, *included.map(&:elem)])
        @types.each do |type|
          next if Types.scalar?(type)

          hash_function(out, type) if hashed.include?(type)
          next if type.is_a?(Types::Bits)

          equal_function(out, type) if hashed.include?(type) || compared.include?(type)
        end
        keys.each { key_functions(out, it) }
        used = used_functions
        cached = cached_maps
        tables.each do |type|
          table_new(out, type)
          table_index(out, type)
          if type.is_a?(Types::Map)
            map_find(out, type) if cached.include?(type)
            map_put(out, type, with_hash: cached.include?(type))
          else
            set_add(out, type)
          end
          table_include(out, type) if used.include?(type)
        end
        uniqs.each { array_uniq(out, it) }
        included.each { array_include(out, it) }
        Escapes::Clears.types(@functions).each { it.is_a?(Types::Array) ? array_clear(out, it) : table_clear(out, it) }
      end

      private

      def included_arrays
        found = []
        @functions.each do |function|
          IR.walk(function.body) do |ir|
            found << Types.storage(ir.array.type) if ir.is_a?(IR::Contains) && !Types.scalar?(ir.array.type.elem)
          end
        end
        found.uniq
      end

      def compared_arrays
        found = []
        @functions.each do |function|
          IR.walk(function.body) do |ir|
            found << ir.left.type if ir.is_a?(IR::Compare) && ir.left.type.is_a?(Types::Array)
          end
        end
        found.uniq
      end

      def uniq_arrays
        found = []
        @functions.each do |function|
          IR.walk(function.body) { found << Types.storage(it.type) if it.is_a?(IR::Uniq) }
        end
        found.uniq
      end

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

      def cached_maps
        found = []
        @functions.each do |function|
          IR.walk(function.body) { found << it.map.type if it.is_a?(IR::MapCache) }
        end
        found
      end

      def used_functions
        found = []
        @functions.each do |function|
          IR.walk(function.body) { found << it.map.type if it.is_a?(IR::MapHas) }
        end
        found
      end

      def stem(type) = Types.c_stem(type)

      def hash_of(type, hash, value)
        return Call.new('ink_compiler_hash_mix', [text(hash), text("(uint64_t)#{value}")]) if Types.scalar?(type)

        Call.new("#{stem(type)}_hash", [text(hash), text(value)])
      end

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
          when Types::Bits
            out.line("for (size_t i = 0; i < #{type.words}; i++) {")
            out.indented { out.line('hash = ink_compiler_hash_mix(hash, value.words[i]);') }
            out.line('}')
          when Types::Array
            out.line('hash = ink_compiler_hash_mix(hash, (uint64_t)value->len);')
            if type.elem == Types::INTS.fetch(:u8)
              out.line('hash = ink_compiler_hash_bytes(hash, value->items, value->len);')
            else
              out.line('for (size_t i = 0; i < value->len; i++) {')
              out.indented { out.statement('hash = ', hash_of(type.elem, 'hash', 'value->items[i]'), ';') }
              out.line('}')
            end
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

      def key_functions(out, type)
        c = Types.c_value(type)
        out.line
        out.doc(['The hash of `key` in a hash table.'])
        out.function_head('static inline uint64_t', Call.new("#{stem(type)}_key_hash", [text("#{c} key")]), ' {')
        out.indented { out.statement('return ', hash_of(type, '0', 'key'), ';') }
        out.line('}')
        table_find(out, type)
        table_add(out, type)
      end

      def table_find(out, type)
        c = Types.c_value(type)
        out.line
        out.doc(['The index of the entry of `key`, whose hash is `hash`, of the `len` entries that begin with their keys,',
                 'or `len` if none is of `key`.'])
        params = [text('const ink_compiler_slots_t* slots'), text('const void* entries'), text('size_t len'), text('size_t entry_size'),
                  text("#{c} key"), text('uint64_t hash')]
        out.function_head('static inline size_t', Call.new("#{stem(type)}_table_find", params), ' {')
        out.indented do
          out.line('if (slots->len == 0) {')
          out.indented { out.line('return len;') }
          out.line('}')
          out.line('// One slot is free, as the table is at most half full.')
          out.line('const unsigned char* data = entries;')
          out.line('size_t mask = slots->len - 1;')
          out.line('for (size_t i = ink_compiler_first_slot(hash, mask);; i = (i + 1) & mask) {')
          out.indented do
            out.line('size_t slot = slots->items[i];')
            out.line('if (slot == 0) {')
            out.indented { out.line('return len;') }
            out.line('}')
            out.line('const unsigned char* entry = data + (slot - 1) * entry_size;')
            out.line("#{c} entry_key = *(#{c} const*)entry;")
            out.line("if (#{equal_of(type, 'entry_key', 'key').flat}) {")
            out.indented { out.line('return slot - 1;') }
            out.line('}')
          end
          out.line('}')
        end
        out.line('}')
      end

      def table_add(out, type)
        c = Types.c_value(type)
        out.line
        out.doc(['Adds the last of the `len` entries, whose key has `hash`, to `slots`, which has the others.'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text('ink_compiler_slots_t* slots'), text('const void* entries'),
                  text('size_t len'), text('size_t entry_size'), text('uint64_t hash')]
        out.function_head('static inline void', Call.new("#{stem(type)}_table_add", params), ' {')
        out.indented do
          out.line('if (ink_compiler_slots_reserve(compiler, arena, slots, len)) {')
          out.indented do
            out.line('const unsigned char* data = entries;')
            out.line('for (size_t i = 0; i + 1 < len; i++) {')
            out.indented do
              out.line('const unsigned char* entry = data + i * entry_size;')
              out.line("#{c} entry_key = *(#{c} const*)entry;")
              out.statement('', Call.new('ink_compiler_slots_put', [text('slots'), text("#{stem(type)}_key_hash(entry_key)"), text('i')]), ';')
            end
            out.line('}')
          end
          out.line('}')
          out.line('ink_compiler_slots_put(slots, hash, len - 1);')
        end
        out.line('}')
      end

      def find_in(type, table, key, hash)
        args = ["&#{table}->slots", "#{table}->entries", "#{table}->len", "sizeof(#{type.entry_c})", key, hash]
        Call.new("#{stem(type.key)}_table_find", args.map { text(it) })
      end

      def table_new(out, type)
        out.line
        out.doc(["Makes an empty #{type.is_a?(Types::Map) ? 'Hash (`{}`)' : 'Set (`Set.new`)'}."])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena')]
        out.function_head("static inline #{type.c}*", Call.new(array_fn(type, :new), params), ' {')
        out.indented do
          cast_line(out, "#{type.c}* table = ", "#{type.c}*", 'ink_compiler_alloc', %W[compiler arena sizeof(#{type.c})])
          out.line("*table = (#{type.c}){NULL, 0, 0, {NULL, 0}};")
          out.line('return table;')
        end
        out.line('}')
      end

      def array_clear(out, type)
        out.line
        out.doc(['Empties `array` (`array.clear`) and gives its items back to their arena.'])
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
        out.doc(["Empties `table` (`#{type.is_a?(Types::Map) ? 'hash' : 'set'}.clear`) and gives its entries and its hash",
                 'table back to their arena.'])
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
        out.indented { out.statement('return ', find_in(type, 'table', 'key', "#{stem(type.key)}_key_hash(key)"), ';') }
        out.line('}')
      end

      def map_find(out, type)
        out.line
        out.doc(['The index of the entry of `key` in `map`, or the number of its entries if it has none; gives the hash of `key`',
                 'in `hash`.'])
        params = [text("const #{type.c}* map"), text("#{Types.c_value(type.key)} key"), text('uint64_t* hash')]
        out.function_head('static inline size_t', Call.new(array_fn(type, :find), params), ' {')
        out.indented do
          out.line("*hash = #{stem(type.key)}_key_hash(key);")
          out.statement('return ', find_in(type, 'map', 'key', '*hash'), ';')
        end
        out.line('}')
      end

      def map_put(out, type, with_hash:)
        key_c = Types.c_value(type.key)
        value_c = Types.c_value(type.value)
        if with_hash
          out.line
          out.doc(['Sets `value` for `key`, whose hash is `hash`, in `map` (`map[key] = value`).'])
          params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text("#{type.c}* map"), text("#{key_c} key"),
                    text('uint64_t hash'), text("#{value_c} value")]
          out.function_head('static inline void', Call.new(array_fn(type, :put_with_hash), params), ' {')
          out.indented { put_body(out, type, 'hash') }
          out.line('}')
        end
        out.line
        out.doc(['Sets `value` for `key` in `map` (`map[key] = value`).'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text("#{type.c}* map"), text("#{key_c} key"),
                  text("#{value_c} value")]
        out.function_head('static inline void', Call.new(array_fn(type, :put), params), ' {')
        out.indented do
          if with_hash
            args = %W[compiler arena map key #{stem(type.key)}_key_hash(key) value]
            out.statement('', Call.new(array_fn(type, :put_with_hash), args.map { text(it) }), ';')
          else
            out.line("uint64_t hash = #{stem(type.key)}_key_hash(key);")
            put_body(out, type, 'hash')
          end
        end
        out.line('}')
      end

      def put_body(out, type, hash)
        out.statement('size_t index = ', find_in(type, 'map', 'key', hash), ';')
        out.line('if (index < map->len) {')
        out.indented do
          out.line('map->entries[index].value = value;')
          out.line('return;')
        end
        out.line('}')
        append(out, type, 'map', "(#{type.entry_c}){key, value}", hash)
      end

      def set_add(out, type)
        out.line
        out.doc(['Adds `item` to `set` if it does not have it (`set << item`).'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text("#{type.c}* set"), text("#{Types.c_value(type.elem)} item")]
        out.function_head('static inline void', Call.new(array_fn(type, :add), params), ' {')
        out.indented do
          out.line("uint64_t hash = #{stem(type.key)}_key_hash(item);")
          out.statement('size_t index = ', find_in(type, 'set', 'item', 'hash'), ';')
          out.line('if (index < set->len) {')
          out.indented { out.line('return;') }
          out.line('}')
          append(out, type, 'set', 'item', 'hash')
        end
        out.line('}')
      end

      def append(out, type, table, entry, hash)
        out.line("if (#{table}->len == #{table}->cap) {")
        out.indented do
          out.line("void* entries = #{table}->entries;")
          args = ['compiler', 'arena', '&entries', "&#{table}->cap", "#{table}->len + 1", "sizeof(#{type.entry_c})"]
          out.statement('', Call.new('ink_compiler_grow', args.map { text(it) }), ';')
          out.line("#{table}->entries = (#{type.entry_c}*)entries;")
        end
        out.line('}')
        out.line("#{table}->entries[#{table}->len++] = #{entry};")
        args = %W[compiler arena &#{table}->slots #{table}->entries #{table}->len sizeof(#{type.entry_c}) #{hash}]
        out.statement('', Call.new("#{stem(type.key)}_table_add", args.map { text(it) }), ';')
      end

      # The hash table is in the arena of the temporary objects, released before it returns.
      def array_uniq(out, type)
        elem = Types.c_value(type.elem)
        key = stem(type.elem)
        out.line
        out.doc(['Makes an array of the items of `array` but those equal to one before them (`array.uniq`).'])
        params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text("const #{type.c}* array")]
        out.function_head("static inline #{type.c}*", Call.new(array_fn(type, :uniq), params), ' {')
        out.indented do
          call_line(out, "#{type.c}* result = ", array_fn(type, :new), %w[compiler arena])
          out.line('ink_arena_t* scratch = ink_compiler_scratch(compiler, arena);')
          out.line('ink_compiler_frame_t frame;')
          out.line('ink_compiler_enter(compiler, &frame, scratch);')
          out.line('ink_compiler_slots_t slots = {NULL, 0};')
          out.line('for (size_t i = 0; i < array->len; i++) {')
          out.indented do
            out.line("uint64_t hash = #{key}_key_hash(array->items[i]);")
            args = %W[&slots result->items result->len sizeof(#{elem}) array->items[i] hash]
            out.statement('size_t found = ', Call.new("#{key}_table_find", args.map { text(it) }), ';')
            out.line('if (found < result->len) {')
            out.indented { out.line('continue;') }
            out.line('}')
            call_line(out, '', array_fn(type, :push), %w[compiler arena result array->items[i]])
            args = %W[compiler scratch &slots result->items result->len sizeof(#{elem}) hash]
            call_line(out, '', "#{key}_table_add", args)
          end
          out.line('}')
          out.line('ink_compiler_leave(compiler, &frame);')
          out.line('return result;')
        end
        out.line('}')
      end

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
end
