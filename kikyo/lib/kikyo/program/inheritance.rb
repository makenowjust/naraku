# frozen_string_literal: true

module Kikyo
  class Program
    module Inheritance
      private

      def superclass_kind(file, ns, node)
        name = node.superclass.slice
        return :exception if name == 'StandardError'

        parent = lookup_namespace(name.split('::'), ns.parent || @top)
        return :exception if parent.is_a?(Namespace) && parent.exception?
        raise Error.at(file.path, node, "unknown superclass #{name}") unless parent.is_a?(Namespace) && parent.class? && !parent.skipped
        raise Error.at(file.path, node, "cyclic inheritance of #{ns.name}") if parent.subclass_of?(ns)
        raise Error.at(file.path, node, "conflicting superclass of #{ns.name}") if ns.superclass && ns.superclass != parent

        ns.file ||= file
        ns.superclass = parent
        :class
      end

      # A selected subclass may be the first receiver with a signature for
      # a Ruby method. Keep constant lookup and super at its defining class.
      def read_inherited_signatures
        @signature_store.unmatched_instances.each do |class_name, name|
          ns = @namespaces[class_name]
          owner = ns&.superclass
          while owner && !owner.methods.key?(name)
            if (body = @untyped_methods[[owner, name]])
              file, node, state = body
              signature = @signature_store.signature(file, ns, node)
              read_method(ns, signature, state, owner:)
              break
            end
            owner = owner.superclass
          end
        end
      end

      def inherit_members
        done = {}
        visit = lambda do |ns|
          next if done[ns] || !ns.class? || !ns.superclass

          visit.call(ns.superclass)
          done[ns] = true
          # A field declared nil occupies no storage on this receiver.
          ns.nil_fields.merge(ns.superclass.nil_fields.reject { ns.fields.key?(it) })
          ns.superclass.fields.each do |name, field|
            raise Error.new(ns.file.path, field.line, "incompatible inherited field #{ns.name}#@#{name}") if ns.nil_fields.include?(name)

            other = ns.fields[name]
            # Inherited bodies are checked again against the concrete layout.
            next if other && field.type.is_a?(Types::Optional) && other.type == field.type.inner

            raise Error.new(ns.file.path, other.line, "incompatible inherited field #{ns.name}#@#{name}") if other && other.type != field.type

            ns.fields[name] ||= field
          end
          ns.superclass.methods.each do |name, method|
            next unless method.is_a?(MethodDecl) && method.instance?

            ns.methods[name] ||= method.specialize(ns)
          end
        end
        each_namespace(&visit)
      end
    end
  end
end
