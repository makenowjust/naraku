# frozen_string_literal: true

require_relative 'error'
require_relative 'ir'
require_relative 'types'

module Kikyo
  class Escapes
    # The checks of the `clear`s of the translated functions (`IR::Clear`),
    # from their analyses (`Escapes`): a `clear` puts back the items of its
    # object, so nothing else may have the object when it is cleared, which
    # would still read it (in C, the object is empty after it, as in Ruby; a
    # `clear` that frees nothing would let the writer think it does). An
    # error otherwise. The object is
    #
    # - of a local: one of the classes of the local at the `clear`, none of
    #   which escapes (the result, the parameters and `self` do not reach
    #   it), is a part of another class, or is a class of another local at
    #   the `clear`;
    # - of an instance variable `@x` of `self`: its class is the part `x` of
    #   `self` and of no other class, is no class of the parameters or the
    #   result, and of no local at the `clear`; in the summary of each
    #   instance method of its class, the class of `@x` is reached once (from
    #   `self`, not from another port or another part); and no function reads
    #   or writes the attribute `x` of an instance (`InstanceField`,
    #   `InstanceFieldTarget`).
    #
    # Neither is a constant (a static array of C). The objects that the items
    # of the object of a local have (the elements of an Array, the keys and
    # the values of a Hash, or the fields of the tuples and the Structs that
    # they are) are put back with them if their classes are as that of the
    # object: a part of the class of the items alone, of no local and not
    # escaping (`Escapes#clear_contents`). Those of an instance variable are
    # not: a caller of the method may have them in a local.
    class Clears
      # The types (of their storage) of the objects that the `clear`s of
      # `functions` may empty: those cleared, and the Arrays, the Strings, the
      # Hashes and the Sets that their items may have (in tuples and Structs,
      # or `nil`).
      def self.types(functions)
        found = []
        add = lambda do |type|
          type = type.inner if type.is_a?(Types::Optional)
          case type
          when Types::Tuple, Types::Record then type.types.each { add.call(it) }
          when Types::Array, Types::Str, Types::Map, Types::Set
            type = Types.storage(type)
            next if found.include?(type)

            found << type
            type.is_a?(Types::Map) ? [type.key, type.value].each { add.call(it) } : add.call(type.elem)
          end
        end
        functions.each { |function| IR.walk(function.body) { add.call(it.target.type) if it.is_a?(IR::Clear) } }
        found
      end

      def initialize(functions, analyses)
        @functions = functions
        @analyses = analyses
      end

      def check
        @analyses.each_value do |analysis|
          analysis.clears.group_by { it[0] }.each do |ir, records|
            check_clear(analysis, ir, records)
          end
        end
      end

      private

      def check_clear(analysis, clear, records)
        @analysis = analysis
        @clear = clear
        target = clear.target
        local = target.is_a?(IR::LocalRef) ? target.local : nil
        records.each do |_, nodes, env|
          nodes.map(&:find).uniq.each do |node|
            fail_clear('it may be a constant') if node.constant
            local ? check_local(node) : check_field(node, target.field.name)
            other = env.find { |l, ns| !l.equal?(local) && ns.any? { it.find.equal?(node) } }
            fail_clear("the local #{other[0].name} may have it too") if other
          end
        end
        check_class(target.field.name) unless local
        contents = local ? records.map { |_, nodes, env| contents_of(nodes, target.type, env) }.uniq : [[]]
        analysis.put_contents(clear, contents.size == 1 ? contents[0] : [])
      end

      def check_local(node)
        fail_clear("it may be reachable after #{method} returns") if node.escapes
        fail_clear('another object may have it') unless @analysis.owners[node].empty?
      end

      def check_field(node, name)
        fail_clear('another object may have it') unless sole_owner?(node, @analysis.self_node, name)
        fail_clear("it may be a parameter or the result of #{method}") if @analysis.port_nodes.any? { it.equal?(node) }
      end

      # The class-wide checks of `@name`: no method of the class reaches it
      # from elsewhere than `self`, and no function reads or writes it out of
      # the methods of the class.
      def check_class(name)
        klass = @analysis.function.decl.namespace
        @functions.each do |function|
          decl = function.decl
          if decl.instance? && decl.namespace.equal?(klass)
            summary = @analyses.fetch(decl).summary
            index = summary.parts[summary.self_port][name] if summary.self_port
            fail_clear("#{decl} may give it out") if index && references(summary, index) != 1
          end
          IR.walk(function.body) do |ir|
            next unless ir.is_a?(IR::InstanceField) || ir.is_a?(IR::InstanceFieldTarget)
            next unless ir.field.name == name && ir.instance.type.klass.equal?(klass)

            fail_clear("#{decl} #{ir.is_a?(IR::InstanceField) ? 'reads' : 'writes'} it of an instance")
          end
        end
      end

      # The number of the ports and the parts of `summary` that are the class
      # `index`.
      def references(summary, index)
        parts = summary.parts.sum { |keys| keys.count { |_, part| part == index } }
        parts + summary.params.count(index) + summary.result.count(index) + (summary.self_port == index ? 1 : 0)
      end

      # The `Content`s of the objects of the classes `nodes` (of `type`, an
      # Array, a Hash or a Set) that a `clear` puts back with their items.
      def contents_of(nodes, type, env)
        nodes = nodes.map(&:find).uniq
        return [] unless nodes.size == 1

        node = nodes[0]
        keys = type.is_a?(Types::Map) ? [[:keys, type.key], [:values, type.value]] : [[:items, type.elem]]
        keys.flat_map do |key, elem|
          part = node.parts[key]&.find
          next [] unless part && Types.arena?(elem) && only_part?(part, node, key, env)

          case elem
          when Types::Tuple, Types::Record
            elem.fields.zip(elem.types).filter_map do |field, inner|
              object = part.parts[field]&.find
              next unless object && object?(inner) && only_part?(object, part, field, env)

              Escapes::Content.new(key, field, inner, contents_of([object], storage(inner), env))
            end
          else
            next [] unless object?(elem)

            [Escapes::Content.new(key, nil, elem, contents_of([part], storage(elem), env))]
          end
        end
      end

      # Whether the class `node` is the part `key` of the class `owner` and
      # of nothing else: not escaping, of no local, and no constant.
      def only_part?(node, owner, key, env)
        return false if !sole_owner?(node, owner, key) || node.escapes || node.constant

        env.none? { |_, ns| ns.any? { it.find.equal?(node) } }
      end

      # Whether the class `node` is the part `key` of the class `owner`, and
      # of no other class.
      def sole_owner?(node, owner, key)
        owners = @analysis.owners[node]
        owners.size == 1 && owners[0][0].equal?(owner) && owners[0][1] == key
      end

      # Whether a value of `type` is an object that `clear` empties: an
      # Array, a String, a Hash or a Set (or one of them or `nil`).
      def object?(type)
        type = type.inner if type.is_a?(Types::Optional)
        [Types::Array, Types::Str, Types::Map, Types::Set].any? { type.is_a?(it) }
      end

      def storage(type)
        type = type.inner if type.is_a?(Types::Optional)
        Types.storage(type)
      end

      def method = @analysis.function.decl.to_s

      def fail_clear(message)
        target = @clear.target
        what = target.is_a?(IR::LocalRef) ? "the object of #{target.local.name}" : "@#{target.field.name}"
        raise Error.at(@analysis.function.decl.file.path, @clear.node, "#{what} is cleared, but #{message}")
      end
    end
  end
end
