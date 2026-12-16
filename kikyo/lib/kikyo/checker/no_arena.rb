# frozen_string_literal: true

module Kikyo
  class Checker
    # A method of `@kikyo no_arena` takes no arena in C: nothing in it allocates,
    # clears or calls a method or a function that does. It takes the compiler if
    # it may raise.
    module NoArena
      private

      def no_arena_methods(functions)
        functions.each do |function|
          method = function.decl
          next unless method.no_arena && method.fallible

          name = (method.body_of || method).name
          IR.walk(function.body) do |ir|
            what = takes_arena(ir) or next

            raise Error.at(method.file.path, ir.node, "#{name} is @kikyo no_arena, but `#{source(ir)}` #{what}")
          end
          raise Error.at(method.file.path, method.node, "#{name} is @kikyo no_arena, but takes an arena")
        end
      end

      def takes_arena(ir)
        case ir
        when IR::NewArray, IR::FilledArray, IR::ArrayLiteral, IR::MapArray, IR::BlockArray, IR::Concat, IR::SortedCopy,
             IR::Uniq, IR::Flatten, IR::Slice
          'makes an array in an arena'
        when IR::DupArray then 'copies an array into an arena'
        when IR::Freeze then 'makes a frozen array in an arena'
        when IR::ArrayMutation then 'grows an array in an arena' if ir.grows?
        when IR::ArrayCache, IR::Push, IR::PushValue then 'grows an array in an arena'
        when IR::Append then 'grows a String in an arena'
        when IR::SortInPlace then 'sorts an array with room in an arena'
        when IR::NewMap then "makes a #{ir.type.is_a?(Types::Set) ? 'Set' : 'Hash'} in an arena"
        when IR::MapCache, IR::MapPut then 'grows a Hash in an arena'
        when IR::SetAdd, IR::SetMerge then 'grows a Set in an arena'
        when IR::NewInstance then "makes an instance of #{ir.type.klass.name} in an arena"
        when IR::CArrayField then 'reads an array of the C API into an arena' unless ir.view?
        when IR::Clear then 'puts the items of a collection back into its arena'
        when IR::ArenaBoundary then 'crosses an arena boundary'
        when IR::CCall then "puts the results of #{ir.function.name} in an arena" if ir.function.outputs.any?(&:allocates?)
        when IR::Call then "calls #{ir.callee.name}, which takes an arena" if ir.callee.fallible
        end
      end

      def source(ir)
        head, *rest = ir.node.slice.lines
        "#{head.strip}#{' ...' unless rest.empty?}"
      end
    end
  end
end
