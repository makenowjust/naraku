# frozen_string_literal: true

require_relative 'c_code'
require_relative 'types'

module Kikyo
  # Writes the functions that copy results across arena boundaries.
  # An object is copied once, so that the copy shares what Ruby
  # shares.
  class CCopies
    include CCode

    # A recursive result type would make copying across the boundary recurse forever.
    class Recursive < StandardError
      attr_reader :type

      def initialize(type)
        super("#{type} has itself in it")
        @type = type
      end
    end

    VALUE_DOC = 'Copies the objects referenced by `value` into `arena`.'
    private_constant :VALUE_DOC

    # Each type is after those that its function calls.
    def self.order(types)
      found = []
      visiting = []
      visit = lambda do |type|
        type = copied(type)
        return if type.nil? || found.include?(type)
        raise Recursive, type if visiting.include?(type)

        visiting << type
        parts(type).each { visit.call(it) }
        visiting.pop
        found << type
      end
      types.each { visit.call(it) }
      found
    end

    # nil for a type without objects of the arena.
    def self.copied(type)
      type = Types.storage(type)
      return nil unless Types.arena?(type)

      type.is_a?(Types::Optional) && !type.boxed? ? copied(type.inner) : type
    end

    def self.parts(type)
      case type
      when Types::Array, Types::Set then [type.elem]
      when Types::Map then [type.key, type.value]
      when Types::Tuple, Types::Record then type.types
      when Types::Union then type.variants
      when Types::Optional then [type.inner]
      when Types::Instance then type.klass.fields.values.map(&:type)
      else []
      end
    end

    # The function that copies a container that the struct of an instance has into that of its copy.
    def into_function(type) = "#{copy_function(type)}_into"

    def initialize(project, functions, embedded)
      @project = project
      @types = self.class.order(functions.map(&:decl).select(&:arena_boundary).map(&:return_type))
      @embedded = embedded
    end

    def write(out)
      @types.each do |type|
        out.line
        case type
        when Types::Array then array_copy(out, type)
        when Types::Map, Types::Set then table_copy(out, type)
        when Types::Instance then instance_copy(out, type)
        when Types::Tuple, Types::Record then record_copy(out, type)
        when Types::Union then union_copy(out, type)
        when Types::Optional then optional_copy(out, type)
        end
      end
    end

    private

    def head(out, type, doc)
      out.doc(wrap(doc))
      c = c_value(type)
      value = Types.reference?(type) ? "const #{c} value" : "#{c} value"
      params = [text(context_param), text(arena_param), text(value)]
      out.function_head("static inline #{c}", Call.new(copy_function(type), params), ' {')
    end

    def copy_of(type, from) = Call.new(copy_function(type), [text(ctx), text('arena'), text(from)])

    def copy_into(out, type, from, to) = out.statement("#{to} = ", copy_of(type, from), ';')

    def object_copy(out, type, name)
      out.line('bool fresh;')
      cast_line(out, "#{c_type(type)}* #{name} = ", "#{c_type(type)}*", runtime.function(:copy), [ctx, 'arena', 'value', "sizeof(#{c_type(type)})", '&fresh'])
      out.line('if (!fresh) {')
      out.indented { out.line("return #{name};") }
      out.line('}')
    end

    def into_head(out, type, doc)
      out.doc(wrap(doc))
      params = [text(context_param), text(arena_param), text("#{c_type(type)}* copy"), text("const #{c_type(type)}* value")]
      out.function_head('static inline void', Call.new(into_function(type), params), ' {')
    end

    def copy_object_into(out, type, what)
      head(out, type, "Copies the #{what} `value` into `arena`, once.")
      out.indented do
        object_copy(out, type, 'copy')
        call_line(out, '', into_function(type), %W[#{ctx} arena copy value])
        out.line('return copy;')
      end
      out.line('}')
    end

    def array_copy(out, type)
      elem = c_value(type.elem)
      into_head(out, type, 'Copies the items of the array `value` into `copy` in `arena`, ' \
                           'with the objects that they point to.')
      out.indented do
        out.line("*copy = (#{c_type(type)}){NULL, 0, 0};")
        out.line('if (value->len == 0) {')
        out.indented { out.line('return;') }
        out.line('}')
        copy_elements = self.class.copied(type.elem)
        size = "value->len * sizeof(#{elem})"
        if copy_elements
          cast_line(out, 'copy->items = ', "#{elem}*", runtime.function(:alloc), [ctx, 'arena', size])
        else
          cast_line(out, 'copy->items = ', "#{elem}*", runtime.function(:dup), [ctx, 'arena', 'value->items', size])
        end
        out.line('copy->len = value->len;')
        out.line('copy->cap = value->len;')
        if copy_elements
          out.line('for (size_t i = 0; i < value->len; i++) {')
          out.indented { copy_into(out, type.elem, 'value->items[i]', 'copy->items[i]') }
          out.line('}')
        end
      end
      out.line('}')
      out.line
      copy_object_into(out, type, 'array')
    end

    # The hash table is copied as it is: the indices of the entries stay.
    def table_copy(out, type)
      map = type.is_a?(Types::Map)
      name = 'copy'
      into_head(out, type, "Copies the entries of the #{map ? 'Hash' : 'Set'} `value` into " \
                           '`copy` in `arena`, with the objects that they point to.')
      out.indented do
        out.line("*#{name} = (#{c_type(type)}){NULL, 0, 0, {NULL, 0}};")
        out.line('if (value->len > 0) {')
        out.indented do
          cast_line(out, "#{name}->entries = ", "#{entry_c(type)}*", runtime.function(:dup),
                    [ctx, 'arena', 'value->entries', "value->len * sizeof(#{entry_c(type)})"])
          out.line("#{name}->len = value->len;")
          out.line("#{name}->cap = value->len;")
        end
        out.line('}')
        parts = map ? [[type.key, '.key'], [type.value, '.value']] : [[type.elem, '']]
        parts = parts.select { |t, _| self.class.copied(t) }
        unless parts.empty?
          out.line("for (size_t i = 0; i < #{name}->len; i++) {")
          out.indented do
            parts.each { |t, field| copy_into(out, t, "value->entries[i]#{field}", "#{name}->entries[i]#{field}") }
          end
          out.line('}')
        end
        out.line('if (value->slots.len > 0) {')
        out.indented do
          call_line(out, 'void* slots = ', runtime.function(:dup), [ctx, 'arena', 'value->slots.items', 'value->slots.len * sizeof(size_t)'])
          out.line("#{name}->slots = (#{runtime.context}_slots_t){(size_t*)slots, value->slots.len};")
        end
        out.line('}')
      end
      out.line('}')
      out.line
      copy_object_into(out, type, map ? 'Hash' : 'Set')
    end

    def instance_copy(out, type)
      head(out, type, 'Copies the instance `value` into `arena`, once, with the objects ' \
                      'that its instance variables point to.')
      out.indented do
        object_copy(out, type, 'instance')
        type.klass.fields.values.select { self.class.copied(it.type) }.each do |field|
          if @embedded.embedded?(type.klass, field.name)
            call_line(out, '', into_function(field.type), %W[#{ctx} arena &instance->#{field.name} &value->#{field.name}])
          else
            copy_into(out, field.type, "value->#{field.name}", "instance->#{field.name}")
          end
        end
        out.line('return instance;')
      end
      out.line('}')
    end

    def record_copy(out, type)
      head(out, type, VALUE_DOC)
      out.indented do
        type.fields.zip(type.types).select { |_, t| self.class.copied(t) }.each do |field, t|
          copy_into(out, t, "value.#{field}", "value.#{field}")
        end
        out.line('return value;')
      end
      out.line('}')
    end

    def union_copy(out, type)
      head(out, type, VALUE_DOC)
      out.indented do
        out.line('switch (value.tag) {')
        out.indented do
          type.variants.select { self.class.copied(it) }.each do |record|
            member = type.member_of(record)
            out.line("case #{type.tag.constant(type.symbol_of(record))}:")
            out.indented do
              copy_into(out, record, "value.as.#{member}", "value.as.#{member}")
              out.line('break;')
            end
          end
          out.line('default:')
          out.indented { out.line('break;') }
        end
        out.line('}')
        out.line('return value;')
      end
      out.line('}')
    end

    def optional_copy(out, type)
      head(out, type, VALUE_DOC)
      out.indented do
        out.line('if (value.present) {')
        out.indented { copy_into(out, type.inner, 'value.value', 'value.value') }
        out.line('}')
        out.line('return value;')
      end
      out.line('}')
    end
  end
end
