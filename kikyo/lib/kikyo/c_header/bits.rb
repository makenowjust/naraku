# frozen_string_literal: true

require_relative '../c_code'
require_relative '../types'

module Kikyo
  class CHeader
    # Writes a set of bits of a fixed width in the header. The bits above the
    # width are 0: no operation sets them.
    class Bits
      include CCode

      BINARY = {
        or: ['The bits of `left` or of `right` (`left | right`).', '|'],
        and: ['The bits of `left` and of `right` (`left & right`).', '&'],
        xor: ['The bits of one of `left` and `right` (`left ^ right`).', '^'],
      }.freeze

      TESTS = {
        equal: ['Whether `left` and `right` have the same bits (`left == right`).', 'left.words[i] != right.words[i]', false],
        all_bits: ['Whether `left` has all the bits of `right` (`left.allbits?(right)`).',
                   '(left.words[i] & right.words[i]) != right.words[i]', false],
        any_bits: ['Whether `left` has a bit of `right` (`left.anybits?(right)`).', '(left.words[i] & right.words[i]) != 0', true],
        none_bits: ['Whether `left` has no bit of `right` (`left.nobits?(right)`).', '(left.words[i] & right.words[i]) != 0',
                    false],
      }.freeze

      def initialize(project, type)
        @project = project
        @type = type
        @c = c_type(type)
        @words = type.words
      end

      def write(out)
        out.doc(@type.doc + ['', "A set of #{@type.width} bits: the bit `i` is the bit `i % 64` of `words[i / 64]`."])
        out.line('typedef struct {')
        out.indented { out.line("uint64_t words[#{@words}];") }
        out.line("} #{@c};")
        bit(out)
        bit_test(out)
        BINARY.each { |name, (doc, op)| binary(out, name, doc, op) }
        shift_right(out)
        TESTS.each { |name, (doc, cond, found)| test(out, name, doc, [text("#{@c} left"), text("#{@c} right")], cond, found) }
        test(out, :zero_bits, 'Whether `bits` has no bit (`bits.zero?`).', [text("#{@c} bits")], 'bits.words[i] != 0', false)
        count(out)
        bit_length(out)
      end

      private

      def head(out, type, name, doc, params)
        out.line
        out.doc([doc])
        out.function_head("static inline #{type}", Call.new(bits_fn(@type, name), params), ' {')
      end

      def bit(out)
        head(out, @c, :bit, 'The set of the bit `index` (`1 << index`).', [text('size_t index')])
        out.indented do
          out.line("#{runtime.assertion}(index < #{@type.width});")
          out.line("#{@c} bits = {{0}};")
          out.line('bits.words[index / 64] = (uint64_t)1 << (index % 64);')
          out.line('return bits;')
        end
        out.line('}')
      end

      def bit_test(out)
        head(out, 'bool', :has_bit, 'Whether `bits` has the bit `index` (`bits.anybits?(1 << index)`).',
             [text("#{@c} bits"), text('size_t index')])
        out.indented do
          out.line("#{runtime.assertion}(index < #{@type.width});")
          out.line('return ((bits.words[index / 64] >> (index % 64)) & 1) != 0;')
        end
        out.line('}')
      end

      def binary(out, name, doc, op)
        head(out, @c, name, doc, [text("#{@c} left"), text("#{@c} right")])
        out.indented do
          loop_words(out) { out.line("left.words[i] #{op}= right.words[i];") }
          out.line('return left;')
        end
        out.line('}')
      end

      def shift_right(out)
        doc = 'The bits of `bits` moved down by `count` bits (`bits >> count`).'
        head(out, @c, :shift_right, doc, [text("#{@c} bits"), text('size_t count')])
        out.indented do
          out.line("#{runtime.assertion}(count <= #{@type.width});")
          out.line("#{@c} result = {{0}};")
          out.line('size_t words = count / 64;')
          out.line('size_t shift = count % 64;')
          out.line("for (size_t i = 0; i + words < #{@words}; i++) {")
          out.indented do
            out.line('result.words[i] = bits.words[i + words] >> shift;')
            out.line("if (shift > 0 && i + words + 1 < #{@words}) {")
            out.indented { out.line('result.words[i] |= bits.words[i + words + 1] << (64 - shift);') }
            out.line('}')
          end
          out.line('}')
          out.line('return result;')
        end
        out.line('}')
      end

      def count(out)
        head(out, 'size_t', :count, "The number of the bits of `bits` (`bits.to_s(2).count('1')`).", [text("#{@c} bits")])
        out.indented do
          out.line('size_t count = 0;')
          loop_words(out) do
            out.line('for (uint64_t word = bits.words[i]; word != 0; word &= word - 1) {')
            out.indented { out.line('count++;') }
            out.line('}')
          end
          out.line('return count;')
        end
        out.line('}')
      end

      def bit_length(out)
        head(out, 'size_t', :bit_length, 'The bits of `bits` but its leading zeros (`bits.bit_length`).', [text("#{@c} bits")])
        out.indented do
          out.line("for (size_t i = #{@words}; i > 0; i--) {")
          out.indented do
            out.line('uint64_t word = bits.words[i - 1];')
            out.line('if (word != 0) {')
            out.indented do
              out.line('size_t length = 64 * (i - 1) + 1;')
              out.line('for (unsigned shift = 32; shift > 0; shift /= 2) {')
              out.indented do
                out.line('if ((word >> shift) != 0) {')
                out.indented do
                  out.line('word >>= shift;')
                  out.line('length += shift;')
                end
                out.line('}')
              end
              out.line('}')
              out.line('return length;')
            end
            out.line('}')
          end
          out.line('}')
          out.line('return 0;')
        end
        out.line('}')
      end

      # A test that stops at the first word where `cond` holds, with `found`.
      def test(out, name, doc, params, cond, found)
        head(out, 'bool', name, doc, params)
        out.indented do
          loop_words(out) do
            out.line("if (#{cond}) {")
            out.indented { out.line("return #{found};") }
            out.line('}')
          end
          out.line("return #{!found};")
        end
        out.line('}')
      end

      def loop_words(out, &)
        out.line("for (size_t i = 0; i < #{@words}; i++) {")
        out.indented(&)
        out.line('}')
      end
    end
  end
end
