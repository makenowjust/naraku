# frozen_string_literal: true

require_relative 'types'

module Kikyo
  # Writes the constants of the header: a macro of each constant of the
  # translated modules, the checks of the macros of C of the prelude, and the
  # functions of the bytes of the constant Strings.
  class CConstants
    def initialize(program)
      @program = program
    end

    # The macros of the constants: an integer (its literal as it is written,
    # or the value of its expression), a set of bits, or the call of the
    # function of a String (`write_strings`).
    def write(out)
      @program.each_namespace do |ns|
        ns.constants.each_value do |const|
          next unless const.is_a?(Constant)

          out.line
          out.doc(const.doc)
          value = const.type.is_a?(Types::Str) ? "(#{string_function(const)}())" : value(const)
          out.line("#define #{const.c} #{value}")
        end
      end
    end

    # The checks that the macros of C of the prelude have the values that Kikyo
    # takes (C99 has no static assertion: an array of a negative size does not
    # compile).
    def write_checks(out)
      @program.each_namespace do |ns|
        ns.constants.each_value do |const|
          next unless const.is_a?(ExternConstant)

          out.line
          out.comment(["#{const.c} is #{const.value} (tools/lib/kikyo/prelude.rbs)."])
          out.line("typedef char #{ns.c_prefix}_#{const.name.downcase}_check_t[#{const.c} == #{const.value} ? 1 : -1];")
        end
      end
    end

    # The function of each constant String: its bytes and their array, both
    # static, which the translated methods only read (a String is not
    # written).
    def write_strings(out)
      @program.each_namespace do |ns|
        ns.constants.each_value do |const|
          next unless const.is_a?(Constant) && const.type.is_a?(Types::Str)

          out.line
          out.doc(["The String `#{const.name}` of `#{ns.name.delete_prefix("#{Program::ROOT.join('::')}::")}`."])
          out.line("static inline ink_u8_array_t* #{string_function(const)}(void) {")
          out.indented do
            out.line("static uint8_t bytes[] = #{c_string(const.value)};")
            size = const.value.bytesize
            out.line("static ink_u8_array_t string = {.items = bytes, .len = #{size}, .cap = #{size}};")
            out.line('return &string;')
          end
          out.line('}')
        end
      end
    end

    private

    def string_function(const) = "#{const.c.downcase}_string"

    def value(const)
      return "(#{CExpressions.bits_literal(const.type, const.value)})" if const.type.is_a?(Types::Bits)

      text = const.node.value.is_a?(Prism::IntegerNode) ? const.node.value.slice.delete('_') : const.value.to_s
      macro = { 'uint8_t' => 'UINT8_C', 'uint16_t' => 'UINT16_C', 'uint32_t' => 'UINT32_C', 'uint64_t' => 'UINT64_C',
                'int32_t' => 'INT32_C', 'int64_t' => 'INT64_C' }[const.type.c]
      macro ? "#{macro}(#{text})" : "((#{const.type.c})#{text})"
    end

    # A string literal of C of the bytes.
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
