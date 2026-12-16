# frozen_string_literal: true

module Kikyo
  class CRuby
    class Exports
      # An exported constructor owns one runtime context per Ruby handle.
      module Handles
        private

        def write_handles(out, methods)
          methods.select(&:initializer?).to_h do |decl|
            ns = decl.namespace
            fail_at(decl, 'an exported constructor needs a managed runtime context') unless runtime.managed_context
            fail_at(decl, 'an exported constructor supplies its own receiver') if @receivers.key?(ns.c_struct)

            name = "#{@prefix}_#{ns.c_prefix}"
            emit_handle(out, ns, name, binding_arity(decl, nil))
            [ns, name]
          end
        end

        def emit_handle(out, ns, name, count)
          out.puts <<~C
            typedef struct {
              #{runtime.context}_t context;
              #{ns.c_struct} instance;
              bool busy, failed;
              #{"VALUE roots[#{count}];" if count.positive?}
            } #{name}_handle_t;

            static void #{name}_mark(void *ptr) {
              #{name}_handle_t *h = ptr;
              #{"for (int i = 0; i < #{count}; ++i) rb_gc_mark(h->roots[i]);" if count.positive?}
              (void)h;
            }
            static void #{name}_free(void *ptr) {
              #{name}_handle_t *h = ptr;
              #{runtime.function(:free)}(&h->context);
              ruby_xfree(h);
            }
            static size_t #{name}_size(const void *ptr) { return sizeof(#{name}_handle_t); }
            static const rb_data_type_t #{name}_type = {
              .wrap_struct_name = "#{ns.name}",
              .function = {.dmark = #{name}_mark, .dfree = #{name}_free, .dsize = #{name}_size},
              .flags = RUBY_TYPED_FREE_IMMEDIATELY,
            };
            static #{name}_handle_t *#{name}_get(VALUE obj) {
              return rb_check_typeddata(obj, &#{name}_type);
            }
          C
          emit_handle_runner(out, name)
        end

        def emit_handle_runner(out, name)
          out.puts <<~C
            typedef struct {
              #{name}_handle_t *handle;
              VALUE (*method)(#{name}_handle_t *, const VALUE *);
              const VALUE *args;
              VALUE result;
            } #{name}_call_t;

            static void #{name}_invoke(#{runtime.context}_t *context, void *data) {
              #{name}_call_t *call = data;
              call->result = call->method(call->handle, call->args);
            }
            static VALUE #{name}_run_call(VALUE data) {
              #{name}_call_t *call = (#{name}_call_t *)data;
              #{runtime.errors.type} err = #{runtime.function(:run)}(&call->handle->context, #{name}_invoke, call);
              if (err == #{runtime.errors.memory}) rb_memerror();
              if (err != #{runtime.errors.success}) rb_raise(rb_eRuntimeError, "native call failed (%d)", (int)err);
              call->handle->failed = false;
              return call->result;
            }
            static VALUE #{name}_finish(VALUE data) {
              #{name}_call_t *call = (#{name}_call_t *)data;
              call->handle->busy = false;
              return Qnil;
            }
            static VALUE #{name}_dispatch(VALUE obj, #{name}_call_t *call) {
              #{name}_handle_t *h = call->handle = #{name}_get(obj);
              if (h->busy) rb_raise(rb_eRuntimeError, "recursive native call");
              if (h->failed) rb_raise(rb_eRuntimeError, "native instance failed");
              h->busy = h->failed = true;
              VALUE result = rb_ensure(#{name}_run_call, (VALUE)call, #{name}_finish, (VALUE)call);
              RB_GC_GUARD(obj);
              return result;
            }
          C
        end

        def emit_handle_method(out, decl, wrapper, name, arity)
          values = Array.new(arity) { "value#{it}" }
          args = decl.initializer? ? values : values.drop(1)
          lines = CCode::Lines.new
          lines.line("static VALUE #{wrapper}_body(#{name}_handle_t *h, const VALUE *args) {")
          lines.indented do
            lines.line("#{runtime.context}_t *#{ctx} = &h->context;")
            lines.line("#{runtime.arena}_t *arena = &#{ctx}->arenas[0];")
            lines.line('(void)arena; (void)args;')
            invoke(lines, decl, args.each_index.map { "args[#{it}]" }, instance: '&h->instance')
          end
          lines.line('}')
          params = ['VALUE self', *values.map { "VALUE #{it}" }].map { text(it) }
          lines.function_head('static VALUE', CCode::Call.new(wrapper, params), ' {')
          lines.indented do
            if decl.initializer?
              lines.line("#{name}_handle_t *h;")
              lines.line("VALUE obj = TypedData_Make_Struct(rb_cObject, #{name}_handle_t, &#{name}_type, h);")
              args.each_with_index { |arg, i| lines.line("h->roots[#{i}] = #{arg};") }
            else
              lines.line('VALUE obj = value0;')
            end
            lines.line("const VALUE values[] = {#{args.join(', ')}};") unless args.empty?
            lines.line("#{name}_call_t call = {.method = #{wrapper}_body, .args = #{args.empty? ? 'NULL' : 'values'}};")
            lines.line("#{'return ' unless decl.initializer?}#{name}_dispatch(obj, &call);")
            lines.line('return obj;') if decl.initializer?
          end
          lines.line('}')
          out.puts lines.to_s, ''
        end
      end
    end
  end
end
