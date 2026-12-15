# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CEmitter
    module Branches
      include CCode

      private

      def if_statement(ir, else_if: false)
        temps = @temps.dup
        lines = @out.capture { @cond = value(ir.cond) }
        if else_if && !lines.empty?
          # The statements of the condition go in the else, made there again.
          @temps = temps
          @out.line('} else {')
          @out.indented { if_statement(ir) }
          @out.line('}')
          return
        end
        @out.add(lines)
        condition_line(else_if ? '} else if' : 'if', @cond)
        @out.indented { block(ir.then_body, @placement.id_of(ir.then_body)) }
        if ir.else_body.size == 1 && ir.else_body[0].is_a?(IR::If) && @placement.top_of(@placement.id_of(ir.else_body)).empty?
          comments(ir.else_body[0])
          if_statement(ir.else_body[0], else_if: true)
          return
        end
        unless ir.else_body.empty?
          @out.line('} else {')
          @out.indented { block(ir.else_body, @placement.id_of(ir.else_body)) }
        end
        @out.line('}')
      end

      def case_statement(ir)
        arms = ir.arms.map { |values, body| [values, -> { block(body, @placement.id_of(body)) }, body] }
        else_arm = ir.else_body.empty? ? nil : -> { block(ir.else_body, @placement.id_of(ir.else_body)) }
        switch(ir.subject, arms, else_arm, exhaustive: IR.exhaustive?(ir.subject, ir.arms),
                                           bodies: [*ir.arms.map(&:last), ir.else_body])
      end

      # With a `break` of a loop in an arm, which would end the switch in C, the
      # arms are an if-else chain.
      def switch(subject, arms, else_arm, exhaustive:, bodies: [])
        subject_c = value(subject)
        if breaks_loop?(bodies)
          arms.each_with_index do |(values, writer), i|
            cond = values.map { "#{subject_c.flat} == #{value(it).flat}" }.join(' || ')
            @out.line("#{i.zero? ? 'if' : '} else if'} (#{cond}) {")
            @out.indented { writer.call }
          end
          if else_arm
            @out.line('} else {')
            @out.indented { else_arm.call }
          end
          @out.line('}')
          return
        end
        # C does not know that an enum has no other value: the last arm of an
        # exhaustive switch whose arms all return is also the default.
        returns = !else_arm && exhaustive && bodies.size == arms.size + 1 &&
                  bodies[...-1].all? { IR.ends_method?(it) }
        # The tag of a union has also that of `nil`, which no arm has.
        complete = exhaustive && !subject.is_a?(IR::Tag)
        @out.line("switch (#{subject_c.flat}) {")
        @out.indented do
          arms.each_with_index do |(values, writer, body), i|
            values.each { @out.line("case #{value(it).flat}:") }
            @out.line('default:') if returns && i == arms.size - 1
            arm(writer, body)
          end
          if else_arm || (!complete && !returns)
            @out.line('default:')
            if else_arm
              arm(else_arm, bodies.size == arms.size + 1 ? bodies.last : nil)
            else
              @out.indented { @out.line('break;') }
            end
          end
        end
        @out.line('}')
      end

      def arm(writer, body)
        lines = @out.capture { @out.indented { writer.call } }
        ends = body && (IR.ends_method?(body) || body.last.is_a?(IR::Next))
        if lines.any? { declaration_line?(it) }
          @out.line('{')
          @out.add(lines)
          @out.indented { @out.line('break;') } unless ends
          @out.line('}')
        else
          @out.add(lines)
          @out.indented { @out.line('break;') } unless ends
        end
      end

      def declaration_line?(line)
        line.match?(/\A\s*(?:const )?[a-z_][a-z0-9_]*\** \**[a-z_][a-z0-9_]*(?:(?: = .*)?;| =)\z/) &&
          !line.match?(/\A\s*(?:return|break|continue|goto)\b/)
      end

      def breaks_loop?(bodies)
        found = false
        walk_out_of_loops(bodies) { found = true if it.is_a?(IR::Break) }
        found
      end

      def walk_out_of_loops(stmts, &)
        stmts.each do |stmt|
          case stmt
          when ::Array then walk_out_of_loops(stmt, &)
          when IR::While, IR::Loop, IR::Each, IR::Times then nil
          when IR::If
            walk_out_of_loops(stmt.then_body, &)
            walk_out_of_loops(stmt.else_body, &)
          when IR::Case
            stmt.arms.each { walk_out_of_loops(it[1], &) }
            walk_out_of_loops(stmt.else_body, &)
          else yield stmt
          end
        end
      end

      # A condition that does not fit is split as clang-format splits it.
      def condition_line(keyword, cond)
        flat = "#{keyword} (#{cond.flat}) {"
        return @out.line(flat) if @out.fits?(flat)

        @out.line("#{keyword} (")
        @out.indented { @out.statement('', cond, '') }
        @out.line(') {')
      end
    end
  end
end
