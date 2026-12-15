# frozen_string_literal: true

module Kikyo
  class Program
    # The enums of the translated files that are enums of the C API (`%a{kikyo:c_enum: X_t}`).
    module CEnums
      private

      # The enum of `%a{kikyo:c_enum: c}`, the type of the enum `c` of the C API.
      def c_enum_of(c)
        decl = @namespaces.each_value.flat_map { it.aliases.values }.find do |d|
          d.is_a?(::Array) && d[2].annotations.any? { it.string.strip.delete_prefix('kikyo:c_enum:').strip == c }
        end
        decl && (@alias_types[decl] ||= alias_type(decl))
      end

      # An enum whose symbols are the enumerators of the enum `c` of the C API, after their common prefix.
      def c_enum_type(c, file, line, name, c_base, symbols, doc)
        enum = @c_api.headers.enum(c) or raise Error.new(file.path, line, "#{c} of %a{kikyo:c_enum: #{c}} is not an enum of the headers")
        first, last = enum.enumerators.keys.minmax
        prefix = first.to_s[0, first.to_s.chars.zip(last.to_s.chars).take_while { |x, y| x == y }.size][/\A(\w*)_/, 1].to_s
        symbols.each do |symbol|
          next if enum.enumerators.key?("#{prefix}_#{symbol.upcase}")

          raise Error.new(file.path, line, ":#{symbol} of #{name} has no enumerator #{prefix}_#{symbol.upcase} of #{c}")
        end
        none = enum.enumerators.values.max + 1
        raise Error.new(file.path, line, "#{c} has no value for nil above its enumerators within int") if none > (2**31) - 1

        Types::Enum.new(name:, c:, stem: c_base, prefix:, symbols:, doc:, extern: true, none:)
      end
    end
  end
end
