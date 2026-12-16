# frozen_string_literal: true

require_relative 'class_bindings/storage'

module Kikyo
  class CRuby
    # A prepended module owns one TypedData handle per host instance. Direct
    # children hold that handle, never a pointer into replaceable storage.
    class ClassBindings < Exports
      include Storage

      def initialize(project, prefix:, embedded:, storage: {}, prepare: nil, around: {}, readers: {}, rename: {},
                     inputs: {}, results: {})
        super(project, prefix:, inputs:, results:)
        @embedded = embedded
        @handle = Names.identifier(storage.fetch(:handle, 'State'))
        raise ArgumentError, 'a handle needs a Ruby class name' unless /\A[A-Z]/.match?(@handle)

        @ivar = "@#{Names.snake(@handle)}"
        @direct = storage[:direct]
        @ivar = '@owner' if @direct
        @storage = storage
        @prepare = prepare
        @around = around
        @readers = readers
        @rename = rename
      end

      def write_class(out, owner, methods, register:)
        @owner = owner
        @out = out
        @methods = methods.group_by(&:namespace)
        @init = @methods[owner]&.find(&:initializer?)
        raise ArgumentError, 'expected a cext class with a cext initializer' unless owner.cext && @init

        @root = owner.c_struct
        fail_at(@init, 'direct storage requires a loader') if @direct && !@storage[:load]
        @scoped = !@storage[:load] && (@init.fallible || @init.throws)
        if @scoped && (!runtime.managed_context || !@storage.except(:handle).empty?)
          fail_at(@init,
                  'a custom runtime or storage needs a loader for fallible constructors')
        end
        @registrations = []
        @publish = []
        @views = {}
        emit_storage
        owner.cext_fields.each do |name|
          field = owner.fields.fetch(name)
          if field.type.is_a?(Types::Instance) && field.type.klass.cext
            emit_view(field.type.klass, field)
          else
            emit_field(owner, field, 'klass')
          end
        end
        emit_methods(owner, @direct ? 'klass' : 'mod')
        emit_initializer
        out.puts "static void #{Names.identifier(register)}(VALUE mod) {", *@registrations, '}'
      end

      private

      def emit_view(ns, field)
        raise ArgumentError, "ambiguous view for #{ns.name}" if @views.key?(ns)

        @views[ns] = field.name
        klass = "#{@prefix}_#{field.name}_class"
        @out.puts "static VALUE #{klass};"
        @registrations << %(  #{klass} = rb_define_class_under(mod, "#{ns.names.last}", rb_cObject);)
        @registrations << "  rb_global_variable(&#{klass});"
        @registrations << %(  rb_define_attr(#{klass}, "#{@ivar.delete_prefix('@')}", 1, 0);) unless @direct
        @publish << <<~C.gsub(/^/, '  ')
          {
            VALUE view = rb_obj_alloc(#{klass});
            #{%(rb_ivar_set(view, rb_intern("#{@ivar}"), storage);) unless @direct}
            rb_ivar_set(view, rb_intern("@owner"), self);
            rb_ivar_set(self, rb_intern("@#{field.name}"), rb_obj_freeze(view));
          }
        C
        if @direct
          @registrations << %(  rb_define_attr(klass, "#{field.name}", 1, 0);)
        else
          emit_owner_reader(field.name, field.name)
        end
        emit_methods(ns, klass)
        ns.cext_fields.each { emit_field(ns, ns.fields.fetch(it), klass) }
      end

      def emit_owner_reader(field, name, getter = nil)
        fn = "#{@prefix}_read_#{field}"
        value = getter ? "#{getter}(storage)" : %(rb_ivar_get(self, rb_intern("@#{field}")))
        @out.puts <<~C
          static VALUE #{fn}(VALUE self) {
            VALUE storage = rb_ivar_get(self, rb_intern("#{@ivar}"));
            if (NIL_P(storage)) return rb_call_super(0, NULL);
            return #{value};
          }
        C
        register_method('mod', name, fn, 0)
      end

      def emit_field(ns, field, klass)
        key = [ns.name, field.name]
        name = @rename.fetch(key, field.name)
        fn = "#{@prefix}_#{ns.c_prefix}_get_#{field.name}"
        root = ns == @owner
        ptr = root ? "#{@prefix}_ptr(self)" : "#{@prefix}_#{@views.fetch(ns)}_ptr(self)"
        member = "#{ptr}->#{field.name}"
        member = "&#{member}" if @embedded.embedded?(ns, field.name)
        if (reader = @readers[key])
          expr = "#{Names.identifier(reader)}(self, #{member})"
        else
          type = conversion_key(field.type)
          writer = @results[type]
          raise ArgumentError, "no result conversion for #{key} (#{type})" unless writer || type == 'bool'

          expr = writer ? "#{writer}(#{member})" : "#{member} ? Qtrue : Qfalse"
        end
        @out.puts "static VALUE #{fn}(VALUE self) { return #{expr}; }"
        register_method(klass, name, fn, 0)
        return unless root

        emit_owner_reader(field.name, name, fn) unless @direct
        @publish << %(  rb_ivar_set(self, rb_intern("@#{field.name}"), #{fn}(#{@direct ? 'self' : 'storage'}));)
      end

      def emit_methods(ns, klass)
        root = ns == @owner
        path = root ? '' : "->#{@views.fetch(ns)}"
        receiver = root && @direct ? 'self' : %(rb_ivar_get(self, rb_intern("#{@ivar}")))
        reader = "#{@prefix}_#{root ? 'owner' : @views.fetch(ns)}_ptr"
        @out.puts <<~C
          static #{ns.c_struct} *#{reader}(VALUE self) {
            #{ns.c_struct} *ptr = #{@prefix}_ptr(#{receiver})#{path};
            if (!ptr) rb_raise(rb_eRuntimeError, "missing native receiver");
            return ptr;
          }
        C
        @methods.fetch(ns, []).each do |decl|
          next if [@init, @reload].include?(decl)

          around = @around[decl.c_name]
          unless decl.instance? && (around || (!decl.fallible && !decl.throws))
            fail_at(decl, 'expected an instance method without a runtime context or an around adapter')
          end

          fn = "#{@prefix}_#{decl.c_name}"
          fail_at(decl, 'CRuby supports at most 15 fixed arguments') if decl.params.size > 15
          values = Array.new(decl.params.size) { "value#{it}" }
          args = ['VALUE self', *values.map { "VALUE #{it}" }]
          @out.puts "static VALUE #{fn}(#{args.join(', ')}) {"
          if root && !@direct
            argv = values.empty? ? 'NULL' : "(VALUE[]){#{values.join(', ')}}"
            @out.puts %(  if (NIL_P(rb_ivar_get(self, rb_intern("#{@ivar}")))) return rb_call_super(#{values.size}, #{argv});)
          end
          if around
            fail_at(decl, 'around needs a no-argument void method') unless values.empty? && decl.uses_self && decl.return_type == Types::VOID

            @out.puts "  return #{Names.identifier(around)}(self, #{reader}(self), #{decl.c_name});"
          else
            lines = Lines.new
            lines.indented { invoke(lines, decl, values, { reader:, self: true, arity: 0 }) }
            @out.puts lines.to_s
          end
          @out.puts '}'
          register_method(klass, decl.name, fn, values.size)
        end
      end

      def register_method(klass, name, fn, arity)
        @registrations << %(  rb_define_method(#{klass}, "#{name}", #{fn}, #{arity});)
      end
    end
  end
end
