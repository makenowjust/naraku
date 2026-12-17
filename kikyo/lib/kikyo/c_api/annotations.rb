# frozen_string_literal: true

module Kikyo
  class CApi
    # Clang associates documentation comments with the actual declaration, even
    # across export macros. Only commands in that comment belong to this name.
    module Annotations
      def annotations(name) = @annotations.fetch(name, {})

      def opaque?(name)
        record = struct(name)
        record && (!record.complete? || annotations(name).any? { |key, _| %w[opaque init free destroy].include?(key) })
      end

      private

      def read_annotations(decl)
        name = decl['name']
        comment = decl.fetch('inner', []).find { it['kind'] == 'FullComment' }
        return unless comment

        comment.fetch('inner', []).each do |paragraph|
          parts = paragraph.fetch('inner', [])
          parts.each_with_index do |part, i|
            next unless part['kind'] == 'InlineCommandComment' && part['name'] == 'kikyo'

            text = parts[i + 1]&.fetch('text', nil).to_s.strip
            key, args = text.split(':', 2).map(&:strip)
            values = args.to_s.split(',', -1).map(&:strip)
            values = [args] if key == 'skip' && args
            tags = @annotations[name] ||= {}
            raise Headers::Error, "#{name}: duplicate @kikyo #{key}" if tags.key?(key)

            tags[key] = values
          end
        end
      end

      def validate_annotations
        @annotations.each do |name, tags|
          tags.each do |key, values|
            next if valid_annotation?(name, key, values)

            raise Headers::Error, "#{name}: invalid @kikyo #{key}: #{values.join(', ')}"
          end
        end
      end

      def valid_annotation?(name, key, values)
        return valid_struct_annotation?(name, key, values) if struct(name)

        fn = function(name) or return false
        param, arg = values
        type = fn.params.find { it.name == param }&.type
        case key
        when 'borrowed', 'owned', 'keep', 'retain'
          valid_lifetime?(fn, key, values, type)
        when 'skip' then values.empty? || (values.one? && !param.empty?)
        when 'return' then values == %w[cstring nullable] && fn.return_type.text == 'const uint8_t *'
        when 'fixed'
          values.size == 2 && type&.pointers == 1 && !type.const && param.start_with?('out_') && macro?(arg)
        when 'buffer' then valid_buffer?(fn, values)
        when 'discard' then valid_discard?(fn, values)
        when 'cleanup'
          release = function(arg)
          values.size == 2 && param.start_with?('out_') && type&.pointer? && release&.params&.one? &&
            release.params.first.type == type && release.return_type.text == 'void'
        when 'inout'
          values.one? && !param.start_with?('out_') && type&.pointers == 1 && !type.const && struct(type.name)&.complete? && !opaque?(type.name)
        when 'capacity'
          values.size == 2 && param == 'cap' && type&.text == 'size_t' && macro?(arg) &&
            fn.params.each_cons(2).any? { |prev, cur| cur.name == param && prev.name.start_with?('out_') && prev.type.text == 'uint8_t *' }
        when 'nullable' then values.one? && type&.pointer?
        when 'nonempty' then values.one? && type&.text == 'const uint8_t *'
        when 'position' then values.size == 2 && type&.text == 'size_t' && fn.params.any? { it.name == arg && it.type.text == 'const uint8_t *' }
        end
      end

      # Discard only non-owning outputs. A writable T** may transfer ownership.
      def valid_discard?(fn, names)
        return false if names.empty? || fn.return_type.pointer? || annotations(fn.name).size != 1

        outputs = fn.params.last(names.size)
        return false unless outputs.map(&:name) == names

        outputs.all? do |param|
          type = param.type
          next false unless param.name == 'out' || param.name.start_with?('out_')

          (type.pointers == 2 && type.const) ||
            (type.pointers == 1 && !type.const && %w[bool _Bool size_t int32_t uint32_t int64_t uint64_t].include?(type.name))
        end
      end

      def valid_buffer?(fn, values)
        *names, limit = values
        names.any? && names.uniq == names && macro?(limit) && names.all? do |input|
          fn.params.each_cons(2).any? do |data, length|
            data.name == input && data.type.const && data.type.pointers == 1 && length.type.text == 'size_t'
          end
        end
      end

      def valid_lifetime?(fn, key, values, type)
        param, arg = values
        case key
        when 'borrowed'
          values.size == 2 && arg == 'static' && param.start_with?('out_') && type&.const && type.pointers == 2 &&
            fn.params.last.name == param && opaque?(type.name)
        when 'owned'
          valid_ownership?(fn, values)
        when 'retain'
          state = fn.params.first&.type
          state && annotations(state.name)['init'] == [fn.name] && !values.empty? && values.uniq == values &&
            values.all? { |value| fn.params.drop(1).any? { it.name == value && it.type.pointers == 1 } }
        when 'keep'
          values.size == 2 && annotations(fn.name)['owned']&.include?(param) && param.start_with?('out_') &&
            fn.params.any? { it.name == arg && it.type.pointers == 1 && opaque?(it.type.name) && !arg.start_with?('out_') }
        end
      end

      def valid_ownership?(fn, values)
        if values == ['return']
          type = fn.return_type
          return type.pointers == 1 && !type.const && annotations(type.name).key?('free')
        end
        return false if values.empty? || values.uniq != values

        values.all? do |key|
          type = fn.params.find { it.name == key }&.type
          key.start_with?('out_') && type&.pointers == 2 && !type.const && annotations(type.name).key?('free')
        end
      end

      def valid_struct_annotation?(name, key, values)
        return values.empty? if key == 'opaque'

        tags = annotations(name)
        if key == 'init'
          return false unless values.one? && struct(name).complete? && !tags.key?('free')
          return true if values == ['!zero']

          init = function(values.first) or return false
          state = init.params.first&.type
          return state&.pointers == 1 && !state.const && state.name == name && init.return_type.text == 'void' &&
                 values != tags['destroy'] && init.params.drop(1).all?(&:name)
        end

        op = function(values.first)
        return false unless opaque?(name) && values.one? && op&.params&.one?

        type = op.params.first.type
        return false unless type.pointers == 1 && type.name == name

        return op.return_type.text == 'size_t' && annotations(name).key?('free') if key == 'size'
        return false if type.const || op.return_type.text != 'void'

        key == 'free' || (key == 'destroy' && tags.key?('init'))
      end
    end
  end
end
