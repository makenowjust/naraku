# frozen_string_literal: true

module Kikyo
  class CRuby
    class ClassBindings < Exports
      module Storage
        private

        def emit_storage
          size = @storage[:size] ? "#{Names.identifier(@storage[:size])}()" : "sizeof(#{@root})"
          release = @storage[:dispose]
          if @scoped
            emit_scoped_constructor
            size = "sizeof(#{@prefix}_data_t)"
            release = "#{@prefix}_dispose"
          end
          @out.puts <<~C
            static VALUE #{@prefix}_class;
            static size_t #{@prefix}_size(const void *ptr) { return #{size}; }
            static void #{@prefix}_free(void *ptr) {
              if (!ptr) return;
              #{"#{Names.identifier(release)}(ptr);" if release}
              ruby_xfree(ptr);
            }
            static const rb_data_type_t #{@prefix}_type = {
              .wrap_struct_name = "#{@owner.name}",
              .function = {.dfree = #{@prefix}_free, .dsize = #{@prefix}_size},
              .flags = RUBY_TYPED_FREE_IMMEDIATELY,
            };
            static #{@root} *#{@prefix}_ptr(VALUE machine) {
              #{@root} *ptr = rb_check_typeddata(machine, &#{@prefix}_type);
              if (!ptr) rb_raise(rb_eRuntimeError, "uninitialized native object");
              return ptr;
            }
            static VALUE #{@prefix}_new(void) {
              VALUE obj = TypedData_Wrap_Struct(#{@prefix}_class, &#{@prefix}_type, NULL);
              RTYPEDDATA_DATA(obj) = ruby_xcalloc(1, #{size});
              return obj;
            }
          C
          @registrations << %(  VALUE machine = #{@prefix}_class = rb_define_class_under(mod, "#{@handle}", rb_cObject);)
          @registrations << "  rb_global_variable(&#{@prefix}_class);"
          @registrations << '  rb_undef_alloc_func(machine);'
          emit_loader if @storage[:load]
        end

        # The host loader runs the translated constructor inside its own
        # context. Keep the old storage alive until the new one is ready.
        def emit_loader
          loader = Names.identifier(@storage.fetch(:load))
          @reload = @methods.fetch(@owner).find { it.name == @storage[:reload] }
          fail_at(@init, 'reload needs an exported zero-argument instance method') unless @reload&.instance? && @reload.params.empty?
          @out.puts <<~C
            static VALUE #{@prefix}_build(VALUE args) {
              VALUE machine = #{@prefix}_new();
              rb_obj_freeze(args);
              rb_ivar_set(machine, rb_intern("@arguments"), args);
              #{loader}(#{@prefix}_ptr(machine), args, NULL, #{@init.c_name}, #{@reload.c_name});
              RB_GC_GUARD(machine);
              return machine;
            }
            static VALUE #{@prefix}_load(int argc, VALUE *argv, VALUE klass) {
              return #{@prefix}_build(rb_ary_new_from_values(argc, argv));
            }
            static VALUE #{@prefix}_reload(VALUE self) {
              VALUE machine = rb_ivar_get(self, rb_intern("#{@ivar}"));
              if (NIL_P(machine)) return rb_call_super(0, NULL);
              VALUE fresh = #{@prefix}_new();
              VALUE args = rb_ivar_get(machine, rb_intern("@arguments"));
              Check_Type(args, T_ARRAY);
              #{@root} *old = #{@prefix}_ptr(machine);
              #{loader}(#{@prefix}_ptr(fresh), args, old, #{@init.c_name}, #{@reload.c_name});
              RTYPEDDATA_DATA(machine) = RTYPEDDATA_DATA(fresh);
              RTYPEDDATA_DATA(fresh) = NULL;
              #{@prefix}_free(old);
              RB_GC_GUARD(fresh);
              return Qnil;
            }
          C
          @registrations << %(  rb_define_singleton_method(machine, "load", #{@prefix}_load, -1);)
          register_method('mod', @reload.name, "#{@prefix}_reload", 0)
        end

        def emit_initializer
          @out.puts "static VALUE #{@prefix}_initialize(int argc, VALUE *argv, VALUE self) {"
          if @prepare
            @out.puts %(  VALUE prepared = rb_funcallv(self, rb_intern("#{Names.identifier(@prepare)}"), argc, argv);)
            @out.puts '  if (NIL_P(prepared)) return rb_call_super(argc, argv);', '  Check_Type(prepared, T_ARRAY);'
          end
          if @storage[:load]
            if @prepare
              @out.puts "  VALUE machine = #{@prefix}_build(rb_ary_dup(prepared));"
            else
              @out.puts "  VALUE machine = #{@prefix}_load(argc, argv, #{@prefix}_class);"
            end
          else
            emit_plain_constructor
          end
          @out.puts %(  rb_ivar_set(self, rb_intern("#{@ivar}"), machine);), *@publish, '  return Qnil;', '}'
          @registrations << %(  rb_define_private_method(mod, "initialize", #{@prefix}_initialize, -1);)
        end

        def constructor_args(instance, base)
          args = @init.uses_self ? [instance] : []
          @init.params.each_index { |i| args << "#{'&' if @init.pointer_params[i]}#{base}input#{i}" }
          args
        end

        # Run translated allocations under the standard runtime's error
        # boundary. Convert Ruby arguments before entering the callback.
        def emit_scoped_constructor
          fields = @init.params.each_with_index.map { |(_, type), i| "  #{c_value(type)} input#{i};" }
          args = ['ctx']
          args << '&ctx->arenas[0]' if @init.fallible
          args.concat(constructor_args('&args->data->instance', 'args->'))
          @out.puts <<~C
            typedef struct {
              #{@root} instance;
              #{runtime.context}_t context;
            } #{@prefix}_data_t;
            typedef struct {
              #{@prefix}_data_t *data;
            #{fields.join("\n")}
            } #{@prefix}_args_t;
            static void #{@prefix}_construct(#{runtime.context}_t *ctx, void *ptr) {
              #{@prefix}_args_t *args = ptr;
              #{@init.c_name}(#{args.join(', ')});
            }
            static void #{@prefix}_dispose(void *ptr) {
              #{runtime.function(:free)}(&((#{@prefix}_data_t*)ptr)->context);
            }
          C
        end

        def emit_plain_constructor
          fail_at(@init, 'prepare requires a storage loader') if @prepare
          count = @init.params.size
          @out.puts "  rb_check_arity(argc, #{count}, #{count});", "  VALUE machine = #{@prefix}_new();"
          lines = CCode::Lines.new
          lines.indented do
            read_inputs(lines, @init, Array.new(count) { "argv[#{it}]" })
            if @scoped
              inputs = ['RTYPEDDATA_DATA(machine)', *Array.new(count) { "input#{it}" }]
              lines.line("#{@prefix}_args_t args = {#{inputs.join(', ')}};")
              lines.line("int error = #{runtime.function(:run)}(&args.data->context, #{@prefix}_construct, &args);")
              lines.line(%(if (error) rb_raise(rb_eRuntimeError, "native constructor failed (%d)", error);))
            else
              call_line(lines, '', @init.c_name, constructor_args("#{@prefix}_ptr(machine)", ''))
            end
          end
          @out.puts lines.to_s
        end
      end
    end
  end
end
