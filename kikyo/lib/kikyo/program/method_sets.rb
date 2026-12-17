# frozen_string_literal: true

module Kikyo
  class Program
    module MethodSets
      private

      def bind_methods
        project.method_sets.each do |name, targets|
          *owner, key = name.split('::')
          ns = @namespaces.fetch(owner.join('::')) { raise ArgumentError, "unknown owner for #{name}" }
          raise ArgumentError, "duplicate type #{name}" if ns.aliases.key?(key.to_sym)
          raise ArgumentError, "empty method set #{name}" if targets.empty?

          variants = targets.map do |target|
            next target if target.is_a?(Types::ArrayTarget)

            klass, operation, singleton = target
            receiver = @namespaces.fetch(klass) { raise ArgumentError, "unknown receiver #{klass} for #{name}" }
            Types::MethodTarget.new(receiver, operation, singleton)
          end
          install_method_set(ns, key.to_sym, variants)
        end

        @method_bindings.each { bind_target(*it) }
        @method_sets.each do |(ns, key), targets|
          decl = ns.aliases.fetch(key)
          raise Error.new(decl.file.path, decl.line, "empty method set #{key}") if targets.empty?

          install_method_set(ns, key, array_readers(decl) + targets.uniq)
        end
      end

      def install_method_set(ns, key, variants)
        name = "#{ns.name}::#{key}"
        tags = variants.map { Names.identifier(Names.snake(it.short_name)) }
        raise ArgumentError, "ambiguous target tags for #{name}" unless tags.uniq.size == tags.size

        stem = "#{ns.c_prefix}_#{Names.identifier(key.to_s)}"
        ns.aliases[key] = tagged_union(variants, ns.file, ns.node&.location&.start_line, name, stem, [])
      end

      def array_readers(decl)
        type = decl.rbs.type
        members = type.is_a?(RBS::Types::Union) ? type.types : [type]
        arrays = members.reject { it.is_a?(RBS::Types::ClassInstance) && it.name.to_s == 'Method' && it.args.empty? }
        unless members.size == arrays.size + 1 && arrays.all? { it.is_a?(RBS::Types::ClassInstance) && it.name.to_s == 'Array' && it.args.one? }
          raise Error.new(decl.file.path, decl.line, 'method_set requires Method optionally joined with Array types')
        end

        arrays.map { Types::ArrayTarget.new(resolve_type(it, decl.namespace, decl.file, decl.line), 0, false) }
      end

      def bind_target(ns, name, file, line, target)
        type = RBS::Parser.parse_type(name, require_eof: true)
        decl = lookup(type.name, ns, :aliases) if type.is_a?(RBS::Types::Alias) && type.args.empty?
        raise Error.new(file.path, line, "unknown method set #{name}") unless decl.is_a?(TypeAlias) && decl.directives.key?('method_set')

        targets = @method_sets.fetch([decl.namespace, decl.rbs.name.name])
        unless target.is_a?(Types::MethodTarget)
          array = resolve_type(target, ns, file, line)
          raise Error.new(file.path, line, 'method SET []= requires an array') unless array.is_a?(Types::Array)

          return targets << Types::ArrayTarget.new(array, 0, true)
        end

        targets << target
        return if target.singleton

        each_namespace do |child|
          owner = child
          owner = owner.superclass while owner && !owner.methods.key?(target.operation)
          targets << target.with(klass: child) if owner == ns && child != ns
        end
      rescue RBS::ParsingError
        raise Error.new(file.path, line, "invalid method set #{name}")
      end
    end
  end
end
