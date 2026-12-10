# frozen_string_literal: true

require_relative 'c_code'
require_relative 'types'

module Kikyo
  # Writes the functions that copy the results of the stages into the arena of
  # their caller. An object is copied once, so that the copy shares what Ruby
  # shares.
  class CCopies
    include CCode

    # A type of the result of a stage that has itself in it: its copy would not end.
    class Recursive < StandardError
      attr_reader :type

      def initialize(type)
        super("#{type} has itself in it")
        @type = type
      end
    end

    VALUE_DOC = 'Copies the objects that `value` of the result of a stage points to into `arena`.'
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

    def self.function(type) = "#{Types.c_stem(copied(type))}_copy"

    # The function that copies a container that the struct of an instance has into that of its copy.
    def self.into_function(type) = "#{function(type)}_into"

    def initialize(functions, embedded)
      @types = self.class.order(functions.map(&:decl).select(&:stage).map(&:return_type))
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
      c = Types.c_value(type)
      value = Types.reference?(type) ? "const #{c} value" : "#{c} value"
      params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text(value)]
      out.function_head("static inline #{c}", Call.new(self.class.function(type), params), ' {')
    end

    def copy_of(type, from) = Call.new(self.class.function(type), [text('compiler'), text('arena'), text(from)])

    def copy_into(out, type, from, to) = out.statement("#{to} = ", copy_of(type, from), ';')

    def object_copy(out, type, name)
      out.line('bool fresh;')
      cast_line(out, "#{type.c}* #{name} = ", "#{type.c}*", 'ink_compiler_copy', ['compiler', 'arena', 'value', "sizeof(#{type.c})", '&fresh'])
      out.line('if (!fresh) {')
      out.indented { out.line("return #{name};") }
      out.line('}')
    end

    def into_head(out, type, doc)
      out.doc(wrap(doc))
      params = [text('ink_compiler_t* compiler'), text('ink_arena_t* arena'), text("#{type.c}* copy"), text("const #{type.c}* value")]
      out.function_head('static inline void', Call.new(self.class.into_function(type), params), ' {')
    end

    def copy_object_into(out, type, what)
      head(out, type, "Copies the #{what} `value` of the result of a stage into `arena`, once.")
      out.indented do
        object_copy(out, type, 'copy')
        call_line(out, '', self.class.into_function(type), %w[compiler arena copy value])
        out.line('return copy;')
      end
      out.line('}')
    end

    def array_copy(out, type)
      elem = Types.c_value(type.elem)
      into_head(out, type, 'Copies the items of the array `value` of the result of a stage into `copy` in `arena`, ' \
                           'with the objects that they point to.')
      out.indented do
        out.line("*copy = (#{type.c}){NULL, 0, 0};")
        out.line('if (value->len == 0) {')
        out.indented { out.line('return;') }
        out.line('}')
        cast_line(out, 'copy->items = ', "#{elem}*", 'ink_compiler_dup', ['compiler', 'arena', 'value->items', "value->len * sizeof(#{elem})"])
        out.line('copy->len = value->len;')
        out.line('copy->cap = value->len;')
        if self.class.copied(type.elem)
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
      into_head(out, type, "Copies the entries of the #{map ? 'Hash' : 'Set'} `value` of the result of a stage into " \
                           '`copy` in `arena`, with the objects that they point to.')
      out.indented do
        out.line("*#{name} = (#{type.c}){NULL, 0, 0, {NULL, 0}};")
        out.line('if (value->len > 0) {')
        out.indented do
          cast_line(out, "#{name}->entries = ", "#{type.entry_c}*", 'ink_compiler_dup',
                    ['compiler', 'arena', 'value->entries', "value->len * sizeof(#{type.entry_c})"])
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
          call_line(out, 'void* slots = ', 'ink_compiler_dup', ['compiler', 'arena', 'value->slots.items', 'value->slots.len * sizeof(size_t)'])
          out.line("#{name}->slots = (ink_compiler_slots_t){(size_t*)slots, value->slots.len};")
        end
        out.line('}')
      end
      out.line('}')
      out.line
      copy_object_into(out, type, map ? 'Hash' : 'Set')
    end

    def instance_copy(out, type)
      head(out, type, 'Copies the instance `value` of the result of a stage into `arena`, once, with the objects ' \
                      'that its instance variables point to.')
      out.indented do
        object_copy(out, type, 'instance')
        type.klass.fields.values.select { self.class.copied(it.type) }.each do |field|
          if @embedded.embedded?(type.klass, field.name)
            call_line(out, '', self.class.into_function(field.type), %W[compiler arena &instance->#{field.name} &value->#{field.name}])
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
