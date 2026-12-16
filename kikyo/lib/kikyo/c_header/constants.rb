# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CHeader
    # Writes the constants of the header.
    class Constants
      include CCode::TypeNames

      def write_externals(out)
        @program.each_namespace do |ns|
          ns.constants.each_value do |const|
            next unless const.is_a?(Program::ExternalConstant) || const.is_a?(Program::StaticTable)

            type = c_value(const.type)
            type = "const #{type}*" if const.indirect?
            out.line("extern #{type} const #{const.symbol};")
          end
        end
      end

      def initialize(program)
        @program = program
        @project = program.project
      end

      def write(out)
        @program.each_namespace do |ns|
          ns.constants.each_value do |const|
            next unless const.is_a?(Program::Constant)

            out.line
            out.doc(const.doc)
            if const.type.is_a?(Types::Array)
              write_table(out, const)
              next
            end
            value = const.type.is_a?(Types::Str) ? "(#{string_function(const)}())" : value(const)
            out.line("#define #{const.c} #{value}")
          end
        end
      end

      # The bytes are static: the translated methods only read them.
      def write_strings(out)
        @program.each_namespace do |ns|
          ns.constants.each_value do |const|
            next unless const.is_a?(Program::Constant) && const.type.is_a?(Types::Str)

            out.line
            out.doc(["The String `#{const.name}` of `#{ns.name.delete_prefix("#{@project.root.join('::')}::")}`."])
            out.line("static inline #{@project.prefix}_u8_array_t* #{string_function(const)}(void) {")
            out.indented do
              out.line("static uint8_t bytes[] = #{c_string(const.value)};")
              size = const.value.bytesize
              out.line("static #{@project.prefix}_u8_array_t string = {.items = bytes, .len = #{size}, .cap = #{size}};")
              out.line('return &string;')
            end
            out.line('}')
          end
        end
      end

      private

      def write_table(out, const)
        elem = const.type.elem
        out.line("static inline #{elem.c} #{const.c}(size_t index) {")
        out.indented do
          out.line("static const #{elem.c} items[] = {")
          out.indented do
            const.value.each_slice(8) do |row|
              out.line("#{row.map { |n| integer(elem, n.to_s) }.join(', ')},")
            end
          end
          out.line('};')
          out.line('return items[index];')
        end
        out.line('}')
      end

      def string_function(const) = "#{const.c.downcase}_string"

      def value(const)
        return "(#{CCode.bits_literal(const.type, const.value)})" if const.type.is_a?(Types::Bits)

        if const.type.is_a?(Types::Tuple)
          fields = const.type.types.zip(const.value).map { |type, n| integer(type, n.to_s) }
          return "((#{c_type(const.type)}){#{fields.join(', ')}})"
        end

        text = const.node.value.is_a?(Prism::IntegerNode) ? const.node.value.slice.delete('_') : const.value.to_s
        integer(const.type, text)
      end

      def integer(type, text)
        return 'INT64_MIN' if type.c == 'int64_t' && text == '-9223372036854775808'

        macro = { 'uint8_t' => 'UINT8_C', 'uint16_t' => 'UINT16_C', 'uint32_t' => 'UINT32_C', 'uint64_t' => 'UINT64_C',
                  'int32_t' => 'INT32_C', 'int64_t' => 'INT64_C' }[type.c]
        macro ? "#{macro}(#{text})" : "((#{type.c})#{text})"
      end

      def c_string(bytes)
        body = bytes.each_byte.map do |b|
          if b.between?(0x20, 0x7E) && !'"\\?'.include?(b.chr) then b.chr
          else format('\\%03o', b)
          end
        end
        "\"#{body.join}\""
      end
    end
  end
end
