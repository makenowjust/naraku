# frozen_string_literal: true

require_relative 'c_api'
require_relative 'c_code'
require_relative 'c_ext/exports'
require_relative 'c_ext/host'
require_relative 'c_ext/objects'
require_relative 'c_ext/functions'
require_relative 'c_ext/conversions'

module Kikyo
  # A binding of the C extension is opt-in. Only conversions whose ownership is known are emitted.
  class CExt
    include Objects
    include Functions
    include Conversions

    INTEGERS = {
      'uint32_t' => %w[NUM2UINT UINT2NUM], 'uint64_t' => %w[NUM2ULL ULL2NUM],
      'int32_t' => %w[NUM2INT INT2NUM], 'int64_t' => %w[NUM2LL LL2NUM], 'size_t' => %w[NUM2SIZET SIZET2NUM]
    }.freeze

    def self.registration(mod, name, function, arity)
      lines = CCode::Lines.new
      args = [mod, %("#{name}"), function, arity.to_s].map { CCode::Text.new(it, CCode::PRIMARY) }
      lines.indented { lines.statement('', CCode::Call.new('rb_define_module_function', args), ';') }
      lines.to_s
    end

    def initialize(mapping, inputs: {}, results: {}, arrays: {}, buffers: {}, records: {}, views: {}, copies: {},
                   helpers: {}, owners: {})
      @mapping = mapping
      @inputs = INTEGERS.transform_values(&:first).merge(inputs)
      @results = INTEGERS.transform_values(&:last).merge(results)
      @arrays = arrays
      @array_inputs = {}
      @retained_inputs = {}
      @buffers = buffers
      @records = records
      @views = views
      @field_options = {}
      @copies = copies
      @helpers = helpers
      @owners = owners
    end

    RetainedInput = Data.define(:storage, :convert, :mark)

    # Convert directly into stable storage owned by the initialized object.
    def retained_input(type, storage:, convert:, mark: nil)
      @retained_inputs[type] = RetainedInput.new(storage:, convert:, mark:)
      @objects = nil
    end

    # Opt in to copying an Array of values into temporary storage for one call.
    def array_input(name, element: @inputs.fetch(name))
      @array_inputs[name] = element
    end

    # Override the default Hash representation at the Ruby boundary.
    def record_output(name, tuple: false, rename: {}, bytes: {})
      fields = @mapping.headers.structs.fetch(name).fields.map(&:name)
      unknown = (rename.keys | bytes.keys) - fields
      raise CApi::Unsupported, "unknown fields of #{name}: #{unknown.join(', ')}" unless unknown.empty?

      @field_options[name] = { tuple:, rename:, bytes: }
    end

    # Export each enumerator with the C namespace removed.
    def enum_constants(out, mod, prefix:, only: nil)
      lines = CCode::Lines.new
      enums = @mapping.headers.enums
      (only ? enums.fetch_values(*only) : enums.values).each do |enum|
        enum.enumerators.each do |name, value|
          next unless name.start_with?(prefix)

          convert = value.negative? ? 'LL2NUM' : 'ULL2NUM'
          call = invocation('rb_define_const', [mod, %("#{name.delete_prefix(prefix)}"), "#{convert}(#{name})"])
          lines.indented { lines.statement('', call, ';') }
        end
      end
      out.write(lines.to_s)
    end

    # Read a projection of a Ruby object. The host supplies conversions for
    # fields that need temporary storage. Omitted C fields are zero-initialized.
    def object_input(lines, name, variable:, source:, field:, members:)
      fields = @mapping.headers.structs.fetch(name).fields.to_h { [it.name, it.type] }
      lines.line("#{name} #{variable} = {")
      lines.indented do
        members.each do |key|
          type = fields.fetch(key)
          value = %(#{field}(#{source}, "#{key}"))
          expression = block_given? ? yield(key, type, value) : nil
          unless expression
            reader = @inputs[type.text] || ("(#{type.name})NUM2INT" if !type.pointer? && @mapping.headers.enum(type.name))
            raise CApi::Unsupported, "no input conversion for #{name}.#{key}" unless reader

            expression = "#{reader}(#{value})"
          end
          lines.line(".#{key} = #{expression},")
        end
      end
      lines.line('};')
    end

    def record_input(out, name, prefix:, check:, field:)
      members = @mapping.headers.structs.fetch(name).fields.map(&:name)
      lines = CCode::Lines.new
      lines.line("#{name} #{prefix}_get(VALUE value) {")
      lines.indented do
        lines.line("VALUE hash = #{check}(value, #{members.size});")
        object_input(lines, name, variable: 'result', source: 'hash', field:, members:)
        lines.line('return result;')
      end
      lines.line('}')
      out.puts lines.to_s, ''
    end

    # The host validates the Hash and reads required fields. No pointer ownership is inferred.
    def record(out, name, prefix:, check:, field:, frozen: true)
      record = @mapping.named_type(name)
      raise CApi::Unsupported, "#{name}: expected a complete struct" unless record.is_a?(Types::Record)

      record_input(out, name, prefix:, check:, field:)
      fields = record.fields.zip(record.types).to_h do |key, type|
        raise CApi::Unsupported, "#{name}.#{key}: expected an integer or enum" unless type.is_a?(Types::Int)

        [key, @mapping.headers.enum(type.c) ? 'INT2NUM' : @results.fetch(type.c)]
      end
      out.puts "VALUE #{prefix}_new(const #{name}* value) {", '  VALUE hash = rb_hash_new();'
      fields.each { |key, put| out.puts %(  rb_hash_aset(hash, ID2SYM(rb_intern("#{key}")), #{put}(value->#{key}));) }
      out.puts frozen ? '  return rb_obj_freeze(hash);' : '  return hash;', '}'
      fields
    end
  end
end
