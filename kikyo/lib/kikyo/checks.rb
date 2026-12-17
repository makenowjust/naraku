# frozen_string_literal: true

require_relative 'ir'

module Kikyo
  # Preconditions on typed operations. The C backend may assume a proven
  # precondition, assert it, abort or throw. Ruby instrumentation diagnoses
  # invalid input before Ruby can silently resize an array or return nil.
  module Checks
    RequiredValue = Data.define(:value)
    NonEmpty = Data.define(:array)
    Index = Data.define(:array, :index, :failure)
    SliceStart = Data.define(:array, :start, :failure)
    SliceBounds = Data.define(:array, :start, :length, :source, :failure)
    IntegerRange = Data.define(:value, :min, :max)
    Shift = Data.define(:count, :width, :result)

    def self.required_value?(type) = !type.is_a?(Types::Optional)
    def self.optional_read?(ir) = ir.which == :index && !required_value?(ir.type)
    def self.slice_failure(remove) = remove ? :abort : :assert

    def self.for(ir)
      case ir
      when IR::Lookup then RequiredValue.new(ir) if required_value?(ir.type)
      when IR::Element then element(ir)
      when IR::ElementTarget
        dispatch = ir.array.is_a?(IR::Variant) && ir.array.record.is_a?(Types::ArrayTarget)
        Index.new(ir.array, ir.index, dispatch ? :abort : :assume)
      when IR::GetByte then Index.new(ir.string, ir.index, :assume)
      when IR::ArrayMax, IR::Pop, IR::Drop then NonEmpty.new(ir.array)
      when IR::Slice then SliceStart.new(ir.array, ir.start, slice_failure(ir.remove?))
      when IR::ByteView then SliceBounds.new(ir.string, ir.start, ir.length, nil, :assert)
      when IR::SliceStore then SliceBounds.new(ir.array, ir.index, ir.length, ir.source, :abort)
      when IR::TupleStore then SliceBounds.new(ir.array, ir.index, ir.tuple.type.fields.size, nil, :assert)
      when IR::SwapSlices then SliceBounds.new(ir.array, [ir.first, ir.second].max, ir.length, nil, :abort)
      when IR::Arith, IR::Negate then IntegerRange.new(ir, ir.type.min, ir.type.max) if ir.overflow
      when IR::Convert then IntegerRange.new(ir, ir.type.min, ir.type.max) if ir.check
      when IR::Divisor then IntegerRange.new(ir, 1, ir.type.max)
      when IR::Some then IntegerRange.new(ir.value, ir.type.inner.min, ir.type.inner.max - 1) if ir.check
      when IR::BitsBit then IntegerRange.new(ir.index, 0, ir.type.width - 1)
      when IR::BitsOp then IntegerRange.new(ir.right, 0, ir.left.type.width) if ir.op == :>>
      when IR::Bitwise then Shift.new(ir.right, ir.type.max.bit_length, ir.op == :<< ? ir.type : nil) if ir.check
      end
    end

    def self.element(ir)
      return NonEmpty.new(ir.array) if %i[first last].include?(ir.which)
      return if ir.array.is_a?(IR::ConstRef) && ir.array.const.is_a?(Program::StaticTable) && ir.array.const.key
      return if optional_read?(ir)

      failure = { required: :throw, checked: :abort, index: :assume }.fetch(ir.which)
      Index.new(ir.array, ir.index, failure)
    end
  end
end
