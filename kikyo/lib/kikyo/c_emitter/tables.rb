# frozen_string_literal: true

module Kikyo
  class CEmitter
    module Tables
      private

      def write_table(out, table)
        out.line
        ref = table_array(out, table.type, table.value, table.symbol, {}.compare_by_identity)
        out.line("#{c_value(table.type)} const #{table.symbol} = #{ref};")
      end

      def table_array(out, type, values, name, seen)
        return seen[values] if seen.key?(values)

        elem = type.elem
        items = if elem.is_a?(Types::Array)
                  values.map.with_index { |row, i| table_array(out, elem, row, "#{name}_#{i}", seen) }
                elsif elem.is_a?(Types::Enum)
                  values.map { elem.constant(it) }
                else
                  values
                end
        out.line("static #{c_value(elem)} #{name}_items[] = {")
        out.indented do
          items.each_slice(64) do |row|
            out.line("#{row.map { table_item(it) }.join(',')},")
          end
        end
        out.line('};')
        out.line("static #{c_type(type)} #{name}_array = {#{name}_items, #{items.size}, #{items.size}};")
        seen[values] = "&#{name}_array"
      end

      def table_item(item)
        case item
        when Array then "{#{item.map { table_item(it) }.join(',')}}"
        when -(1 << 63) then 'INT64_MIN'
        when (1 << 63).. then "UINT64_C(#{item})"
        else item
        end
      end
    end
  end
end
