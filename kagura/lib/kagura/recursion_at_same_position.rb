# frozen_string_literal: true

module Kagura
  # Finds a recursion at the same position: the matching may enter a group
  # again, at the same position and in the same direction, by following calls,
  # and would never end. It is judged on the tree, taking every way the
  # matching may go.
  #
  # A way of calls back to a group comes back to the same position if it may
  # read nothing. It may also if it may read both forward and backward, as how
  # many characters it reads is not estimated. Reading in one direction only,
  # the recursion goes on only while characters are read, and ends.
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

    def initialize(root)
      @root = root
      @captures = {}
      collect_captures(root)
      @nullable = nullable_groups
    end

    def find
      edges = entered_groups.flat_map do |key|
        calls = []
        each_call(body(key[0]), key[1], Reading.start) { |call, dir, reading| calls << Edge.new(key, call, dir, reading) }
        calls
      end
      (empty_cycle_calls(edges) + two_way_cycle_calls(edges)).min_by(&:span_offset)
    end

    private

    def collect_captures(node)
      each_child(node) { collect_captures(it) }
      @captures[node.capture_num] = node if node.type == :capture
    end

    def each_child(node, &)
      return if node.nil?

      node.child_nodes.each(&)
    end

    def body(num) = num.zero? ? @root : @captures.fetch(num)

    def target(edge) = [edge.call.resolved_capture_num, edge.dir]

    # The least fixed point, from none.
    def nullable_groups
      nullable = {}
      loop do
        changed = false
        ([0] + @captures.keys).each do |num|
          next if nullable[num] || !nullable?(body(num), nullable)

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
        each_child(node) { each_call(it, dir, reading, &) }
      end
    end

    LOOKAROUND_DIRS = {
      positive_lookahead: :forward, negative_lookahead: :forward,
      positive_lookbehind: :backward, negative_lookbehind: :backward
    }.freeze
    private_constant :LOOKAROUND_DIRS

    def entered_groups
      entered = { [0, :forward] => true }
      queue = [[0, :forward]]
      until queue.empty?
        num, dir = queue.shift
        each_call(body(num), dir, Reading.start) do |call, call_dir, _|
          key = [call.resolved_capture_num, call_dir]
          next if entered.key?(key)

          entered[key] = true
          queue << key
        end
      end
      entered.keys
    end

    def empty_cycle_calls(edges)
      empty = edges.select { it.reading.none }
      empty.select { reaches?(target(it), it.from, empty) }.map(&:call)
    end

    # The calls of the strongly connected components that may read both
    # forward and backward.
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
