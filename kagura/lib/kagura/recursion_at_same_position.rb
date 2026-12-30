# frozen_string_literal: true

module Kagura
  # A way of calls back to a group may come back to the same position if it
  # may read nothing, or both forward and backward, as how many characters it
  # reads is not estimated.
  class RecursionAtSamePosition
    # Whether a way of the matching may read nothing, forward and backward.
    Reading = Data.define(:none, :forward, :backward) do
      def self.start = new(none: true, forward: false, backward: false)

      def then_read(dir, may_read:, nullable:)
        with(none: none && nullable,
             forward: forward || (may_read && dir == :forward),
             backward: backward || (may_read && dir == :backward))
      end
    end

    Edge = Data.define(:from, :call, :dir, :reading)

    def initialize(targets)
      @targets = targets
      @nullable = nullable_groups
    end

    def find
      edges = reachable_edges
      (empty_cycle_calls(edges) + two_way_cycle_calls(edges)).min_by(&:span_offset)
    end

    private

    def target(edge) = [edge.call.resolved_capture_num, edge.dir]

    def nullable_groups
      nullable = {}
      loop do
        changed = false
        @targets.each do |num, body|
          next if nullable[num] || !nullable?(body, nullable)

          nullable[num] = true
          changed = true
        end
        return nullable unless changed
      end
    end

    def nullable?(node, nullable = @nullable)
      return true if node.nil?

      case node.type
      when :literal then node.buf.empty?
      when :char_class then empty_string_in?(node.expr)
      when :char_type, :char_prop, :string_prop, :char_name, :dot, :newline, :grapheme_cluster then false
      when :keep, :assertion, :absence then true
      when :back_ref then node.resolved_capture_nums.any? { nullable[it] }
      when :call then nullable.key?(node.resolved_capture_num)
      when :quantifier then node.min.zero? || nullable?(node.child, nullable)
      when :capture, :group, :atomic then nullable?(node.child, nullable)
      when :conditional then nullable?(node.yes_child, nullable) || nullable?(node.no_child, nullable)
      when :concat then node.children.all? { nullable?(it, nullable) }
      when :alt then node.children.any? { nullable?(it, nullable) }
      else raise NotImplementedError, "node #{node.type}"
      end
    end

    # A complement has characters only.
    def empty_string_in?(expr)
      case expr.type
      when :string then expr.children.empty?
      when :union then expr.children.any? { empty_string_in?(it) }
      when :intersection then expr.children.all? { empty_string_in?(it) }
      when :difference
        first, *rest = expr.children
        empty_string_in?(first) && rest.none? { empty_string_in?(it) }
      when :symmetric_difference then expr.children.count { empty_string_in?(it) }.odd?
      else false
      end
    end

    # A call and a back reference are taken to may.
    def may_read?(node)
      return false if node.nil?

      case node.type
      when :literal then !node.buf.empty?
      when :keep, :assertion then false
      when :quantifier then !node.max&.zero? && may_read?(node.child)
      when :capture, :group, :atomic then may_read?(node.child)
      when :conditional then may_read?(node.yes_child) || may_read?(node.no_child)
      when :concat, :alt then node.children.any? { may_read?(it) }
      else true
      end
    end

    def read_through(reading, node, dir)
      reading.then_read(dir, may_read: may_read?(node), nullable: nullable?(node))
    end

    def each_call(node, dir, reading, &)
      return if node.nil?

      case node.type
      when :call then yield node, dir, reading
      when :assertion
        lookaround_dir = LOOKAROUND_DIRS[node.assertion_type]
        each_call(node.child, lookaround_dir, reading, &) if lookaround_dir
      when :quantifier
        return if node.max&.zero?

        # The earlier iterations, if any.
        more = node.max.nil? || node.max > 1
        reading = reading.then_read(dir, may_read: more && may_read?(node.child), nullable: true)
        each_call(node.child, dir, reading, &)
      when :absence
        # X is read from the current position, or after it.
        each_call(node.child, dir, reading.then_read(dir, may_read: true, nullable: true), &)
      when :concat
        children = dir == :forward ? node.children : node.children.reverse
        children.each do |child|
          each_call(child, dir, reading, &)
          reading = read_through(reading, child, dir)
        end
      else
        node.child_nodes.each { each_call(it, dir, reading, &) }
      end
    end

    LOOKAROUND_DIRS = {
      positive_lookahead: :forward, negative_lookahead: :forward,
      positive_lookbehind: :backward, negative_lookbehind: :backward
    }.freeze
    private_constant :LOOKAROUND_DIRS

    def reachable_edges
      root = [0, :forward]
      entered = { root => true }
      queue = [root]
      edges = []
      until queue.empty?
        from = queue.shift
        num, dir = from
        each_call(@targets.fetch(num), dir, Reading.start) do |call, call_dir, reading|
          edge = Edge.new(from, call, call_dir, reading)
          edges << edge
          key = target(edge)
          next if entered.key?(key)

          entered[key] = true
          queue << key
        end
      end
      edges
    end

    def empty_cycle_calls(edges)
      empty = edges.select { it.reading.none }
      empty.select { reaches?(target(it), it.from, empty) }.map(&:call)
    end

    def two_way_cycle_calls(edges)
      inner = edges.select { reaches?(target(it), it.from, edges) }
      inner.group_by { |edge| inner.map(&:from).select { same_component?(edge.from, it, edges) }.uniq.sort }
           .values
           .select { |group| group.any? { it.reading.forward } && group.any? { it.reading.backward } }
           .flatten
           .map(&:call)
    end

    def same_component?(a, b, edges) = reaches?(a, b, edges) && reaches?(b, a, edges)

    def reaches?(from, to, edges)
      visited = {}
      stack = [from]
      until stack.empty?
        key = stack.pop
        return true if key == to
        next if visited.key?(key)

        visited[key] = true
        edges.each { stack << target(it) if it.from == key }
      end
      false
    end
  end
end
