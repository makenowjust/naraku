# frozen_string_literal: true

module Kikyo
  class Program
    module TypeResolution
      def resolve_type(type, ns, file, line, variables: [])
        case type
        when RBS::Types::Bases::Bool then Types::BOOL
        when RBS::Types::Bases::Void then Types::VOID
        when RBS::Types::Variable
          raise Error.new(file.path, line, "a type out of the subset: #{type}") unless variables.include?(type.name)

          Types::Variable.new(type.name)
        when RBS::Types::Optional
          inner = resolve_type(type.type, ns, file, line, variables:)
          raise Error.new(file.path, line, "a type out of the subset: #{type} (nil of #{inner})") unless Types.optional_of?(inner)

          Types::Optional.new(inner)
        when RBS::Types::Alias then resolve_alias(type.name, ns, file, line)
        when RBS::Types::ClassInstance then resolve_class(type, ns, file, line, variables)
        else raise Error.new(file.path, line, "a type out of the subset: #{type}")
        end
      end

      def lookup(type_name, ns, table)
        *path, name = type_name.is_a?(::Array) ? type_name : [*type_name.namespace.path.map(&:to_s), type_name.name]
        key = table == :aliases ? name.to_sym : name.to_s
        starts = type_name.is_a?(RBS::TypeName) && type_name.namespace.absolute? ? [@top] : ns.nesting
        starts.each do |start|
          found = path.reduce(start) { |n, part| n&.children&.[](part) }
          value = found&.public_send(table)&.[](key)
          return value if value
        end
        nil
      end

      def lookup_namespace(names, ns)
        [*ns.nesting, @top].each do |start|
          found = names.reduce(start) { |n, part| n&.children&.[](part) }
          return found if found
        end
        nil
      end

      private

      def bind_methods
        project.method_sets.each do |name, targets|
          *owner, key = name.split('::')
          ns = @namespaces.fetch(owner.join('::')) { raise ArgumentError, "unknown owner for #{name}" }
          raise ArgumentError, "duplicate type #{name}" if ns.aliases.key?(key.to_sym)

          targets = inferred_targets(targets) if targets.is_a?(Project::MethodSources)
          raise ArgumentError, "empty method set #{name}" if targets.empty?

          variants = targets.map do |target|
            next target if target.is_a?(Types::ArrayTarget)

            klass, operation, singleton = target
            receiver = @namespaces.fetch(klass) { raise ArgumentError, "unknown receiver #{klass} for #{name}" }
            Types::MethodTarget.new(receiver, operation, singleton)
          end
          tags = variants.map { Names.identifier(Names.snake(it.short_name)) }
          raise ArgumentError, "ambiguous target tags for #{name}" unless tags.uniq.size == tags.size

          stem = "#{ns.c_prefix}_#{Names.identifier(key)}"
          ns.aliases[key.to_sym] = tagged_union(variants, ns.file, ns.node&.location&.start_line, name, stem, [])
        end
      end

      def resolve_class(type, ns, file, line, variables, directives: {})
        if type.name.to_s == 'Enumerator::ArithmeticSequence' && type.args.empty?
          stem = "#{project.prefix}_arithmetic_sequence"
          return Types::Sequence.new(stem, "#{stem}_t")
        end
        args = type.args.map { resolve_type(it, ns, file, line, variables:) }
        case [type.name.to_s, args.size]
        in ['Array', 1]
          array = Types::Array.new(args.first)
          return Types::Bounded.new(array) if directives.key?('bounded')

          index = directives['indexed']
          return Types::Lookup.new(array, Types::INTS.fetch(index.to_sym)) if index

          array
        in ['Float', 0] then Types::FLOAT
        in ['String', 0] then Types::STRING
        in ['Hash', 2]
          map = Types::Map.new(*args)
          if directives.key?('compare_by_identity')
            raise Error.new(file.path, line, "identity keys must be references: #{map.key}") unless Types.reference?(map.key)

            return Types::Lookup.new(map, nil)
          end
          @hashed << [map, file, line]
          map
        in ['Set', 1] then Types::Set.new(args[0]).tap { @hashed << [it, file, line] }
        in [_, 0]
          names = [*type.name.namespace.path.map(&:to_s), type.name.name.to_s]
          klass = lookup_namespace(names, ns)
          raise Error.new(file.path, line, "#{type} is Ruby only (@kikyo skip)") if klass.is_a?(Namespace) && klass.skipped

          lookup(type.name, ns, :records) || (instance_type(klass, file, line) if klass&.class?) or
            raise Error.new(file.path, line, "unknown type: #{type}")
        else raise Error.new(file.path, line, "unknown type: #{type}")
        end
      end

      # An RBS parameter of a superclass admits any translated subclass.
      # A constructor expression still has its exact instance type.
      def instance_type(klass, file, line)
        @instance_types ||= {}
        @instance_types[klass] ||= begin
          subclasses = @namespaces.values.select { it.class? && !it.skipped && it.superclass&.subclass_of?(klass) }
          if subclasses.empty?
            Types::Instance.new(klass)
          else
            variants = [klass, *subclasses].map { Types::Instance.new(it) }
            tagged_union(variants, file, line, klass.name, "#{klass.c_prefix}_ref", [])
          end
        end
      end

      def resolve_alias(type_name, ns, file, line)
        return Types::INTS.fetch(type_name.name) if type_name.namespace.empty? && Types::INTS.key?(type_name.name)

        begin
          decl = lookup(type_name, ns, :aliases)
        rescue CApi::Unsupported => e
          raise Error.new(file.path, line, e.message)
        end
        raise Error.new(file.path, line, "unknown type: #{type_name}") unless decl
        return decl unless decl.is_a?(TypeAlias)

        @alias_types[decl] ||= alias_type(decl)
      end

      def alias_type(decl)
        ns, file, rbs, line, directives, doc = decl.deconstruct
        type = rbs.type
        name = "#{ns.name}::#{rbs.name.name}"
        c_base = "#{ns.c_prefix}_#{rbs.name.name}"
        case type
        when RBS::Types::Union, RBS::Types::Literal
          members = type.is_a?(RBS::Types::Union) ? type.types : [type]
          return union_type(type, ns, file, line, name, c_base, doc) if members.all?(RBS::Types::ClassInstance)

          symbols = members.map do |member|
            unless member.is_a?(RBS::Types::Literal) && member.literal.is_a?(Symbol)
              raise Error.new(file.path, line, "a union of the subset is of symbols (an enum): #{type}")
            end

            member.literal
          end
          c_enum = directives['c_enum']
          return c_enum_type(c_enum, file, line, name, c_base, symbols, doc) if c_enum

          Types::Enum.new(name:, c: "#{c_base}_t", stem: c_base, prefix: c_base.upcase, symbols:, doc:)
        when RBS::Types::ClassInstance
          width = directives['bits'] or return resolve_class(type, ns, file, line, [], directives:)
          raise Error.new(file.path, line, "a set of bits is an Integer (#{name})") unless type.name.to_s == 'Integer' && type.args.empty?
          raise Error.new(file.path, line, "the bits of #{name} are a positive number: @kikyo bits: N") unless width.match?(/\A[1-9]\d*\z/)

          Types::Bits.new(name:, c: "#{c_base}_t", stem: c_base, width: Integer(width), doc:)
        when RBS::Types::Tuple
          fields = directives['fields']&.split
          raise Error.new(file.path, line, "a tuple needs the names of its fields: @kikyo fields: NAME... (#{name})") unless fields&.size == type.types.size

          types = type.types.map { resolve_type(it, ns, file, line) }
          Types::Tuple.new(name:, c: "#{c_base}_t", stem: c_base, fields: fields.map(&:to_sym), types:, doc:)
        else resolve_type(type, ns, file, line)
        end
      end

      def union_type(type, ns, file, line, name, c_base, doc)
        variants = type.types.map { resolve_type(it, ns, file, line) }
        if variants.all? { it.is_a?(Types::Instance) || (it.is_a?(Types::Union) && it.instances?) }
          variants = variants.flat_map { it.is_a?(Types::Union) ? it.variants : [it] }.uniq
        elsif (other = variants.find { !it.is_a?(Types::Record) || !it.data })
          raise Error.new(file.path, line, "a union needs only Data classes or only translated classes, not #{other}")
        end
        tagged_union(variants, file, line, name, c_base, doc)
      end

      def tagged_union(variants, file, line, name, c_base, doc)
        symbols = variants.map { Names.snake(it.short_name).to_sym }
        raise Error.new(file.path, line, "the classes of the union #{name} have the same names") unless symbols.uniq.size == symbols.size
        raise Error.new(file.path, line, "a class of the union #{name} is named None (the tag of nil)") if symbols.include?(:none)

        tag_doc = ["The classes of the values of `#{c_base}_t` (`:none` for `nil`)."]
        tag = Types::Enum.new(name: "#{name} tag", c: "#{c_base}_tag_t", stem: "#{c_base}_tag", prefix: c_base.upcase,
                              symbols: [:none, *symbols], doc: tag_doc)
        Types::Union.new(name:, c: "#{c_base}_t", stem: c_base, variants:, tag:, doc:)
      end
    end
  end
end
