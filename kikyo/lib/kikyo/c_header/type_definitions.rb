# frozen_string_literal: true

require_relative '../c_code'

module Kikyo
  class CHeader
    module TypeDefinitions
      include CCode

      CapPointer = Data.define(:elem)

      private

      # Each type is after the types it refers to.
      def all_types
        return @all_types if @all_types

        found = []
        visit = lambda do |type|
          type = Types.storage(type)
          return if found.include?(type) || !type.is_a?(Data)

          case type
          when Types::ArrayTarget then next visit.call(type.array)
          when Types::Sequence, Types::Tuple, Types::Record then type.types.each { visit.call(it) }
          when Types::Array, Types::Set then visit.call(type.elem)
          when Types::CompareByIdentity then type.dependencies.each { visit.call(it) }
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
          ns.constants.each_value { visit.call(it.type) if it.is_a?(Program::ExternalConstant) || it.is_a?(Program::StaticTable) }
          ns.records.each_value { visit.call(it) }
          ns.aliases.each_value do |decl|
            next visit.call(decl) unless decl.is_a?(Program::TypeAlias)

            type = RBS::Types::Alias.new(name: decl.rbs.name, args: [], location: nil)
            visit.call(@program.resolve_type(type, ns, decl.file, decl.line))
          end
          ns.fields.each_value { visit.call(it.type) }
        end
        (@program.external_methods + @functions.map(&:decl)).each do |method|
          method.params.each { visit.call(it[1]) }
          visit.call(method.return_type)
        end
        @requirements.local_types.each { visit.call(it) }
        @all_types = found
      end

      # Arrays of instance pointers can use forward declarations of the classes.
      def types(out)
        # C has no empty struct.
        declared = all_types.reject { it == @program.project.bindings.range || (it.is_a?(Types::Record) && (it.extern || it.fields.empty?)) }
        declared.group_by { c_type(it) }.each do |c, same|
          raise Error.new(@path, 1, "#{same.join(' and ')} are #{c} in C: rename one") if same.size > 1
        end
        classes = ordered_classes
        forward = forward_declarations(classes) | @program.each_namespace.select(&:external)
        @functions.each do |function|
          decl = function.decl
          forward |= [decl.namespace] if decl.instance? && decl.uses_self && decl.namespace.fields.empty?
        end
        # Composite types store instance pointers even when nested. Declare
        # those classes first and keep all_types' dependency order.
        with_instances, others = declared.partition do |type|
          instances = referenced_classes(type)
          forward |= instances
          !instances.empty?
        end
        others.each { type(out, it) }
        forward.each { |ns| out.line("typedef struct #{ns.c_struct} #{ns.c_struct};") }
        with_instances.each { type(out, it) }
        (forward - classes).reject(&:external).each { |ns| struct(out, ns.c_struct, [[:unused, Types::INTS.fetch(:u8), []]], tagged: true) }
        classes.each do |ns|
          out.line
          out.doc(ns.doc)
          fields = ns.fields.values.map { [it.name, @embedded.embedded?(ns, it.name) ? c_type(it.type) : it.type, it.doc] }
          struct(out, ns.c_struct, fields, tagged: forward.include?(ns))
        end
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

      def referenced_classes(type)
        case type
        when Types::Instance, Types::MethodTarget then [type.klass]
        when Types::Tuple, Types::Record then type.types.flat_map { referenced_classes(it) }
        when Types::Array, Types::Set then referenced_classes(type.elem)
        when Types::CompareByIdentity then type.dependencies.flat_map { referenced_classes(it) }
        when Types::Map then referenced_classes(type.key) | referenced_classes(type.value)
        when Types::Union then type.variants.flat_map { referenced_classes(it) }
        when Types::Optional then referenced_classes(type.inner)
        else []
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
        when Types::Sequence
          struct(out, c_type(type), type.fields.zip(type.types).map { |name, t| [name, t, []] })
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
        when Types::CompareByIdentity
          fields = [[:keys, CapPointer.new(c_value(type.key)), []], [:items, CapPointer.new(c_value(type.elem)), []],
                    [:len, Types::USIZE, []], [:cap, Types::USIZE, []]]
          struct(out, c_type(type), fields)
        when Types::Array
          out.doc(["An array of `#{c_value(type.elem)}` in an arena of the #{ctx}."])
          struct(out, c_type(type), [[:items, CapPointer.new(c_value(type.elem)), []], [:len, Types::USIZE, []], [:cap, Types::USIZE, []]])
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

      # The type of a field is a type of Kikyo, a `CapPointer`, or the text of a
      # type of C.
      def struct(out, name, fields, tagged: false)
        out.line(tagged ? "struct #{name} {" : 'typedef struct {')
        out.indented do
          fields.each do |field, type, doc|
            out.comment(doc)
            case type
            when CapPointer then out.line("#{type.elem}* #{field}#{runtime.counted_by(:cap)};")
            when String then out.line("#{type} #{field};")
            else out.line("#{c_value(type)} #{field};")
            end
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
               [[:entries, CapPointer.new(entry_c(type)), []], [:len, Types::USIZE, []], [:cap, Types::USIZE, []], [:slots, runtime.function(:slots_t), []]])
      end
    end
  end
end
