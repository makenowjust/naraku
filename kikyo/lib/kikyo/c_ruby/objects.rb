# frozen_string_literal: true

module Kikyo
  class CRuby
    # Single-owner handles. Allocate the Ruby owner before calling C so an
    # exception while allocating the object cannot leak the returned pointer.
    module Objects
      def objects
        @objects ||= @mapping.headers.structs.keys.sort.filter_map do |type|
          tags = @mapping.headers.annotations(type)
          next unless tags['free']

          ObjectType.new(type, @mapping.object(type).name, tags['free'].first, tags['size']&.first)
        end
      end

      ObjectType = Data.define(:type, :name, :release, :size) do
        def klass = name.split('::').last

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

        def register(out, prefix, mod, allocatable:)
          out.puts %(  #{prefix}_class = rb_define_class_under(#{mod}, "#{klass}", rb_cObject);)
          if allocatable
            out.puts "  rb_define_alloc_func(#{prefix}_class, #{prefix}_alloc);"
          else
            out.puts "  rb_undef_alloc_func(#{prefix}_class);"
          end
        end
      end

      def release_wrapper(out, fn, prefix, wrapper)
        param = fn.params.first.name
        out.puts <<~C
          static VALUE #{wrapper}(VALUE self, VALUE #{param}) {
            #{fn.params.first.type.name}** slot = #{prefix}_slot(#{param});
            #{fn.name}(#{prefix}_get(#{param}));
            *slot = NULL;
            return Qnil;
          }
        C
        1
      end
    end
  end
end
