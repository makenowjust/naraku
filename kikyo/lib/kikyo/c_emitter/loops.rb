# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    module Loops
      include CCode

      INDEX_NAMES = %w[i j k m n].freeze

      private

      def while_statement(ir)
        cond = nil
        if attempt { cond = value(ir.cond) }.nil?
          ir.post_test ? @out.line('do {') : condition_line('while', cond)
          @out.indented { block(ir.body, @placement.id_of(ir.body)) }
          @out.line(ir.post_test ? "} while (#{cond.flat});" : '}')
          return
        end

        # A condition needing temporaries must run on continue as well.
        first = temp_name('first') if ir.post_test
        @out.line(first ? "for (bool #{first} = true;; #{first} = false) {" : 'for (;;) {')
        @out.indented do
          if first
            @out.line("if (!#{first}) {")
            @out.indented { loop_guard(ir) }
            @out.line('}')
          else
            loop_guard(ir)
          end
          block(ir.body, @placement.id_of(ir.body))
        end
        @out.line('}')
      end

      def loop_guard(ir)
        condition_line('if', negate(ir.cond))
        @out.indented { @out.line('break;') }
        @out.line('}')
      end

      def sequence_loop(ir)
        sequence = save_value('sequence', ir.array.type, value(ir.array))
        index = ir.index&.c_name || fresh_index
        @loop_indices.push(index)
        @out.line("for (size_t #{index} = 0; #{index} < #{sequence}.len; #{index}++) {")
        @out.indented do
          if (local = ir.params.first)
            @out.line("int64_t #{local.c_name} = #{sequence}.first + (int64_t)#{index} * #{sequence}.step;")
          end
          block(ir.body, @placement.id_of(ir.body))
        end
        @out.line('}')
        @loop_indices.pop
      end

      def each_loop(ir)
        return sequence_loop(ir) if ir.array.type.is_a?(Types::Sequence)

        array = loop_array(ir.array)
        index = ir.index&.c_name || fresh_index
        @loop_indices.push(index)
        @out.line("for (size_t #{index} = 0; #{index} < #{array}len; #{index}++) {")
        @out.indented do
          map = ir.array.type.is_a?(Types::Map)
          element_lines(map ? nil : ir.array.type.elem, ir.params, "#{array}#{map ? 'entries' : 'items'}[#{index}]")
          block(ir.body, @placement.id_of(ir.body))
        end
        @out.line('}')
        @loop_indices.pop
      end

      # `elem` is `nil` for the entries of a Hash.
      def element_lines(elem, params, item)
        if params.size == 1
          local = params[0]
          return unless local
          return @out.line("const #{c_type(local.type)}* #{local.c_name} = &#{item};") if @record_pointers[local]

          @out.line("#{c_value(local.type)} #{local.c_name} = #{item};")
          return
        end
        fields = elem ? elem.fields : %i[key value]
        params.each_with_index do |local, i|
          @out.line("#{c_value(local.type)} #{local.c_name} = #{item}.#{fields[i]};") if local
        end
      end

      # The start of the members of the array of a loop.
      def loop_array(ir)
        expr = value(ir)
        return deref(expr) if expr.is_a?(Address)

        c = expr.flat
        return "#{c}->" if c.match?(/\A[a-z_][a-z0-9_]*\z/) || c.match?(/\Aself->[a-z_][a-z0-9_]*\z/)

        name = temp_name(c[/([a-z_][a-z0-9_]*)\z/, 1] || 'array')
        @out.line("#{c_value(ir.type)} #{name} = #{c};")
        "#{name}->"
      end

      def merge_into_set(ir)
        set = value(ir.set)
        return sequence_loop(ir) if ir.array.type.is_a?(Types::Sequence)

        array = loop_array(ir.array)
        index = fresh_index
        @out.line("for (size_t #{index} = 0; #{index} < #{array}len; #{index}++) {")
        @out.indented { call_statement(Call.new(array_fn(ir.set.type, :add), [text(ctx), arena_for(ir), set, text("#{array}items[#{index}]")])) }
        @out.line('}')
      end

      def sequence_parameter(ir, index)
        return unless ir.sequence && ir.index

        first = ir.sequence.begin
        step = ir.sequence.step
        type = c_value(ir.index.type)
        @out.line("#{type} #{ir.index.c_name} = (#{type})(#{first} + (int64_t)#{index} * #{step});")
      end

      def times_loop(ir)
        index = ir.sequence ? fresh_index : (ir.index&.c_name || fresh_index)
        @loop_indices.push(index)
        count = value(ir.count).flat
        if count.match?(/\A(?:[a-z_][a-z0-9_]*|\d+)\z/)
          @out.line("for (size_t #{index} = 0; #{index} < #{count}; #{index}++) {")
        else
          limit = temp_name('count')
          @out.line("for (size_t #{index} = 0, #{limit} = #{count}; #{index} < #{limit}; #{index}++) {")
        end
        @out.indented do
          sequence_parameter(ir, index)
          block(ir.body, @placement.id_of(ir.body))
        end
        @out.line('}')
        @loop_indices.pop
      end

      def fresh_index
        INDEX_NAMES.find { !@names.include?(it) && !@loop_indices.include?(it) } ||
          (2..).lazy.map { "i#{it}" }.find { !@names.include?(it) && !@loop_indices.include?(it) }
      end
    end
  end
end
