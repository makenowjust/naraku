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
        when 'borrowed'
          values.size == 2 && arg == 'static' && param.start_with?('out_') && type&.const && type.pointers == 2 &&
            fn.params.last.name == param && opaque?(type.name)
        when 'owned'
          values == ['return'] && fn.return_type.pointers == 1 && !fn.return_type.const && annotations(fn.return_type.name).key?('free')
        when 'skip' then values.empty? || (values.one? && !param.empty?)
        when 'return' then values == %w[cstring nullable] && fn.return_type.text == 'const uint8_t *'
        when 'fixed', 'buffer'
          values.size == 2 && type&.pointers == 1 && type.const == (key == 'buffer') &&
            (key == 'buffer' || param.start_with?('out_')) && macro?(arg)
        when 'cleanup'
          release = function(arg)
          values.size == 2 && param.start_with?('out_') && type&.pointer? && release&.params&.one? &&
            release.params.first.type == type && release.return_type.text == 'void'
        when 'nullable' then values.one? && type&.pointer?
        when 'nonempty' then values.one? && type&.text == 'const uint8_t *'
        when 'position' then values.size == 2 && type&.text == 'size_t' && fn.params.any? { it.name == arg && it.type.text == 'const uint8_t *' }
        end
      end

      def valid_struct_annotation?(name, key, values)
        return values.empty? if key == 'opaque'

        tags = annotations(name)
        return values == ['!zero'] && struct(name).complete? && !tags.key?('free') if key == 'init'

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
