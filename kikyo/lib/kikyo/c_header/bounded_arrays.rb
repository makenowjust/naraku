# frozen_string_literal: true

module Kikyo
  class CHeader
    module BoundedArrays
      private

      # Storage belongs to the caller. Overflow is sticky across clear so
      # a producer cannot accidentally conceal a failed write.
      def bounded_array_functions(out, type)
        array = c_value(type)
        elem = c_value(type.elem)
        optional = type.elem.is_a?(Types::Optional)
        out.line
        out.line("static inline #{array} #{array_fn(type, :clear)}(#{array} a) {")
        out.line('  a->len = 0;')
        out.line('  return a;')
        out.line('}')
        out.line("static inline #{array} #{array_fn(type, :push)}(#{array} a, #{elem} item) {")
        out.line('  if (a->len >= a->cap) a->invalid = true;')
        out.line('  else a->items[a->len++] = item;')
        out.line('  return a;')
        out.line('}')
        out.line("static inline #{array} #{array_fn(type, :concat)}(#{array} a, #{array} b) {")
        out.line('  if (b->invalid || b->len > b->cap || a->len > a->cap || b->len > a->cap - a->len) a->invalid = true;')
        out.line('  else if (b->len) {')
        out.line('    memmove(a->items + a->len, b->items, b->len * sizeof(*a->items));')
        out.line('    a->len += b->len;')
        out.line('  }')
        out.line('  return a;')
        out.line('}')
        out.line("static inline #{elem} #{array_fn(type, :get)}(#{array} a, size_t i) {")
        if optional
          out.line("  if (i >= a->len) return #{c_nil(type.elem)};")
        else
          out.line("  if (i >= a->len) { a->invalid = true; return (#{elem}){0}; }")
        end
        out.line('  return a->items[i];')
        out.line('}')
        out.line("static inline #{elem} #{array_fn(type, :set)}(#{array} a, size_t i, #{elem} item) {")
        guard = optional ? 'i >= a->cap' : 'i >= a->cap || i > a->len'
        out.line("  if (#{guard}) { a->invalid = true; return item; }")
        out.line("  while (a->len < i) a->items[a->len++] = #{c_nil(type.elem)};") if optional
        out.line('  if (i == a->len) ++a->len;')
        out.line('  return a->items[i] = item;')
        out.line('}')
      end
    end
  end
end
