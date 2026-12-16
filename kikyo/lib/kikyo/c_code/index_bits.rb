# frozen_string_literal: true

module Kikyo
  module CCode
    # Recognize tables where each input bit toggles at most one result bit.
    # Removing the lowest set bit gives a previously checked row, so the
    # recurrence verifies the expression for the entire domain in linear time.
    module IndexBits
      def self.expression(values)
        size = values.size
        return unless size.positive? && size <= (1 << 32) && size.nobits?(size - 1)
        return unless values.all? { it.is_a?(Integer) && it.between?(0, 0xffff_ffff) }

        base = values.first
        masks = Hash.new(0)
        (size.bit_length - 1).times do |bit|
          change = values[1 << bit] ^ base
          next if change.zero?
          return nil unless change.nobits?(change - 1)

          masks[change.bit_length - 1 - bit] |= 1 << bit
        end
        size.times do |i|
          return nil unless values[i] == (values[i & (i - 1)] ^ values[i & -i] ^ base)
        end

        terms = masks.map do |shift, mask|
          bits = "((uint32_t)i & #{mask}U)"
          if shift.zero?
            bits
          else
            "(#{bits} #{shift.positive? ? '<<' : '>>'} #{shift.abs})"
          end
        end
        terms.unshift("#{base}U") if terms.empty? || base.positive?
        terms.join(' ^ ')
      end
    end
  end
end
