# frozen_string_literal: true

module Kikyo
  class CRuby
    # Single-owner handles. Allocate the Ruby owner before calling C so an
    # exception while allocating the object cannot leak the returned pointer.
    module Objects
      def objects
        @objects ||= @mapping.headers.structs.keys.sort.filter_map do |type|
          tags = @mapping.headers.annotations(type)
          if tags['init']
            init = tags['init'].first
            retained = retained_arguments(init)
            StateType.new(type, @mapping.object(type).name, tags['destroy']&.first, init, retained)
          elsif tags['free']
            ObjectType.new(type, @mapping.object(type).name, tags['free'].first, tags['size']&.first)
          end
        end
      end

      def retained_arguments(init)
        names = @mapping.headers.annotations(init).fetch('retain', [])
        names.to_h do |name|
          param = @mapping.headers.function(init).params.find { it.name == name }
          [name, @retained_inputs[param.type.name]]
        end
      end

      module Registration
        def klass = name.split('::').last

        def register(out, prefix, mod, allocatable:)
          out.puts %(  #{prefix}_class = rb_define_class_under(#{mod}, "#{klass}", rb_cObject);)
          if allocate?(allocatable)
            out.puts "  rb_define_alloc_func(#{prefix}_class, #{prefix}_alloc);"
          else
            out.puts "  rb_undef_alloc_func(#{prefix}_class);"
          end
        end
      end

      ObjectType = Data.define(:type, :name, :release, :size) do
        include Registration

        def allocate?(allocatable) = allocatable

        def declarations(out, prefix)
          out.puts "VALUE #{prefix}_new_owner(void);"
          out.puts "#{type}** #{prefix}_slot(VALUE obj);"
          out.puts "#{type}* #{prefix}_get(VALUE obj);", ''
        end

        def definition(out, prefix)
          out.puts <<~C
            static VALUE #{prefix}_class;

            static void #{prefix}_free(void* ptr) {
              #{type}** slot = (#{type}**)ptr;
              if (*slot != NULL) {
                #{release}(*slot);
              }
              xfree(slot);
            }

          C
          if size
            out.puts <<~C
              static size_t #{prefix}_size(const void* ptr) {
                #{type}* const* slot = (#{type}* const*)ptr;
                return sizeof(*slot) + (*slot != NULL ? #{size}(*slot) : 0);
              }

            C
          end
          out.puts <<~C
            static const rb_data_type_t #{prefix}_type = {
              .wrap_struct_name = "#{name}",
              .function = {.dmark = NULL, .dfree = #{prefix}_free, .dsize = #{size ? "#{prefix}_size" : 'NULL'}},
              .flags = RUBY_TYPED_FREE_IMMEDIATELY,
            };

            static VALUE #{prefix}_alloc(VALUE klass) {
              #{type}** slot;
              VALUE obj = TypedData_Make_Struct(klass, #{type}*, &#{prefix}_type, slot);
              *slot = NULL;
              return obj;
            }

            VALUE #{prefix}_new_owner(void) {
              return #{prefix}_alloc(#{prefix}_class);
            }

            #{type}** #{prefix}_slot(VALUE obj) {
              return (#{type}**)rb_check_typeddata(obj, &#{prefix}_type);
            }

            #{type}* #{prefix}_get(VALUE obj) {
              #{type}* ptr = *#{prefix}_slot(obj);
              if (ptr == NULL) {
                rb_raise(rb_eArgError, "uninitialized or freed #{klass}");
              }
              return ptr;
            }

          C
        end
      end

      # Caller-allocated structs stay at a stable address throughout initialization.
      StateType = Data.define(:type, :name, :release, :initializer, :retained) do
        include Registration

        def allocate?(_allocatable) = initializer == '!zero'

        def declarations(out, prefix)
          retained.each do |key, input|
            out.puts "#{accessor(prefix, key, input)};"
          end
          out.puts "#{type}* #{prefix}_get(VALUE obj);", ''
        end

        def definition(out, prefix)
          out.puts <<~C
            static VALUE #{prefix}_class;

            typedef struct {
              #{type} state;
          C
          retained.each { |key, input| out.puts "  #{input ? input.storage : 'VALUE'} retained_#{key};" }
          out.puts '  bool destroyed;' if release
          out.puts "} #{prefix}_data_t;", ''
          mark = marker(out, prefix)
          free = release ? "#{prefix}_free" : 'RUBY_DEFAULT_FREE'
          functions = "{.dmark = #{mark}, .dfree = #{free}, .dsize = #{prefix}_size},"
          separator = "  .function = #{functions}".length > CCode::COLUMNS ? "\n    " : ' '
          destructor(out, prefix) if release
          out.puts <<~C
            static size_t #{prefix}_size(const void* ptr) {
              return sizeof(#{prefix}_data_t);
            }

            static const rb_data_type_t #{prefix}_type = {
              .wrap_struct_name = "#{name}",
              .function =#{separator}#{functions}
              .flags = RUBY_TYPED_FREE_IMMEDIATELY,
            };

            static VALUE #{prefix}_alloc(VALUE klass) {
              #{prefix}_data_t* data;
              VALUE obj = TypedData_Make_Struct(klass, #{prefix}_data_t, &#{prefix}_type, data);
          C
          out.puts '  data->destroyed = true;' if release && initializer != '!zero'
          out.puts <<~C
              return obj;
            }

            static #{prefix}_data_t* #{prefix}_data(VALUE obj) {
              return rb_check_typeddata(obj, &#{prefix}_type);
            }

            #{type}* #{prefix}_get(VALUE obj) {
              #{prefix}_data_t* data = #{prefix}_data(obj);
          C
          out.puts '  if (data->destroyed) {', %(    rb_raise(rb_eArgError, "destroyed #{klass}");), '  }' if release
          out.puts '  return &data->state;', '}', ''
          retained.each do |key, input|
            out.puts "#{accessor(prefix, key, input)} {", "  return #{'&' if input}#{prefix}_data(obj)->retained_#{key};", '}', ''
          end
        end

        private

        def accessor(prefix, key, input)
          "#{input ? "#{input.storage}*" : 'VALUE'} #{prefix}_retained_#{key}(VALUE obj)"
        end

        def marker(out, prefix)
          marked = retained.select { |_, input| !input || input.mark }
          return 'NULL' if marked.empty?

          out.puts "static void #{prefix}_mark(void* ptr) {", "  #{prefix}_data_t* data = ptr;"
          marked.each do |key, input|
            out.puts input ? "  #{input.mark}(&data->retained_#{key});" : "  rb_gc_mark(data->retained_#{key});"
          end
          out.puts '}', ''
          "#{prefix}_mark"
        end

        def destructor(out, prefix)
          out.puts <<~C
            static void #{prefix}_destroy(#{prefix}_data_t* data, void (*destroy)(#{type}*)) {
              if (!data->destroyed) {
                destroy(&data->state);
                data->destroyed = true;
              }
            }

            static void #{prefix}_free(void* ptr) {
              #{prefix}_destroy(ptr, #{release});
              xfree(ptr);
            }

          C
        end
      end

      # Bind T** outputs to Ruby owners before borrowing any input pointers.
      # T* outputs are converted by the ordinary value converters.
      def owned_outputs(fn, tags)
        owned = tags.fetch('owned')
        inputs, outputs = fn.params.partition { !it.name.start_with?('out_') }
        raise CApi::Unsupported, 'owned outputs must be trailing arguments' unless fn.params == inputs + outputs

        signature = CApi::Signature.of(fn.with(params: inputs), @mapping)
        raise CApi::Unsupported, 'expected an error or void return' unless %i[void error].include?(signature.returned.kind)

        body = []
        cleanup = []
        borrow = []
        args = signature.inputs.each_with_index.flat_map { |input, i| convert_input(body, borrow, cleanup, input, i, tags) }
        names = signature.inputs.map { it.params.first.name }
        raise CApi::Unsupported, "missing parent handle #{tags['keep'].last}" if tags['keep'] && !names.include?(tags['keep'].last)

        outputs.each do |param|
          key = param.name
          type = param.type
          if owned.include?(key)
            prefix = @owners.fetch(type.name)
            body << "VALUE #{key} = #{prefix}_new_owner();"
            body << %(rb_ivar_set(#{key}, rb_intern("kikyo_parent"), #{tags['keep'].last});) if tags['keep']&.first == key
            body << "#{type.name}** #{key}_slot = #{prefix}_slot(#{key});"
            args << "#{key}_slot"
          else
            raise CApi::Unsupported, "expected a writable output #{key}" unless !type.const && type.pointers == 1

            body << "#{type.name} #{key} = {0};"
            args << "&#{key}"
          end
        end
        body.concat(borrow)
        call = invocation(fn.name, args)
        lines = CCode::Lines.new
        lines.indented { lines.statement(signature.error? ? "#{fn.return_type.name} err = " : '', call, ';') }
        body.concat(lines.lines.map { it.delete_prefix('  ') })
        body.concat(cleanup)
        if signature.error?
          detail = outputs.find { @helpers[:error_details]&.key?(it.type.name) }
          body << if detail
                    "#{@helpers[:error_details].fetch(detail.type.name)}(err, &#{detail.name});"
                  else
                    "#{@helpers.fetch(:check_error)}(err);"
                  end
        end
        values = outputs.map do |param|
          key = param.name
          next "*#{key}_slot ? #{key} : Qnil" if owned.include?(key)

          result(body, param.type.target, key)
        end
        if values.one?
          body << "return #{values.first};"
        else
          body << "VALUE values = rb_ary_new_capa(#{values.size});"
          values.each { body << "rb_ary_push(values, #{it});" }
          body << 'return rb_obj_freeze(values);'
        end
        [names, body]
      end

      def release_wrapper(out, fn, prefix, wrapper)
        param = fn.params.first.name || 'obj'
        type = fn.params.first.type.name
        out.puts "static VALUE #{wrapper}(VALUE self, VALUE #{param}) {"
        if @mapping.headers.annotations(type)['destroy']
          out.puts "  #{prefix}_destroy(#{prefix}_data(#{param}), #{fn.name});"
        else
          out.puts "  #{type}** slot = #{prefix}_slot(#{param});", "  #{fn.name}(#{prefix}_get(#{param}));", '  *slot = NULL;'
        end
        out.puts '  return Qnil;', '}'
        1
      end
    end
  end
end
