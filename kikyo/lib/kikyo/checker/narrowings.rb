# frozen_string_literal: true

module Kikyo
  class Checker
    module Narrowings
      # `loops` is the depth of the loops where it holds; an assignment of the local ends it (`killed`).
      Narrowing = Struct.new(:local, :present, :records, :loops, :killed)

      # The arm of the case is checked again for each class.
      class NeedsSplit < StandardError
        attr_reader :local

        def initialize(local)
          super('a field of a union narrowed to two classes')
          @local = local
        end
      end

      private

      def local_read(local, node)
        found = @narrowings.select { it.local.equal?(local) && !it.killed }
        ref = IR::LocalRef.new(local, node)
        ref = IR::Unwrap.new(ref, node) if local.type.is_a?(Types::Optional) && found.any? { it.present || it.records }
        records = found.rfind(&:records)&.records
        records ? IR::Narrowed.new(ref, records, node) : ref
      end

      def narrowed(facts, loops = @loops)
        added = facts.map { |local, present, records| Narrowing.new(local, present, records, loops, false) }
        @narrowings.concat(added)
        yield
      ensure
        @narrowings.pop(added.size) if added
      end

      def facts_of(cond)
        case cond
        when IR::IsA then [[IR.root_local(cond.value), true, [cond.record]]].reject { it[0].nil? }
        when IR::Present then [[IR.root_local(cond.value), true, nil]].reject { it[0].nil? }
        when IR::Logic then cond.op == :and ? facts_of(cond.left) + facts_of(cond.right) : []
        when IR::Not then false_facts_of(cond.operand)
        else []
        end
      end

      def false_facts_of(cond)
        case cond
        when IR::Not then facts_of(cond.operand)
        when IR::Logic then cond.op == :or ? false_facts_of(cond.left) + false_facts_of(cond.right) : []
        else []
        end
      end

      # An assignment in a loop would make what is known from out of the loop wrong for the next turn.
      def assigned(local, node)
        @narrowings.each do |narrowing|
          next unless narrowing.local.equal?(local) && !narrowing.killed
          raise error(node, "#{local.name} is assigned in a loop where it is narrowed from out of the loop") if narrowing.loops < @loops

          narrowing.killed = true
        end
      end

      def checkpoint = [@locals.size, @scopes.map(&:dup), @narrowings.map { [it, it.killed] }]

      def rewind(state)
        size, scopes, narrowings = state
        @locals.pop(@locals.size - size)
        @scopes.each_with_index { |scope, i| scope.replace(scopes[i]) }
        @narrowings.replace(narrowings.map(&:first))
        narrowings.each { |narrowing, killed| narrowing.killed = killed }
      end

      # An arm of two classes or more that reads a field is checked again for each class, as the field is of the
      # struct of the class.
      def class_arms(node, subject)
        union = union_of(subject.type)
        local = IR.root_local(subject)
        seen = []
        arms = []
        node.conditions.each do |when_node|
          raise error(when_node, 'a case of the subset has when') unless when_node.is_a?(Prism::WhenNode)

          records = when_node.conditions.map { class_of(it, union) }
          records.each do |record|
            raise error(when_node, "#{record} is in two arms") if seen.include?(record.name)

            seen << record.name
          end
          state = checkpoint
          begin
            body = narrowed(local ? [[local, true, records]] : []) { yield when_node.statements }
            arms << [records.map { tag_of(union, it, when_node) }, body]
          rescue NeedsSplit => e
            raise unless records.size > 1 && e.local.equal?(local)

            rewind(state)
            records.each do |record|
              body = narrowed([[local, true, [record]]]) { yield when_node.statements }
              arms << [[tag_of(union, record, when_node)], body]
            end
          end
        end
        [IR::Tag.new(subject, node.predicate), arms]
      end

      # A `usize` that may be the largest, `nil` in C, is checked not to be.
      def optional(ir, type, node)
        inner = type.inner
        value = coerce(ir, inner, node)
        check = type.sentinel? && range_of(value).end >= inner.max
        IR::Some.new(value, type, check, node)
      end

      def union_of(type)
        type = type.inner if type.is_a?(Types::Optional)
        type.is_a?(Types::Union) ? type : nil
      end

      def class_of(node, union)
        names = constant_name(node) or raise error(node, "a class of #{union} is a constant")
        if union.variants.first.is_a?(Types::Instance)
          klass = @program.lookup_namespace(names, @method.owner)
          matches = union.variants.select { it.klass.subclass_of?(klass) }
          return matches.first if matches.one?

          raise error(node, "expected a single concrete class of #{union}: #{names.join('::')}")
        end
        record = @program.lookup(names, @ns, :records)
        found = record && union.variants.find { it.name == record.name }
        raise error(node, "#{names.join('::')} is not a class of #{union}") unless found

        found
      end

      def tag_of(union, record, node) = IR::EnumLit.new(union.tag, union.symbol_of(record), node)

      def variant_field(value, name, args, node)
        raise error(node, "#{name} of a value of #{value.type}: its class is told first (by case or is_a?)") unless value.is_a?(IR::Narrowed)
        raise NeedsSplit, IR.root_local(value) if value.records.size > 1

        record = value.records[0]
        raise error(node, "#{record} has no member #{name}") unless args.empty? && record.fields.include?(name)

        IR::Member.new(IR::Variant.new(value, record, node), name, node)
      end
    end
  end
end
