# frozen_string_literal: true

require_relative 'ir'
require_relative 'types'

module Kikyo
  # The narrowings of the locals for `Checker`: what is known of a local of
  # `T?` (that it is not `nil`) or of a union (its classes) where a
  # condition or an arm of a case tells it, and the values and the fields of
  # the unions and of `T?` that it gives.
  module Narrowings
    # What is known of a local in a part of a method (`Checker#narrowed`):
    # that its `T?` is not `nil` (`present`), or that its union is of one of
    # the classes `records`, from `loops` (the depth of the loops where it
    # holds). An assignment of the local ends it (`killed`).
    Narrowing = Struct.new(:local, :present, :records, :loops, :killed)

    # A read of a field of a union narrowed to two classes or more: the arm
    # of the case is checked again for each class.
    class NeedsSplit < StandardError
      attr_reader :local

      def initialize(local)
        super('a field of a union narrowed to two classes')
        @local = local
      end
    end

    private

    # The value of a read of `local`, as it is known to be there: a `T?` that
    # is not `nil` as a `T`, a union of a class as `Narrowed`.
    def local_read(local, node)
      found = @narrowings.select { it.local.equal?(local) && !it.killed }
      ref = IR::LocalRef.new(local, node)
      ref = IR::Unwrap.new(ref, node) if local.type.is_a?(Types::Optional) && found.any? { it.present || it.records }
      records = found.rfind(&:records)&.records
      records ? IR::Narrowed.new(ref, records, node) : ref
    end

    # Runs the block with the narrowings `facts` (`[local, present,
    # records]`), at the depth `loops` of the loops.
    def narrowed(facts, loops = @loops)
      added = facts.map { |local, present, records| Narrowing.new(local, present, records, loops, false) }
      @narrowings.concat(added)
      yield
    ensure
      @narrowings.pop(added.size) if added
    end

    # What a condition (checked) tells of the locals where it is true:
    # `x.is_a?(C)`, `x` of a `T?` (or `!x.nil?`), and the facts of both sides
    # of `&&`.
    def facts_of(cond)
      case cond
      when IR::IsA then [[IR.root_local(cond.value), true, [cond.record]]].reject { it[0].nil? }
      when IR::Present then [[IR.root_local(cond.value), true, nil]].reject { it[0].nil? }
      when IR::Logic then cond.op == :and ? facts_of(cond.left) + facts_of(cond.right) : []
      when IR::Not then false_facts_of(cond.operand)
      else []
      end
    end

    # What a condition tells where it is false.
    def false_facts_of(cond)
      case cond
      when IR::Not then facts_of(cond.operand)
      when IR::Logic then cond.op == :or ? false_facts_of(cond.left) + false_facts_of(cond.right) : []
      else []
      end
    end

    # An assignment of `local` ends what is known of it; one in a loop of what
    # is known out of the loop would make it wrong for the next turn.
    def assigned(local, node)
      @narrowings.each do |narrowing|
        next unless narrowing.local.equal?(local) && !narrowing.killed
        raise error(node, "#{local.name} is assigned in a loop where it is narrowed from out of the loop") if narrowing.loops < @loops

        narrowing.killed = true
      end
    end

    # The state of the checks, to check a part again (`NeedsSplit`).
    def checkpoint = [@locals.size, @scopes.map(&:dup), @narrowings.map { [it, it.killed] }]

    def rewind(state)
      size, scopes, narrowings = state
      @locals.pop(@locals.size - size)
      @scopes.each_with_index { |scope, i| scope.replace(scopes[i]) }
      @narrowings.replace(narrowings.map(&:first))
      narrowings.each { |narrowing, killed| narrowing.killed = killed }
    end

    # The subject (its tag) and the arms of a case on the classes of a value of
    # a union (`when Str, StrBack`), each checked with the value narrowed to
    # its classes if it is a local. An arm of two classes or more that reads a
    # field of the value is checked again for each class, as an arm of its
    # own: the field is of a struct of the class.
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

    # A value of `T` (or of a type that `T` takes) as one of `T?`. An integer
    # that may be the largest of its type, `nil` in C, is checked not to be.
    def optional(ir, type, node)
      inner = type.inner
      value = coerce(ir, inner, node)
      check = inner.is_a?(Types::Int) && range_of(value).end >= inner.max
      IR::Some.new(value, type, check, node)
    end

    # The union of a value of `type`, of the union or of `T?` of it (`nil` for
    # another type).
    def union_of(type)
      type = type.inner if type.is_a?(Types::Optional)
      type.is_a?(Types::Union) ? type : nil
    end

    # The class of `node` (a constant) of the union.
    def class_of(node, union)
      names = constant_name(node) or raise error(node, "a class of #{union} is a constant")
      record = @program.lookup(names, @ns, :records)
      found = record && union.variants.find { it.name == record.name }
      raise error(node, "#{names.join('::')} is not a class of #{union}") unless found

      found
    end

    # The tag of the class `record` of the union.
    def tag_of(union, record, node) = IR::EnumLit.new(union.tag, union.symbol_of(record), node)

    # A field of a value of a union narrowed to its class.
    def variant_field(value, name, args, node)
      raise error(node, "#{name} of a value of #{value.type}: its class is told first (by case or is_a?)") unless value.is_a?(IR::Narrowed)
      raise NeedsSplit, IR.root_local(value) if value.records.size > 1

      record = value.records[0]
      raise error(node, "#{record} has no member #{name}") unless args.empty? && record.fields.include?(name)

      IR::Member.new(IR::Variant.new(value, record, node), name, node)
    end
  end
end
