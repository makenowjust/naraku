# frozen_string_literal: true

module Generators
  module CExt
    class RubyTypes
      class Unsupported < StandardError
      end

      # The Ruby values of the arguments and the results whose conversions are
      # not by the fields of the C types.
      VALUES = {
        'nk_encoding_t' => 'Naraku::C::Encoding', 'nk_prism_encoding_t' => 'Naraku::C::PrismEncoding',
        'nk_parse_result_t' => 'Naraku::C::ParseResult',
        'nk_code_ranges_t' => 'Array[Range[Integer]]', 'nk_strings_t' => 'Array[Array[Integer]]',
        'nk_fold_classes_t' => 'Array[Integer]',
        'nk_match_settings_t' => '{ match_limits: %<nk_match_limits_t>s?, match_options: %<nk_match_options_t>s?, ' \
                                 'clock: (^() -> Integer)?, interrupt_check: (^() -> boolish)? }'
      }.freeze

      # The fields of the structs that the readers of the objects give.
      READ_FIELDS = {
        'nk_encoding_t' => %w[scheme], 'nk_head_cache_t' => %w[bits_cap filled_to],
        'nk_grapheme_cache_t' => %w[bits_cap origin scanned_to state]
      }.freeze

      SETTINGS = 'ignore_case: bool, case_fold: %<case_fold>s, charset_mode: Integer'
      NAME = 'name: String, name_offset: Integer, name_length: Integer'
      REF = 'has_name: bool, name: String?, capture_num: Integer?'
      RESOLVED = 'resolved_capture_nums: Array[Integer]?, has_depth: bool, depth: Integer?'
      CHILDREN = 'children: Array[node_t]'

      # The Hashes of the nodes after `type`, `span_offset` and
      # `span_length`: `{alias => [struct or type of the node, fields]}`.
      NODES = {
        'unknown_node_t' => ['NK_NODE_TYPE_UNKNOWN', ''],
        'literal_node_t' => ['nk_literal_node_t', "buf: String, #{SETTINGS}"],
        'char_class_node_t' => ['nk_char_class_node_t', "class_sets: bool, string_escapes: bool, #{SETTINGS}, expr: class_expr_t"],
        'char_type_node_t' => ['nk_char_type_node_t', "#{SETTINGS}, is_positive: bool, is_ascii_only: bool, char_type: Integer"],
        'char_prop_node_t' => ['nk_char_prop_node_t', "#{SETTINGS}, class_sets: bool, string_escapes: bool, is_positive: bool, #{NAME}"],
        'char_name_node_t' => ['nk_char_name_node_t', "#{SETTINGS}, string_escapes: bool, #{NAME}"],
        'dot_node_t' => ['nk_dot_node_t', 'allows_newline: bool'],
        'newline_node_t' => ['nk_newline_node_t', ''],
        'grapheme_cluster_node_t' => ['nk_grapheme_cluster_node_t', 'charset_mode: Integer'],
        'keep_node_t' => ['nk_keep_node_t', ''],
        'back_ref_node_t' => ['nk_back_ref_node_t', "target_kind: Integer, #{SETTINGS}, #{REF}, #{RESOLVED}"],
        'call_node_t' => ['nk_call_node_t', "target_kind: Integer, #{REF}, resolved_capture_num: Integer"],
        'assertion_node_t' => ['nk_assertion_node_t', 'assertion_type: Integer, charset_mode: Integer, is_ascii_only: bool, child: node_t?'],
        'quantifier_node_t' => ['nk_quantifier_node_t', 'min: Integer, has_max: bool, max: Integer?, quantifier_type: Integer, child: node_t'],
        'capture_node_t' => ['nk_capture_node_t',
                             'has_name: bool, name: String?, name_offset: Integer?, name_length: Integer?, capture_num: Integer, child: node_t'],
        'group_node_t' => ['nk_group_node_t', 'has_flags: bool, child: node_t'],
        'atomic_node_t' => ['nk_atomic_node_t', 'child: node_t'],
        'absence_node_t' => ['nk_absence_node_t', 'child: node_t'],
        'conditional_node_t' => ['nk_conditional_node_t', "target_kind: Integer, #{REF}, #{RESOLVED}, yes_child: node_t, no_child: node_t?"],
        'concat_node_t' => ['nk_concat_node_t', CHILDREN],
        'alt_node_t' => ['nk_alt_node_t', CHILDREN],
      }.freeze

      ENDS = %w[begin end].map { "?#{it}_name: String, ?#{it}_name_offset: Integer, ?#{it}_name_length: Integer, ?#{it}_code: Integer" }

      # The Hashes of the expressions of the classes, as NODES.
      CLASS_EXPRS = {
        'class_expr_code_t' => ['NK_CLASS_EXPR_CODE', 'code: Integer'],
        'class_expr_range_t' => ['NK_CLASS_EXPR_RANGE', ENDS.join(', ')],
        'class_expr_char_type_t' => ['NK_CLASS_EXPR_CHAR_TYPE', 'is_positive: bool, is_ascii_only: bool, char_type: Integer'],
        'class_expr_posix_bracket_t' => ['NK_CLASS_EXPR_POSIX_BRACKET', 'is_positive: bool, is_ascii_only: bool, posix_bracket: Integer'],
        'class_expr_char_prop_t' => ['NK_CLASS_EXPR_CHAR_PROP', "is_positive: bool, #{NAME}"],
        'class_expr_char_name_t' => ['NK_CLASS_EXPR_CHAR_NAME', NAME],
        **%w[string union intersection difference symmetric_difference].to_h do |name|
          ["class_expr_#{name}_t", ["NK_CLASS_EXPR_#{name.upcase}", 'children: Array[class_expr_t]']]
        end,
        'class_expr_complement_t' => ['NK_CLASS_EXPR_COMPLEMENT', 'child: class_expr_t'],
      }.freeze

      # `records` are the structs that are Hashes also as the pointers of
      # the arguments.
      def initialize(mapping, record_outputs, records)
        @mapping = mapping
        @headers = mapping.headers
        @record_outputs = record_outputs
        @records = records
        @aliases = {}
      end

      # The types of the structs: `{name => [struct, type]}`.
      attr_reader :aliases

      # `arguments` are the names of the arguments in Ruby of a binding with a
      # protocol, which gives its result.
      def method_type(name, protocol: nil, arguments: nil)
        fn = @headers.function(name) or raise Unsupported, "no declaration of #{name}"
        tags = @headers.annotations(name)
        params, result = if protocol
                           overrides, result = protocol
                           [protocol_params(fn, arguments, overrides), result.call(self, fn)]
                         else
                           direct(fn, tags)
                         end
        "(#{params.map { |type, param| "#{type} #{param}" }.join(', ')}) -> #{result}"
      rescue Unsupported => e
        raise Unsupported, "#{name}: #{e.message}"
      end

      def reader_type(type, param)
        object = @mapping.object(type) or raise Unsupported, "#{type} is not a type of an object"
        "(#{object.name} #{param}) -> #{read(type)}"
      end

      def readers = [*READ_FIELDS.keys, 'nk_node_t'].each { read(it) }

      def read(type)
        stem = type.delete_prefix('nk_')
        return stem if @aliases.key?(stem)
        return tree if type == 'nk_node_t'

        struct = @headers.struct(type)
        fields = READ_FIELDS.fetch(type) { raise Unsupported, "no fields of #{type} to read" }.map do |name|
          field = struct.fields.find { it.name == name } or raise Unsupported, "no field #{name} of #{type}"
          "#{name}: #{field_type(field, false)}"
        end
        @aliases[stem] = [type, "{ #{fields.join(', ')} }"]
        stem
      end

      def tree
        case_fold = record('nk_case_fold_t')
        { 'node_t' => ['nk_node_t', NODES], 'class_expr_t' => ['nk_class_expr_t', CLASS_EXPRS] }.each do |union, (c_name, variants)|
          @aliases[union] = [c_name, variants.keys.join(' | ')]
          variants.each do |stem, (name, fields)|
            fields = ['type: Integer, span_offset: Integer, span_length: Integer', format(fields, case_fold:)].reject(&:empty?)
            @aliases[stem] = [name, "{ #{fields.join(', ')} }"]
          end
        end
        'node_t'
      end

      def value(name) = VALUES.fetch(name).start_with?('{') ? record(name) : value_of(name)

      def value_of(name)
        format(VALUES.fetch(name), **VALUES.fetch(name).scan(/%<(\w+)>s/).flatten.to_h { [it.to_sym, record(it)] })
      end

      def named(name)
        return value(name) if VALUES.key?(name)
        return 'bool' if %w[_Bool bool].include?(name)
        return 'Integer' if Kikyo::CApi::Mapping::INTS.key?(name) || @headers.enum(name) || %w[uintptr_t].include?(name)

        if (typedef = @headers.typedef(name))
          return typedef.name ? type_of(typedef) : callable(typedef.text)
        end
        return record(name) if @headers.struct(name)&.complete?

        raise Unsupported, "no type of Ruby for #{name}"
      end

      def type_of(type)
        raise Unsupported, "no type of Ruby for #{type}" if type.name.nil?
        return "Array[#{named(type.name)}]" if type.array?
        return named(type.name) unless type.pointer?

        return VALUES.fetch(type.name) { @mapping.object(type.name).name } if type.pointers == 1 && object?(type.name)
        return record(type.name) if type.pointers == 1 && @headers.struct(type.name)&.complete?
        return 'untyped' if type.name == 'void'

        raise Unsupported, "no type of Ruby for #{type}"
      end

      # A struct that Ruby holds as an object, not as its fields.
      def object?(name)
        struct = @headers.struct(name)
        struct && (!struct.complete? || VALUES.key?(name) || @headers.annotations(name).keys.intersect?(%w[opaque free init]))
      end

      # A pointer to a function, whose `void*` argument is the data of the caller.
      def callable(text)
        match = /\A(?<returns>.+?)\s*\(\*\w*\)\((?<params>.*)\)\z/m.match(text) or raise Unsupported, "no type of Ruby for #{text}"
        params = match[:params].split(',').map { Kikyo::CApi::Headers.type(it.strip) }
        types = []
        i = 0
        while i < params.size
          type = params[i]
          if type.pointer? && params[i + 1]&.name == 'size_t' && type.name != 'void'
            types << (type.name == 'uint8_t' ? 'String' : "Array[#{named(type.name)}]")
            i += 2
            next
          end
          types << (type.name == 'void' ? 'untyped' : type_of(type))
          i += 1
        end
        returns = Kikyo::CApi::Headers.type(match[:returns])
        "^(#{types.join(', ')}) -> #{returns.name == 'void' && !returns.pointer? ? 'void' : type_of(returns)}"
      end

      # The fields of a struct, without the lengths of the arrays.
      def record(name)
        stem = name.delete_prefix('nk_')
        unless @aliases.key?(stem)
          @aliases[stem] = nil
          @aliases[stem] = [name, VALUES.key?(name) ? value_of(name) : fields_of(name)]
        end
        stem
      end

      def fields_of(name)
        struct = @headers.struct(name) or raise Unsupported, "no struct #{name}"
        options = @record_outputs.fetch(name, {})
        lengths = @mapping.field_lengths(struct)
        types = struct.fields.reject { lengths.value?(it.name) }.to_h do |field|
          key = options.fetch(:rename, {}).fetch(field.name, field.name)
          [key, field_type(field, lengths.key?(field.name))]
        end
        return "[#{types.values.join(', ')}]" if options[:tuple]

        "{ #{types.map { |key, type| "#{key}: #{type}" }.join(', ')} }"
      end

      def field_type(field, sized)
        type = field.type
        return "(#{callable(type.text)})?" if type.name.nil?
        return type.name == 'uint8_t' ? 'String' : "Array[#{named(type.name)}]" if sized
        return 'untyped' if type.name == 'void'

        type_of(type)
      end

      def kikyo(type)
        case type
        when Kikyo::Types::Opaque then type.name
        when Kikyo::Types::Optional then "#{kikyo(type.inner)}?"
        when Kikyo::Types::Record then record(type.c)
        when Kikyo::Types::Array then "Array[#{kikyo(type.elem)}]"
        when Kikyo::Types::Int, Kikyo::Types::Bits then 'Integer'
        else
          return 'bool' if type == Kikyo::Types::BOOL
          return 'String' if type == Kikyo::Types::STRING
          return 'nil' if type == Kikyo::Types::VOID

          raise Unsupported, "no type of Ruby for #{type}"
        end
      end

      def input(input, tags)
        param = input.params.first
        type = case input.kind
               when :cap then 'Integer'
               when :bytes then 'String'
               when :array then "Array[#{kikyo(input.type.elem)}]"
               else
                 c = param.type
                 if VALUES.key?(c.name) && c.pointer?
                   value(c.name)
                 elsif c.pointer? && @records.include?(c.name)
                   record(c.name)
                 else
                   kikyo(input.type)
                 end
               end
        nullable = Array(tags['nullable']).include?(param.name) ||
                   (input.kind == :cap && tags['nullable']&.first&.start_with?('out_'))
        type = "#{type}?" if nullable && !type.end_with?('?')
        [type, param.name]
      end

      def output(output, tags)
        return 'String' if output.kind == :capped && !Array(tags['nullable']).include?(output.param.name)
        return 'String?' if output.kind == :capped

        target = output.param.type.target
        return VALUES.fetch(target.name) if %i[list strings].include?(output.kind) || VALUES.key?(target.name)

        kikyo(output.type)
      end

      def tuple(values)
        return 'nil' if values.empty?

        values.one? ? values.first : "[#{values.join(', ')}]"
      end

      def returned(fn)
        type = fn.return_type
        return VALUES.fetch(type.name) if VALUES.key?(type.name)
        return record(type.name) if type.pointer? && @headers.struct(type.name)&.complete? && type.const

        type_of(type)
      end

      def direct(fn, tags)
        if (state = state_of(fn))
          inputs = inputs_of(fn.params.drop(1))
          return [inputs.map { input(it, tags) }, state]
        end
        return owned(fn, tags) if tags['owned'] && tags['owned'] != ['return']
        return [inputs_of(fn.params).map { input(it, tags) }, 'String?'] if tags['return']

        last = fn.params.last
        view = last&.name == 'out_len' && last.type.text == 'size_t *' && fn.return_type.const && fn.return_type.pointers == 1
        if view || tags['borrowed']
          result = view ? "Array[#{record(fn.return_type.name)}]" : value(fn.params.last.type.name)
          return [inputs_of(fn.params[0...-1]).map { input(it, tags) }, result]
        end

        signature = @mapping.function(fn.name)
        return [signature.inputs.map { input(it, tags) }, 'nil'] if release?(fn)

        values = []
        values << returned(fn) if signature.returned.result?
        if (key = tags['inout']&.first)
          state = signature.inputs.find { it.params.first.name == key }
          values << "#{record(state.params.first.type.name)}#{'?' if Array(tags['nullable']).include?(key)}"
        end
        values.concat(signature.outputs.map { output(it, tags) })
        [signature.inputs.map { input(it, tags) }, tuple(values)]
      end

      def inputs_of(params)
        inputs = []
        i = 0
        while i < params.size
          input, count = Kikyo::CApi::Signature.input_of(params, i, @mapping, params[i].name)
          inputs << input
          i += count
        end
        inputs
      end

      def owned(fn, tags)
        inputs, outputs = fn.params.partition { !it.name.start_with?('out_') }
        values = outputs.map do |param|
          if tags['owned'].include?(param.name)
            "#{@mapping.object(param.type.name).name}?"
          else
            record(param.type.name)
          end
        end
        [inputs_of(inputs).map { input(it, tags) }, tuple(values)]
      end

      def state_of(fn)
        type = fn.params.first&.type
        return nil unless type&.pointer? && @headers.annotations(type.name)['init'] == [fn.name]

        @mapping.object(type.name).name
      end

      def release?(fn)
        type = fn.params.first&.type
        type&.pointer? && @headers.annotations(type.name).values_at('free', 'destroy').compact.flatten.include?(fn.name)
      end

      def protocol_params(fn, arguments, overrides)
        arguments.map do |name|
          if (override = overrides[name])
            next [override.arity == 1 ? override.call(self) : override.call(self, fn), name] if override.respond_to?(:call)

            next [override, name]
          end
          param = fn.params.find { it.name == (name == 'bytes' ? 'p' : name) } or raise Unsupported, "no parameter #{name}"
          type = param.type
          type = if type.pointer? && type.name == 'uint8_t'
                   'String'
                 elsif type.pointer? && type.const && (fn.params[fn.params.index(param) + 1]&.name || '').end_with?('_len')
                   "Array[#{record(type.name)}]"
                 else
                   type_of(type)
                 end
          type = "#{type}?" if Array(@headers.annotations(fn.name)['nullable']).include?(param.name) && !type.end_with?('?')
          [type, name]
        end
      end
    end
  end
end
