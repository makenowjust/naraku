# frozen_string_literal: true

module Kikyo
  class Evaluator
    # nil denotes an unknown runtime value. Never remove evaluation of
    # the original guard, even when its boolean result is statically known.
    module Conditions
      module_function

      def known(ir)
        case ir
        when IR::BoolLit, IR::IntLit then ir.value
        when IR::ConstRef then ir.const.value if ir.const.is_a?(Program::Constant) && ir.type.is_a?(Types::Int)
        when IR::Not
          operand = known(ir.operand)
          !operand unless operand.nil?
        when IR::Compare
          left = known(ir.left)
          right = known(ir.right)
          left.public_send(ir.op, right) unless left.nil? || right.nil?
        when IR::Call then getter(ir)
        end
      end

      def getter(call)
        return call.callee.literal if call.callee.external

        return unless call.args.empty? && call.callee.node.is_a?(Prism::DefNode)

        body = call.callee.node.body
        return unless body.is_a?(Prism::StatementsNode) && body.body.one?

        expr = body.body.first
        case expr
        when Prism::IntegerNode then expr.value if call.type.is_a?(Types::Int) && call.type.range.cover?(expr.value)
        when Prism::TrueNode then true if call.type == Types::BOOL
        when Prism::FalseNode then false if call.type == Types::BOOL
        end
      end
    end
  end
end
