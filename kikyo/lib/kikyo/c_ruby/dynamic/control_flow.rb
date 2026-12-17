# frozen_string_literal: true

module Kikyo
  class CRuby
    class Dynamic
      module ControlFlow
        private

        def control_flow(node)
          case node.type
          when :index_or_write_node
            receiver = emit(node.receiver)
            index = emit(node.arguments.arguments.fetch(0))
            old = value("rb_funcall(#{receiver}, #{id(:[])}, 1, #{index})")
            line "if (!RTEST(#{old})) {"
            line "#{old} = rb_funcall(#{receiver}, #{id(:[]=)}, 2, #{index}, #{emit(node.value)}); }"
            old
          when :local_variable_or_write_node, :or_node, :and_node
            result = node.type == :local_variable_or_write_node ? read(node) : value(emit(node.left))
            line "if (#{'!' unless node.type == :and_node}RTEST(#{result})) {"
            rhs = node.type == :local_variable_or_write_node ? assign(node, emit(node.value)) : emit(node.right)
            line "#{result} = #{rhs}; }"
            result
          when :if_node, :unless_node
            result = value('Qnil')
            invert = node.type == :unless_node
            line "if (#{'!' if invert}RTEST(#{emit(node.predicate)})) {"
            line "#{result} = #{emit(node.statements)};"
            line '} else {'
            line "#{result} = #{emit(invert ? node.else_clause : node.subsequent)}; }"
            result
          when :case_node
            result = value('Qnil')
            subject = emit(node.predicate)
            node.conditions.each do |clause|
              checks = clause.conditions.map do |cond|
                expr = emit(cond)
                node.predicate ? "RTEST(rb_funcall(#{expr}, #{id(:===)}, 1, #{subject}))" : "RTEST(#{expr})"
              end
              line "if (#{checks.join(' || ')}) {"
              line "#{result} = #{emit(clause.statements)};"
              line '} else {'
            end
            line "#{result} = #{emit(node.else_clause)};"
            line '}' * node.conditions.size
            result
          when :until_node, :while_node
            line 'while (1) {'
            line "if (#{'!' if node.type == :while_node}RTEST(#{emit(node.predicate)})) break;"
            emit(node.statements)
            line '}'
            'Qnil'
          when :begin_node then rescue_body(node)
          when :return_node
            nodes = node.arguments&.arguments || []
            result = nodes.size > 1 ? args(nodes) : emit(nodes.first)
            line @block ? "rb_throw_obj(rb_ary_entry(env, 2), #{result});" : "return #{result};"
            'Qnil'
          when :break_node
            unsupported(node) if node.arguments

            line 'rb_iter_break();'
            'Qnil'
          when :next_node
            unsupported(node) if node.arguments

            line 'return Qnil;'
            'Qnil'
          when :forwarding_super_node then value('rb_call_super(argc, argv)')
          when :lambda_node then value("rb_proc_new(#{callback(node)}, env)")
          when :yield_node
            values = args(node.arguments&.arguments || [])
            value("rb_proc_call(rb_ary_entry(env, 3), #{values})")
          when :defined_node
            expr = node.value
            unsupported(node) unless expr.is_a?(Prism::CallNode) && expr.receiver
            value("(rb_respond_to(#{emit(expr.receiver)}, #{id(expr.name)}) ? rb_str_new_cstr(\"method\") : Qnil)")
          else unsupported(node)
          end
        end
      end
    end
  end
end
