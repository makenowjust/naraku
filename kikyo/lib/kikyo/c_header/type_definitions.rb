# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CHeader
    module TypeDefinitions
      include CCode

      private

      # Each type is after the types it refers to.
      def all_types
        return @all_types if @all_types

        found = []
        visit = lambda do |type|
          type = Types.storage(type)
          return if found.include?(type) || !type.is_a?(Data)

          case type
          when Types::Tuple, Types::Record then type.types.each { visit.call(it) }
          when Types::Array, Types::Set then visit.call(type.elem)
          when Types::Map then [type.key, type.value].each { visit.call(it) }
          when Types::Union then [type.tag, *type.variants].each { visit.call(it) }
          when Types::Optional
            visit.call(type.inner)
            return unless type.boxed?
          when Types::Enum then nil
          when Types::Bits then return if type.int
          else return
          end
          found << type
        end
        @program.each_namespace do |ns|
          ns.constants.each_value { visit.call(it.type) if it.is_a?(Program::ExternalConstant) }
          ns.records.each_value { visit.call(it) }
          ns.aliases.each_value do |decl|
            type = RBS::Types::Alias.new(name: decl.rbs.name, args: [], location: nil)
            visit.call(@program.resolve_type(type, ns, decl.file, decl.line))
          end
          ns.fields.each_value { visit.call(it.type) }
        end
        @functions.map(&:decl).each do |method|
          method.params.each { visit.call(it[1]) }
          visit.call(method.return_type)
        end
        @functions.each do |function|
          function.locals.each { visit.call(it.type) }
          c_api_types(function).each { visit.call(it) }
        end
        @all_types = found
      end

      # Arrays of instance pointers can use forward declarations of the classes.
      def types(out)
        # C has no empty struct.
        declared = all_types.reject { it == @program.project.bindings.range || (it.is_a?(Types::Record) && (it.extern || it.fields.empty?)) }
        declared.group_by { c_type(it) }.each do |c, same|
          raise Error.new(@path, 1, "#{same.join(' and ')} are #{c} in C: rename one") if same.size > 1
        end
        with_instances, others = declared.partition { instance_in?(it) }
        others.each { type(out, it) }
        classes = ordered_classes
        refs, with_instances = with_instances.partition { it.is_a?(Types::Union) && it.instances? }
        element = ->(array) { array.elem.is_a?(Types::Optional) ? array.elem.inner : array.elem }
        arrays, with_instances = with_instances.partition do |type|
          type.is_a?(Types::Array) && (element.call(type).is_a?(Types::Instance) || refs.include?(type.elem))
        end
        forward = forward_declarations(classes) | arrays.map(&element).grep(Types::Instance).map(&:klass)
        forward |= refs.flat_map { it.variants.map(&:klass) }
        forward.each { |ns| out.line("typedef struct #{ns.c_struct} #{ns.c_struct};") }
        refs.each { type(out, it) }
        arrays.each { type(out, it) }
        (forward - classes).each { |ns| struct(out, ns.c_struct, [[:unused, Types::INTS.fetch(:u8), []]], tagged: true) }
        classes.each do |ns|
          ns.fields.each_value do |field|
            next unless with_instances.include?(Types.storage(field.type))

            raise Error.new(@path, 1, "@#{field.name} of #{ns.name} is a #{field.type}, which has an instance in it")
          end
          out.line
          out.doc(ns.doc)
          fields = ns.fields.values.map { [it.name, @embedded.embedded?(ns, it.name) ? c_type(it.type) : it.type, it.doc] }
          struct(out, ns.c_struct, fields, tagged: forward.include?(ns))
        end
        with_instances.each { type(out, it) }
      end

      # Embedded values need a complete definition. Pointers may refer to
      # the class itself or to a class defined later in another source file.
      def ordered_classes
        classes = []
        seen = {}
        visit = lambda do |ns|
          next if seen[ns] || !ns.class? || ns.skipped || ns.fields.empty?

          seen[ns] = true
          ns.fields.each_value do |field|
            visit.call(field.type.klass) if field.type.is_a?(Types::Instance) && @embedded.embedded?(ns, field.name)
          end
          classes << ns
        end
        @program.each_namespace(&visit)
        classes
      end

      def forward_declarations(classes)
        positions = classes.each_with_index.to_h
        forward = []
        classes.each_with_index do |ns, index|
          ns.fields.each_value do |field|
            type = field.type
            type = type.inner if type.is_a?(Types::Optional)
            next unless type.is_a?(Types::Instance)

            forward << type.klass if positions.fetch(type.klass, index) >= index
          end
        end
        forward.uniq
      end

      def instance_in?(type)
        type = Types.storage(type)
        case type
        when Types::Instance then true
        when Types::Tuple, Types::Record then type.types.any? { instance_in?(it) }
        when Types::Array, Types::Set then instance_in?(type.elem)
        when Types::Map then instance_in?(type.key) || instance_in?(type.value)
        when Types::Union then type.variants.any? { instance_in?(it) }
        when Types::Optional then instance_in?(type.inner)
        else false
        end
      end

      def type(out, type)
        return if type.is_a?(Types::Enum) && type.extern

        out.line
        case type
        when Types::Enum
          out.doc(type.doc)
          out.line('typedef enum {')
          out.indented { type.symbols.each { out.line("#{type.constant(it)},") } }
          out.line("} #{c_type(type)};")
        when Types::Tuple
          out.doc(type.doc)
          struct(out, c_type(type), type.fields.zip(type.types).map { |f, t| [f, t, []] })
        when Types::Record
          out.doc(type.doc)
          struct(out, c_type(type), type.fields.zip(type.types, type.docs))
        when Types::Union then union_type(out, type)
        when Types::Bits then Bits.new(@project, type).write(out)
        when Types::Optional
          out.doc(["`#{c_value(type.inner)}` or none (`nil` of Ruby): its value if `present`."])
          struct(out, c_type(type), [[:present, Types::BOOL, []], [:value, type.inner, []]])
        when Types::Array
          out.doc(["An array of `#{c_value(type.elem)}` in an arena of the #{ctx}."])
          struct(out, c_type(type), [[:items, :pointer, []], [:len, Types::USIZE, []], [:cap, Types::USIZE, []]], type.elem)
        when Types::Map, Types::Set then table_types(out, type)
        end
      end

      def union_type(out, type)
        out.doc(type.doc)
        out.line('typedef struct {')
        out.indented do
          out.line("#{type.tag.c} tag;")
          variants = type.variants.reject { it.is_a?(Types::Record) && it.fields.empty? }
          unless variants.empty?
            out.line('union {')
            out.indented { variants.each { out.line("#{c_value(it)} #{type.member_of(it)};") } }
            out.line('} as;')
          end
        end
        out.line("} #{c_type(type)};")
      end

      # The type of a field is a type of Kikyo, `:pointer` to an array of `elem`,
      # or the text of a type of C.
      def struct(out, name, fields, elem = nil, tagged: false)
        out.line(tagged ? "struct #{name} {" : 'typedef struct {')
        out.indented do
          fields.each do |field, type, doc|
            out.comment(doc)
            c =
              case type
              when :pointer then "#{c_value(elem)}*"
              when String then type
              else c_value(type)
              end
            out.line("#{c} #{field};")
          end
        end
        out.line(tagged ? '};' : "} #{name};")
      end

      def table_types(out, type)
        if type.is_a?(Types::Map)
          out.doc(wrap("An entry of `#{c_type(type)}`."))
          struct(out, entry_c(type), [[:key, type.key, []], [:value, type.value, []]])
          out.line
          what = "A Hash of Ruby from `#{c_value(type.key)}` to `#{c_value(type.value)}`"
        else
          what = "A Set of Ruby of `#{c_value(type.elem)}`"
        end
        out.doc(wrap("#{what}, in an arena of the #{ctx}: its entries in the order of insertion, and their hash table."))
        struct(out, c_type(type),
               [[:entries, "#{entry_c(type)}*", []], [:len, Types::USIZE, []], [:cap, Types::USIZE, []], [:slots, runtime.function(:slots_t), []]])
      end
    end
  end
end
