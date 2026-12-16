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
            static #{@root} *#{@prefix}_ptr(VALUE storage) {
              #{@root} *ptr = rb_check_typeddata(storage, &#{@prefix}_type);
              if (!ptr) rb_raise(rb_eRuntimeError, "uninitialized native object");
              return ptr;
            }
            static VALUE #{@prefix}_new(void) {
              VALUE obj = TypedData_Wrap_Struct(#{@prefix}_class, &#{@prefix}_type, NULL);
              RTYPEDDATA_DATA(obj) = ruby_xcalloc(1, #{size});
              return obj;
            }
          C
          if @direct
            @registrations << %(  VALUE klass = #{@prefix}_class = rb_const_get_at(mod, rb_intern("#{@owner.names.last}"));)
            @registrations << %(  rb_define_alloc_func(klass, #{@prefix}_allocate);)
            @out.puts <<~C
              static VALUE #{@prefix}_allocate(VALUE klass) {
                return TypedData_Wrap_Struct(klass, &#{@prefix}_type, NULL);
              }
            C
          else
            @registrations << %(  VALUE klass = #{@prefix}_class = rb_define_class_under(mod, "#{@handle}", rb_cObject);)
            @registrations << '  rb_undef_alloc_func(klass);'
          end
          @registrations << "  rb_global_variable(&#{@prefix}_class);"
          emit_loader if @storage[:load]
        end

        # The host loader runs the translated constructor inside its own
        # context. Keep the old storage alive until the new one is ready.
        def emit_loader
          loader = Names.identifier(@storage.fetch(:load))
          return if @direct && !@storage[:reload]

          @reload = @methods.fetch(@owner).find { it.name == @storage[:reload] }
          fail_at(@init, 'reload needs an exported zero-argument instance method') unless @reload&.instance? && @reload.params.empty?
          return emit_direct_loader(loader) if @direct

          @out.puts <<~C
            static VALUE #{@prefix}_build(VALUE args) {
              VALUE storage = #{@prefix}_new();
              rb_obj_freeze(args);
              rb_ivar_set(storage, rb_intern("@arguments"), args);
              #{loader}(#{@prefix}_ptr(storage), args, NULL, #{@init.c_name}, #{@reload.c_name});
              RB_GC_GUARD(storage);
              return storage;
            }
            static VALUE #{@prefix}_load(int argc, VALUE *argv, VALUE klass) {
              return #{@prefix}_build(rb_ary_new_from_values(argc, argv));
            }
            static VALUE #{@prefix}_reload(VALUE self) {
              VALUE storage = rb_ivar_get(self, rb_intern("#{@ivar}"));
              if (NIL_P(storage)) return rb_call_super(0, NULL);
              VALUE fresh = #{@prefix}_new();
              VALUE args = rb_ivar_get(storage, rb_intern("@arguments"));
              Check_Type(args, T_ARRAY);
              #{@root} *old = #{@prefix}_ptr(storage);
              #{loader}(#{@prefix}_ptr(fresh), args, old, #{@init.c_name}, #{@reload.c_name});
              RTYPEDDATA_DATA(storage) = RTYPEDDATA_DATA(fresh);
              RTYPEDDATA_DATA(fresh) = NULL;
              #{@prefix}_free(old);
              RB_GC_GUARD(fresh);
              return Qnil;
            }
          C
          @registrations << %(  rb_define_singleton_method(klass, "load", #{@prefix}_load, -1);)
          register_method('mod', @reload.name, "#{@prefix}_reload", 0)
        end

        def emit_direct_loader(loader)
          @out.puts <<~C
            static VALUE #{@prefix}_reload(VALUE self) {
              rb_check_frozen(self);
              VALUE args = rb_ivar_get(self, rb_intern("@arguments"));
              Check_Type(args, T_ARRAY);
              VALUE fresh = #{@prefix}_new();
              #{@root} *old = RTYPEDDATA_DATA(self);
              #{loader}(#{@prefix}_ptr(fresh), args, old, #{@init.c_name}, #{@reload.c_name});
              RTYPEDDATA_DATA(self) = RTYPEDDATA_DATA(fresh);
              RTYPEDDATA_DATA(fresh) = NULL;
              #{@prefix}_free(old);
              RB_GC_GUARD(fresh);
              return Qnil;
            }
          C
          register_method('klass', @reload.name, "#{@prefix}_reload", 0)
        end

        def emit_initializer
          @out.puts "static VALUE #{@prefix}_initialize(int argc, VALUE *argv, VALUE self) {"
          if @direct
            args = @prepare ? %(rb_funcallv(self, rb_intern("#{Names.identifier(@prepare)}"), argc, argv)) : 'rb_ary_new_from_values(argc, argv)'
            @out.puts <<~C
              if (RTYPEDDATA_DATA(self)) rb_raise(rb_eRuntimeError, "already initialized");
              VALUE args = #{args};
              Check_Type(args, T_ARRAY);
            C
            if @reload
              @out.puts <<~C
                rb_ivar_set(self, rb_intern("@arguments"), rb_obj_freeze(rb_ary_dup(args)));
                #{@prefix}_reload(self);
              C
            else
              @out.puts <<~C
                VALUE fresh = #{@prefix}_new();
                #{Names.identifier(@storage.fetch(:load))}(#{@prefix}_ptr(fresh), args, #{@init.c_name});
                RTYPEDDATA_DATA(self) = RTYPEDDATA_DATA(fresh);
                RTYPEDDATA_DATA(fresh) = NULL;
                RB_GC_GUARD(fresh);
              C
            end
            @out.puts(*@publish, '  return Qnil;', '}')
            @registrations << %(  rb_define_private_method(klass, "initialize", #{@prefix}_initialize, -1);)
            return
          end
          if @prepare
            @out.puts %(  VALUE prepared = rb_funcallv(self, rb_intern("#{Names.identifier(@prepare)}"), argc, argv);)
            @out.puts '  if (NIL_P(prepared)) return rb_call_super(argc, argv);', '  Check_Type(prepared, T_ARRAY);'
          end
          if @storage[:load]
            if @prepare
              @out.puts "  VALUE storage = #{@prefix}_build(rb_ary_dup(prepared));"
            else
              @out.puts "  VALUE storage = #{@prefix}_load(argc, argv, #{@prefix}_class);"
            end
          else
            emit_plain_constructor
          end
          @out.puts %(  rb_ivar_set(self, rb_intern("#{@ivar}"), storage);), *@publish, '  return Qnil;', '}'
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
          @out.puts "  rb_check_arity(argc, #{count}, #{count});", "  VALUE storage = #{@prefix}_new();"
          lines = CCode::Lines.new
          lines.indented do
            read_inputs(lines, @init, Array.new(count) { "argv[#{it}]" })
            if @scoped
              inputs = ['RTYPEDDATA_DATA(storage)', *Array.new(count) { "input#{it}" }]
              lines.line("#{@prefix}_args_t args = {#{inputs.join(', ')}};")
              lines.line("int error = #{runtime.function(:run)}(&args.data->context, #{@prefix}_construct, &args);")
              lines.line(%(if (error) rb_raise(rb_eRuntimeError, "native constructor failed (%d)", error);))
            else
              call_line(lines, '', @init.c_name, constructor_args("#{@prefix}_ptr(storage)", ''))
            end
          end
          @out.puts lines.to_s
        end
      end
    end
  end
end
