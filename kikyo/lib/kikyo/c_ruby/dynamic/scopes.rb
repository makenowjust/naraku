# frozen_string_literal: true

module Kikyo
  class CRuby
    class Dynamic
      module Scopes
        private

        # Slot 0 holds self, 1 the parent environment, 2 the nonlocal return tag
        # and 3 the method block. Ruby arrays keep captures valid across GC.
        def scope(node, parent: false)
          saved = [@locals, @module_function, @block]
          @locals = [node.locals, *(parent ? @locals : [])]
          @block = parent
          @module_function = false
          captures = parent ? 'outer, rb_ary_entry(outer, 2), rb_ary_entry(outer, 3)' : 'Qnil, Qnil, Qnil'
          line "RB_UNUSED_VAR(VALUE env) = rb_ary_new_from_args(4, self, #{captures});"
          yield
          @locals, @module_function, @block = saved
        end

        def slot(name, depth = 0)
          env = 'env'
          depth.times { env = "rb_ary_entry(#{env}, 1)" }
          idx = @locals.fetch(depth).index(name) or raise "unknown local #{name}"
          "#{env}, #{idx + 4}"
        end

        def parameters(params, block: false)
          return unless params

          unsupported(params) unless params.compact_child_nodes.all? do |n|
            %i[required_parameter_node optional_parameter_node rest_parameter_node].include?(n.type)
          end
          args = params.requireds + params.optionals
          if params.rest
            unsupported(params) unless args.empty? && params.rest.name

            line "rb_ary_store(#{slot(params.rest.name)}, rb_ary_new_from_values(argc, argv));"
          end
          if block && args.size > 1
            line 'VALUE tuple = argc == 1 ? rb_check_array_type(argv[0]) : Qnil;'
            line 'if (!NIL_P(tuple)) { argc = RARRAY_LENINT(tuple); argv = RARRAY_CONST_PTR(tuple); }'
          end
          args.each_with_index do |arg, i|
            line "if (argc > #{i}) rb_ary_store(#{slot(arg.name)}, argv[#{i}]);"
            next unless arg.is_a?(Prism::OptionalParameterNode)

            line 'else {'
            line "rb_ary_store(#{slot(arg.name)}, #{emit(arg.value)});"
            line '}'
          end
        end

        def emit_method(node)
          select = @select
          @select = nil
          fn = function('int argc, VALUE *argv, VALUE self') do
            scope(node) do
              params = node.parameters
              min = params ? params.requireds.size : 0
              line "rb_check_arity(argc, #{min}, #{min + (params&.optionals&.size || 0)});" unless params&.rest
              parameters(params)
              line 'if (rb_block_given_p()) rb_ary_store(env, 3, rb_block_proc());'
              if node.body && nonlocal_return?(node.body)
                body = function('RB_BLOCK_CALL_FUNC_ARGLIST(tag, env)') do
                  line 'RB_UNUSED_VAR(VALUE self) = rb_ary_entry(env, 0);'
                  line "return #{emit(node.body)};"
                end
                line 'rb_ary_store(env, 2, rb_obj_alloc(rb_cObject));'
                line "return rb_catch_obj(rb_ary_entry(env, 2), #{body}, env);"
              else
                line "return #{emit(node.body)};"
              end
            end
          end
          @select = select
          kind = if node.receiver
                   unsupported(node) unless node.receiver.is_a?(Prism::SelfNode)
                   'singleton_method'
                 elsif @module_function
                   'module_function'
                 else
                   'method'
                 end
          line "rb_define_#{kind}(self, #{node.name.to_s.dump}, #{fn}, -1);"
          'Qnil'
        end

        def nonlocal_return?(node, block: false)
          return block if node.is_a?(Prism::ReturnNode)

          node.compact_child_nodes.any? { nonlocal_return?(it, block: block || node.is_a?(Prism::BlockNode)) }
        end

        def callback(node)
          function('RB_BLOCK_CALL_FUNC_ARGLIST(yielded, outer)') do
            line 'RB_UNUSED_VAR(VALUE self) = rb_ary_entry(outer, 0);'
            scope(node, parent: true) do
              parameters(node.parameters&.parameters, block: true)
              line "return #{emit(node.body)};"
            end
          end
        end
      end
    end
  end
end
