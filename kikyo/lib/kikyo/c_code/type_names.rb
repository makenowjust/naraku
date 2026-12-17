# frozen_string_literal: true

require_relative '../types'

module Kikyo
  module CCode
    # Composite types depend on the output prefix. Shared primitive types never do.
    module TypeNames
      def c_stem(type)
        case type
        when Types::Simple then "#{@project.prefix}_#{type.name}"
        when Types::Int then type.stem || "#{@project.prefix}_#{type.name}"
        when Types::Lookup
          return "#{c_stem(type.key)}_to_#{short_stem(type.elem)}_identity_hash" if type.is_a?(Types::Lookup::Identity)

          width = type.index_type == Types::INTS.fetch(:u8) ? '_u8' : ''
          "#{c_stem(type.elem)}#{width}_indexed_array"
        when Types::ArrayTarget then c_stem(type.array)
        when Types::Array then "#{c_stem(type.elem)}_array"
        when Types::Str then c_stem(Types.storage(type))
        when Types::Optional then "#{c_stem(type.inner)}_optional"
        when Types::Map then "#{c_stem(type.key)}_to_#{short_stem(type.value)}_map"
        when Types::Set then "#{c_stem(type.elem)}_set"
        when Types::Instance, Types::MethodTarget then type.klass.c_prefix
        else type.stem
        end
      end

      def short_stem(type) = c_stem(type).delete_prefix("#{@project.prefix}_")

      def c_type(type)
        case type
        when Types::Optional
          if type.inner == Types::BOOL then 'uint8_t'
          elsif type.boxed? then "#{c_stem(type)}_t"
          elsif type.widened? then type.inner.signed? ? 'int64_t' : 'uint64_t'
          else c_value(type.inner)
          end
        when *Types::POINTERS then "#{c_stem(type)}_t"
        else type.c
        end
      end

      def c_value(type) = Types.reference?(type) ? "#{c_type(type)}*" : c_type(type)
      def entry_c(type) = type.is_a?(Types::Map) ? "#{c_stem(type)}_entry_t" : c_value(type.elem)

      def c_zero(type)
        case type
        when Types::Int then '0'
        when Types::Simple then type == Types::BOOL ? 'false' : '0'
        when Types::Enum then type.constant(type.symbols.first)
        when Types::Lookup, Types::Array, Types::Map, Types::Set, Types::Instance, Types::Opaque, Types::Str then 'NULL'
        when Types::Optional then c_nil(type)
        else "(#{c_type(type)}){0}"
        end
      end

      def c_nil(type)
        inner = type.inner
        case inner
        when Types::BOOL then '2'
        when Types::Int then Types::BOUNDS.fetch(c_type(type))[1]
        when Types::Enum then "(#{c_type(inner)})#{inner.none}"
        when Types::Bits
          words = ::Array.new(inner.words) { it == inner.width / 64 ? "UINT64_C(1) << #{inner.width % 64}" : '0' }
          "(#{c_type(inner)}){{#{words.join(', ')}}}"
        when Types::Union then "(#{c_type(inner)}){.tag = #{inner.tag.constant(:none)}}"
        when Types::Opaque, *Types::POINTERS then 'NULL'
        else "(#{c_type(type)}){.present = false}"
        end
      end
    end
  end
end
