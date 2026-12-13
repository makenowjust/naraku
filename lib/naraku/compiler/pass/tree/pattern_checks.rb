# frozen_string_literal: true

module Naraku
  class Compiler
    # The errors of a pattern that the encoding of a program does not change,
    # checked in the encoding of the pattern before any program is compiled,
    # and the warnings of the classes in that encoding.
    class PatternChecks # :nodoc:
      # @rbs!
      #   %a{kikyo:fields: warning offset length}
      #   type warning = [C::warning_t, usize, usize]

      # @rbs @nodes: Array[Internal::flat_node_t]
      # @rbs @exprs: Array[Internal::flat_class_expr_t]
      # @rbs @groups: Array[usize]
      # @rbs @names: Names
      # @rbs @char_sets: CharSets

      #: (Array[Internal::flat_node_t] nodes, Array[Internal::flat_class_expr_t] exprs, Array[usize] groups, Names names,
      #   CharSets sets) -> void
      def initialize(nodes, exprs, groups, names, sets)
        @nodes = nodes
        @exprs = exprs
        @groups = groups
        @names = names
        @char_sets = sets
      end

      # The error of the recursion at the same position, `recursion`, is raised
      # after the check of `\K` in the lookarounds, and the errors of the names
      # after it.
      #
      #: (usize? recursion) -> void
      def check(recursion)
        check_keeps
        check_recursion(recursion)
        check_names
      end

      # In the order of the pattern: the duplicates of `CharSets#duplicates`
      # and the complements of `CharSets#complements_of_strings`, which take
      # the characters only; a nested class that is both is a duplicate first.
      #
      #: () -> Array[warning]
      def warnings
        warnings = [] #: Array[warning]
        @nodes.each_with_index do |node, i|
          next unless node[:type] == C::NODE_TYPE_CHAR_CLASS

          found = @char_sets.duplicates(i)
          complements = @char_sets.complements_of_strings(i)
          d = 0 #: usize
          c = 0 #: usize
          while d < found.size || c < complements.size
            if c == complements.size || (d < found.size && found[d] <= complements[c])
              expr = @exprs[found[d]]
              warnings << [C::WARN_DUPLICATE_RANGE_IN_CHAR_CLASS, expr[:span_offset], expr[:span_length]]
              d += 1
            else
              expr = @exprs[complements[c]]
              warnings << [C::WARN_NEGATED_CLASS_IGNORES_STRINGS, expr[:span_offset], expr[:span_length]]
              c += 1
            end
          end
        end
        warnings
      end

      private

      #: (u32 num) -> usize
      def call_target(num) = num.zero? ? 0 : @groups[num]

      # `\K` in a lookaround, or in a group that a call in it reaches, is an
      # error, so that a match does not begin after its end or before the search.
      #
      #: () -> void
      def check_keeps
        lookaround_end = 0 #: usize
        @nodes.each_with_index do |node, i|
          if i < lookaround_end
            raise PatternError.new(C::ERR_KEEP_IN_LOOKAROUND, node[:span_offset], node[:span_length]) if reaches_keep?(node)
          elsif node[:type] == C::NODE_TYPE_ASSERTION && lookaround?(node[:assertion_type])
            lookaround_end = node[:subtree_end]
          end
        end
      end

      #: (Internal::flat_node_t node) -> bool
      def reaches_keep?(node)
        return true if node[:type] == C::NODE_TYPE_KEEP

        node[:type] == C::NODE_TYPE_CALL && FlatNodes.keep_reachable?(@nodes, @groups, call_target(node[:capture_num]))
      end

      #: (C::assertion_type_t type) -> bool
      def lookaround?(type)
        case type
        when C::ASSERTION_TYPE_POSITIVE_LOOKAHEAD, C::ASSERTION_TYPE_NEGATIVE_LOOKAHEAD, C::ASSERTION_TYPE_POSITIVE_LOOKBEHIND,
             C::ASSERTION_TYPE_NEGATIVE_LOOKBEHIND
          true
        else false
        end
      end

      #: (usize? call) -> void
      def check_recursion(call)
        return if call.nil?

        node = @nodes[call]
        raise PatternError.new(C::ERR_RECURSION_AT_SAME_POSITION, node[:span_offset], node[:span_length])
      end

      # In the order of the pattern, so that the first error is given.
      #
      #: () -> void
      def check_names
        @nodes.each_with_index do |node, i|
          case node[:type]
          when C::NODE_TYPE_CHAR_PROP
            expr = @exprs[node[:expr]]
            @names.prop(expr[:name], expr[:name_offset], expr[:name_length], node[:charset_mode], node[:flags].anybits?(Internal::FLAT_NODE_FLAG_CLASS_SETS),
                        node[:flags].anybits?(Internal::FLAT_NODE_FLAG_STRING_ESCAPES))
          when C::NODE_TYPE_CHAR_NAME
            expr = @exprs[node[:expr]]
            @names.char_name(expr[:name], expr[:name_offset], expr[:name_length], node[:charset_mode], node[:flags].anybits?(Internal::FLAT_NODE_FLAG_STRING_ESCAPES))
          when C::NODE_TYPE_CHAR_CLASS then @char_sets.check_names(i, node[:flags].anybits?(Internal::FLAT_NODE_FLAG_CLASS_SETS))
          end
        end
      end
    end
  end
end
