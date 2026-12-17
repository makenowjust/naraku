# frozen_string_literal: true

module Kikyo
  class CHeader
    module IdentityHashes
      private

      # Keep the same parallel arrays as an identity lookup from ObjectGraph.
      # Read-only projects do not need allocation helpers.
      def identity_hash_functions(out)
        all_types.grep(Types::CompareByIdentity).each { identity_get(out, it) }
        @requirements.new_identity_maps.each do |type|
          out.line("static inline #{c_value(type)} #{array_fn(type, :new)}(#{context_param}, #{arena_param}) {")
          out.line("  #{c_value(type)} map = #{runtime.function(:alloc)}(#{ctx}, arena, sizeof(*map));")
          out.line("  *map = (#{c_type(type)}){0};")
          out.line('  return map;')
          out.line('}')
        end
        @requirements.cached_maps.grep(Types::CompareByIdentity).each { identity_put(out, it) }
      end

      def identity_get(out, type)
        args = "#{c_value(type)} map, #{c_value(type.key)} key"
        out.line("static inline #{c_value(type.elem)} #{array_fn(type, :get)}(#{args}) {")
        out.line('  for (size_t i = 0; i < map->len; ++i) if (map->keys[i] == key) return map->items[i];')
        out.line(Checks.required_value?(type.elem) ? '  abort();' : "  return #{c_nil(type.elem)};")
        out.line('}')
      end

      def identity_put(out, type)
        args = "#{c_value(type)} map, #{c_value(type.key)} key"
        out.line("static inline size_t #{array_fn(type, :index)}(#{args}) {")
        out.line('  for (size_t i = 0; i < map->len; i++) if (map->keys[i] == key) return i;')
        out.line('  return map->len;')
        out.line('}')
        out.line("static inline size_t #{array_fn(type, :put)}(#{context_param}, #{arena_param}, #{args}, #{c_value(type.elem)} item) {")
        # The initializer can itself insert entries into this hash.
        out.line("  size_t i = #{array_fn(type, :index)}(map, key);")
        out.line('  if (i == map->len) {')
        out.line('    if (i == map->cap) {')
        out.line('      size_t cap = map->cap;')
        out.line('      void *keys = map->keys, *items = map->items;')
        out.line("      #{runtime.function(:grow)}(#{ctx}, arena, &keys, &cap, i + 1, sizeof(*map->keys));")
        out.line("      #{runtime.function(:grow)}(#{ctx}, arena, &items, &map->cap, i + 1, sizeof(*map->items));")
        out.line('      map->keys = keys;')
        out.line('      map->items = items;')
        out.line('    }')
        out.line('    map->keys[map->len++] = key;')
        out.line('  }')
        out.line('  map->items[i] = item;')
        out.line('  return i;')
        out.line('}')
      end
    end
  end
end
