# frozen_string_literal: true

module Kikyo
  class CRuby
    class Dynamic
      module Calls
        private

        def args(nodes)
          array = value('rb_ary_new()')
          nodes.each do |n|
            if n.is_a?(Prism::SplatNode)
              line "rb_ary_concat(#{array}, rb_Array(#{emit(n.expression)}));"
            else
              line "rb_ary_push(#{array}, #{emit(n)});"
            end
          end
          array
        end

        # Values computed from trusted build inputs only. Reconstruct fresh
        # Ruby data for each call, since callers may mutate arrays and hashes.
        def data(obj)
          bytes = Marshal.dump(obj)
          encoded = bytes.bytes.map { format('\\%03o', it) }.join
          value("rb_marshal_load(rb_str_new(\"#{encoded}\", #{bytes.bytesize}))")
        end

        def call(node)
          receiver = node.receiver ? emit(node.receiver) : 'self'
          nodes = node.arguments&.arguments || []
          if !node.receiver && @file_calls.key?(node.name)
            unsupported(node) unless nodes.size == 1 && nodes.first.is_a?(Prism::SourceFileNode)

            return data(@file_calls.fetch(node.name))
          end
          if !node.receiver && @lookups.key?(node.name)
            unsupported(node) unless nodes.size == 1

            return value("rb_hash_fetch(#{data(@lookups.fetch(node.name))}, #{emit(nodes.first)})")
          end
          unsupported(node) if !node.receiver && %i[eval class_eval module_eval instance_eval].include?(node.name)
          if !node.receiver && node.name == :module_function
            @module_function = true
            return 'Qnil'
          end
          if !node.receiver && node.name == :require_relative
            path = emit(nodes.fetch(0))
            dir = File.dirname(@file)
            path = value("rb_str_plus(#{string("#{dir}/")}, #{path})") unless dir == '.'
            return value("ky_load(#{path})")
          end
          return value('(NIL_P(rb_ary_entry(env, 3)) ? Qfalse : Qtrue)') if node.name == :block_given? && !node.receiver

          params = if nodes.any?(Prism::SplatNode)
                     ary = args(nodes)
                     "RARRAY_LENINT(#{ary}), RARRAY_CONST_PTR(#{ary})"
                   elsif nodes.empty?
                     '0, NULL'
                   else
                     values = nodes.map { emit(it) }
                     "#{values.size}, (const VALUE[]){#{values.join(', ')}}"
                   end
          base = "#{receiver}, #{id(node.name)}, #{params}"
          kw = nodes.last.is_a?(Prism::KeywordHashNode) ? 'RB_PASS_KEYWORDS' : 'RB_NO_KEYWORDS'
          case node.block
          when Prism::BlockNode
            value("rb_block_call_kw(#{base}, #{callback(node.block)}, env, #{kw})")
          when Prism::BlockArgumentNode
            proc = value("rb_funcall(#{emit(node.block.expression)}, #{id(:to_proc)}, 0)")
            value("rb_funcall_with_block(#{base}, #{proc})")
          else
            value("rb_funcallv_kw(#{base}, #{kw})")
          end
        end
      end
    end
  end
end
