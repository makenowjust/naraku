# frozen_string_literal: true

require_relative 'c_code'
require_relative 'types'

module Kikyo
  # Writes the functions of the header that copy the results of the stages of
  # the compilation (`%a{stage}`, see `Stages`) into the arena of their
  # caller, made of their types as the functions of the keys of the Hashes
  # and the Sets are (`CTables`): those of the types of the results, and of
  # their parts that have objects of the arena (`Types.arena?`), each after
  # those that it calls.
  #
  # An Array, a String, a Hash, a Set or an instance is copied once
  # (`ink_compiler_copy` of src/compiler/runtime.c keeps a table from the
  # objects to their copies, so that the copy shares what Ruby shares, as the
  # keys of a Hash that are the elements of an array), with its items, its
  # entries and its hash table, or its instance variables, and the copies of
  # the objects that they point to; an array is as large as its items. A
  # tuple, a Struct, a union or a `T?` is copied as a value, with the copies
  # of the objects in its fields. A value without objects of the arena is
  # copied as it is (an object of the C API, which is not in the arena,
  # too).
  class CCopies
    include CCode

    # The error of a type of the result of a stage that has itself in it
    # (`type`), through the instance variables of a class: its copy would be
    # a recursion.
    class Recursive < StandardError
      attr_reader :type

      def initialize(type)
        super("#{type} has itself in it")
        @type = type
      end
    end

    VALUE_DOC = 'Copies the objects that `value` of the result of a stage points to into `arena` ' \
                '(`ink_compiler_copy`).'
    private_constant :VALUE_DOC

    # The types whose functions copy the values of `types`, each after those
    # that its function calls. Raises `Recursive` for a type that has itself
    # in it.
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

    # The type whose function copies a value of `type` (a String is copied as
    # its array of bytes, and `T?` of a pointer or of a union as `T`, whose
    # function copies `nil` as it is), or nil if it has no objects of the
    # arena.
    def self.copied(type)
      type = Types.storage(type)
      return nil unless Types.arena?(type)

      type.is_a?(Types::Optional) && !type.boxed? ? copied(type.inner) : type
    end

    # The types of the parts of a value of `type`.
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

    # The name of the function that copies a value of `type`.
    def self.function(type) = "#{Types.c_stem(copied(type))}_copy"

    def initialize(functions)
      @types = self.class.order(functions.map(&:decl).select(&:stage).map(&:return_type))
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

    # The head of the function of `type`: of a pointer (`const`), or of a
    # value.
    def head(out, type, doc)
      out.doc(wrap(doc))
      c = Types.c_value(type)
      value = Types.reference?(type) ? "const #{c} value" : "#{c} value"
      params = [text('ink_compiler_t* compiler'), text('nk_arena_t* arena'), text(value), text("#{c}* out_value")]
      out.function_head('static inline nk_error_t', Call.new(self.class.function(type), params), ' {')
    end

    # The C of the copy of the value `from` of `type` into `to` (a pointer).
    def copy_of(type, from, to) = Call.new(self.class.function(type), [text('compiler'), text('arena'), text(from), text(to)])

    # The copies of `copies` (`[type, from, to]`), each with its error
    # returned, and the success: the last one is returned.
    def copies(out, copies)
      return out.line('return NK_SUCCESS;') if copies.empty?

      *rest, last = copies
      rest.each do |type, from, to|
        out.statement('err = ', copy_of(type, from, to), ';')
        return_on_error(out)
      end
      out.statement('return ', copy_of(*last), ';')
    end

    # The copy of the object `value` of a pointer type, made before or new
    # (into `*out_value`, as `name`): returns the copy made before.
    def object_copy(out, type, name)
      out.line('void* copy;')
      out.line('bool fresh;')
      call_line(out, 'nk_error_t err = ', 'ink_compiler_copy', ['compiler', 'arena', 'value', "sizeof(#{type.c})", '&copy', '&fresh'])
      return_on_error(out)
      out.line("*out_value = (#{type.c}*)copy;")
      out.line('if (!fresh) {')
      out.indented { out.line('return NK_SUCCESS;') }
      out.line('}')
      out.line("#{type.c}* #{name} = *out_value;")
    end

    def array_copy(out, type)
      elem = Types.c_value(type.elem)
      head(out, type, 'Copies the array `value` of the result of a stage into `arena`, once ' \
                      '(`ink_compiler_copy`): its items, as many as they are, and the objects that they point to.')
      out.indented do
        object_copy(out, type, 'array')
        out.line("*array = (#{type.c}){NULL, 0, 0};")
        out.line('if (value->len == 0) {')
        out.indented { out.line('return NK_SUCCESS;') }
        out.line('}')
        out.line('void* items;')
        call_line(out, 'err = ', 'ink_compiler_dup', ['compiler', 'arena', 'value->items', "value->len * sizeof(#{elem})", '&items'])
        return_on_error(out)
        out.line("array->items = (#{elem}*)items;")
        out.line('array->len = value->len;')
        out.line('array->cap = value->len;')
        if self.class.copied(type.elem)
          out.line('for (size_t i = 0; i < value->len; i++) {')
          out.indented do
            out.statement('err = ', copy_of(type.elem, 'value->items[i]', '&array->items[i]'), ';')
            return_on_error(out)
          end
          out.line('}')
        end
        out.line('return NK_SUCCESS;')
      end
      out.line('}')
    end

    # A Hash or a Set: its entries, with the copies of the objects of their
    # keys (and of their values), and its hash table, whose indices of the
    # entries stay.
    def table_copy(out, type)
      map = type.is_a?(Types::Map)
      name = map ? 'map' : 'set'
      head(out, type, "Copies the #{map ? 'Hash' : 'Set'} `value` of the result of a stage into `arena`, " \
                      'once (`ink_compiler_copy`): its entries, as many as they are, the objects that they point to, ' \
                      'and its hash table.')
      out.indented do
        object_copy(out, type, name)
        out.line("*#{name} = (#{type.c}){NULL, 0, 0, {NULL, 0}};")
        out.line('if (value->len > 0) {')
        out.indented do
          out.line('void* entries;')
          call_line(out, 'err = ', 'ink_compiler_dup', ['compiler', 'arena', 'value->entries', "value->len * sizeof(#{type.entry_c})", '&entries'])
          return_on_error(out)
          out.line("#{name}->entries = (#{type.entry_c}*)entries;")
          out.line("#{name}->len = value->len;")
          out.line("#{name}->cap = value->len;")
        end
        out.line('}')
        parts = map ? [[type.key, '.key'], [type.value, '.value']] : [[type.elem, '']]
        parts = parts.select { |t, _| self.class.copied(t) }
        unless parts.empty?
          out.line("for (size_t i = 0; i < #{name}->len; i++) {")
          out.indented do
            parts.each do |t, field|
              out.statement('err = ', copy_of(t, "value->entries[i]#{field}", "&#{name}->entries[i]#{field}"), ';')
              return_on_error(out)
            end
          end
          out.line('}')
        end
        out.line('if (value->slots.len > 0) {')
        out.indented do
          out.line('void* slots;')
          call_line(out, 'err = ', 'ink_compiler_dup', ['compiler', 'arena', 'value->slots.items', 'value->slots.len * sizeof(size_t)', '&slots'])
          return_on_error(out)
          out.line("#{name}->slots = (ink_compiler_slots_t){(size_t*)slots, value->slots.len};")
        end
        out.line('}')
        out.line('return NK_SUCCESS;')
      end
      out.line('}')
    end

    # An instance: its instance variables, with the copies of their objects.
    def instance_copy(out, type)
      head(out, type, 'Copies the instance `value` of the result of a stage into `arena`, once ' \
                      '(`ink_compiler_copy`): its instance variables, and the objects that they point to.')
      out.indented do
        object_copy(out, type, 'instance')
        fields = type.klass.fields.values.select { self.class.copied(it.type) }
        copies(out, fields.map { [it.type, "value->#{it.name}", "&instance->#{it.name}"] })
      end
      out.line('}')
    end

    # A tuple or a Struct: its fields, with the copies of their objects.
    def record_copy(out, type)
      head(out, type, VALUE_DOC)
      out.indented do
        fields = type.fields.zip(type.types).select { |_, t| self.class.copied(t) }
        out.line('nk_error_t err;') if fields.size > 1
        out.line('*out_value = value;')
        copies(out, fields.map { |field, t| [t, "value.#{field}", "&out_value->#{field}"] })
      end
      out.line('}')
    end

    # A union: the fields of its class, with the copies of their objects.
    def union_copy(out, type)
      head(out, type, VALUE_DOC)
      out.indented do
        out.line('*out_value = value;')
        out.line('switch (value.tag) {')
        out.indented do
          type.variants.select { self.class.copied(it) }.each do |record|
            member = type.member_of(record)
            out.line("case #{type.tag.constant(type.symbol_of(record))}:")
            out.indented { out.statement('return ', copy_of(record, "value.as.#{member}", "&out_value->as.#{member}"), ';') }
          end
          out.line('default:')
          out.indented { out.line('return NK_SUCCESS;') }
        end
        out.line('}')
      end
      out.line('}')
    end

    # `T?` of a tuple or a Struct: its value if it is there.
    def optional_copy(out, type)
      head(out, type, VALUE_DOC)
      out.indented do
        out.line('*out_value = value;')
        out.line('if (!value.present) {')
        out.indented { out.line('return NK_SUCCESS;') }
        out.line('}')
        out.statement('return ', copy_of(type.inner, 'value.value', '&out_value->value'), ';')
      end
      out.line('}')
    end
  end
end
