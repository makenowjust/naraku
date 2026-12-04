# frozen_string_literal: true

module ReferenceMatcher
  # A pattern compiled for an encoding: the tree of the parser with its names
  # resolved in the encoding (see `NameResolver`), and the sets of characters
  # of the encoding (`CharSets`, and the `ClassSet` of each node under
  # `(*class_sets)`).
  #
  # A pattern whose encoding is not fixed is compiled again for the encoding of
  # each string it is matched to.
  CompiledPattern = Data.define(:enc, :tree, :sets, :class_sets) do
    # Compiles the tree of the parser `parsed` for `enc`. An error of the
    # pattern in the encoding is a `PatternError`.
    def self.compile(parsed, enc)
      tree = NameResolver.new(enc).resolve(parsed)
      sets = CharSets.new(enc)
      class_sets = {}.compare_by_identity
      build_class_sets(tree, sets, class_sets)
      new(enc:, tree:, sets:, class_sets: class_sets.freeze)
    end

    # The sets under `(*class_sets)`, made before a matching: a complement of
    # a set that may have strings is an error of the pattern.
    def self.build_class_sets(node, sets, class_sets)
      return if node.nil?

      class_sets[node] = ClassSet.new(node, sets) if node[:class_sets] || node[:type] == :string_prop
      %i[child yes_child no_child].each { build_class_sets(node[it], sets, class_sets) }
      node[:children]&.each { build_class_sets(it, sets, class_sets) }
    end
    private_class_method :build_class_sets

    # Whether the characters the pattern reads as they are written are all of
    # ASCII: the literals, and the characters, the ranges and the strings of
    # the classes. The sets given by names (the types of characters, the
    # properties) are those of the charset of the encoding.
    def ascii_only? = ascii_only_node?(tree)

    private

    def ascii_only_node?(node)
      return true if node.nil?

      case node[:type]
      when :literal then return false unless node[:buf].b.bytes.all? { it < 0x80 }
      when :char_class then return false unless ascii_only_expr?(node[:expr])
      end
      %i[child yes_child no_child].all? { ascii_only_node?(node[it]) } &&
        (node[:children] || []).all? { ascii_only_node?(it) }
    end

    def ascii_only_expr?(expr)
      case expr[:type]
      when :code then expr[:code] < 0x80
      when :range then expr[:end_code] < 0x80
      when :string then expr[:codes].all? { it < 0x80 }
      when :complement then ascii_only_expr?(expr[:child])
      when :union, :intersection, :difference, :symmetric_difference then expr[:children].all? { ascii_only_expr?(it) }
      else true
      end
    end
  end
end
