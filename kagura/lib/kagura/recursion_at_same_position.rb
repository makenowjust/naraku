# frozen_string_literal: true

module Kagura
  # Finds a recursion at the same position: the matching may enter a group (or
  # the whole pattern) again, at the same position and in the same direction,
  # by following calls. The matching would never end. Such a pattern is an error, at a call
  # of the recursion.
  #
  # It is judged on the tree, not on a string, taking every way the matching
  # may go:
  #
  # - each branch of an alternation and of a conditional may be taken, and
  #   every assertion may hold;
  # - the contents of a quantifier are read unless its upper bound is 0;
  # - an element may read nothing if it can match the empty string: an
  #   assertion, `\K`, `(?~X)`, a quantifier of the lower bound 0, a back
  #   reference to a group that may read nothing, a call of such a group, a
  #   class whose set has the empty string (`[a\q{}]`);
  # - the contents of a lookahead are read forward, and those of a lookbehind
  #   backward, from the current position; the contents of `(?~X)` are read
  #   in the direction of the absence, from the current position or after it;
  # - reading backward, the elements of a sequence are read from the last;
  # - after a lookaround, the position is back where it was.
  #
  # A way of calls back to a group and a direction (the ones the matching may
  # enter) comes back to the same position if it may read nothing. It may
  # also if it may read both forward and backward, as how many characters it
  # reads is not estimated. Reading in one direction only, the recursion goes
  # on only while characters are read, and ends.
  class RecursionAtSamePosition
    # The reading on a way of the matching: whether it may read nothing
    # (`none`), whether it may read forward (`forward`) and backward
    # (`backward`), each by some way.
    Reading = Data.define(:none, :forward, :backward) do
      def self.start = new(none: true, forward: false, backward: false)

      # The way followed by an element read in the direction `dir`, which
      # may read a character if `may_read`, and may read nothing if
      # `nullable`.
      def then_read(dir, may_read:, nullable:)
        with(none: none && nullable,
             forward: forward || (may_read && dir == :forward),
             backward: backward || (may_read && dir == :backward))
      end
    end

    # A call that the matching may reach in a group and a direction (`from`),
    # reading in the direction `dir` there, and the reading on the way.
    Edge = Data.define(:from, :call, :dir, :reading)

    def initialize(root)
      @root = root
      @captures = {}
      collect_captures(root)
      @nullable = nullable_groups
    end

    # The first call (in the pattern) of a recursion at the same position, or
    # `nil`.
    def find
      edges = entered_groups.flat_map do |key|
        calls = []
        each_call(body(key[0]), key[1], Reading.start) { |call, dir, reading| calls << Edge.new(key, call, dir, reading) }
        calls
      end
      (empty_cycle_calls(edges) + two_way_cycle_calls(edges)).min_by { it[:span_offset] }
    end

    private

    def collect_captures(node)
      each_child(node) { collect_captures(it) }
      @captures[node[:capture_num]] = node if node[:type] == :capture
    end

    def each_child(node, &)
      return if node.nil?

      %i[child yes_child no_child].each { yield node[it] if node[it] }
      node[:children]&.each(&)
    end

    def body(num) = num.zero? ? @root : @captures.fetch(num)

    def target(edge) = [edge.call[:resolved_capture_num], edge.dir]

    # The numbers of the groups that may match the empty string: the least
    # fixed point, from none.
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

    # Whether `node` may match the empty string, the groups of `nullable`
    # being the ones that may.
    def nullable?(node, nullable = @nullable)
      return true if node.nil?

      case node[:type]
      when :literal then node[:buf].empty?
      when :char_class then empty_string_in?(node[:expr])
      when :char_type, :char_prop, :string_prop, :char_name, :dot, :newline, :grapheme_cluster then false
      when :keep, :assertion, :absence then true
      when :back_ref then node[:resolved_capture_nums].any? { nullable[it] }
      when :call then nullable.key?(node[:resolved_capture_num])
      when :quantifier then node[:min].zero? || nullable?(node[:child], nullable)
      when :capture, :group, :atomic then nullable?(node[:child], nullable)
      when :conditional then nullable?(node[:yes_child], nullable) || nullable?(node[:no_child], nullable)
      when :concat then node[:children].all? { nullable?(it, nullable) }
      when :alt then node[:children].any? { nullable?(it, nullable) }
      else raise NotImplementedError, "node #{node[:type]}"
      end
    end

    # Whether the set of a class has the empty string (`\q{}` under
    # `(*string_escapes)`), after the set operations. A complement has
    # characters only.
    def empty_string_in?(expr)
      case expr[:type]
      when :string then expr[:children].empty?
      when :union then expr[:children].any? { empty_string_in?(it) }
      when :intersection then expr[:children].all? { empty_string_in?(it) }
      when :difference
        first, *rest = expr[:children]
        empty_string_in?(first) && rest.none? { empty_string_in?(it) }
      when :symmetric_difference then expr[:children].count { empty_string_in?(it) }.odd?
      else false
      end
    end

    # Whether `node` may read a character (a call and a back reference are
    # taken to may).
    def may_read?(node)
      return false if node.nil?

      case node[:type]
      when :literal then !node[:buf].empty?
      when :keep, :assertion then false
      when :quantifier then !node[:max]&.zero? && may_read?(node[:child])
      when :capture, :group, :atomic then may_read?(node[:child])
      when :conditional then may_read?(node[:yes_child]) || may_read?(node[:no_child])
      when :concat, :alt then node[:children].any? { may_read?(it) }
      else true
      end
    end

    # The way through the whole of `node` in the direction `dir`, after
    # `reading`.
    def read_through(reading, node, dir)
      reading.then_read(dir, may_read: may_read?(node), nullable: nullable?(node))
    end

    # Yields each call that the matching of `node` in the direction `dir` may
    # reach, with the direction it is read in and the reading on the way
    # there, after `reading`.
    def each_call(node, dir, reading, &)
      return if node.nil?

      case node[:type]
      when :call then yield node, dir, reading
      when :assertion
        lookaround_dir = LOOKAROUND_DIRS[node[:assertion_type]]
        each_call(node[:child], lookaround_dir, reading, &) if lookaround_dir
      when :quantifier
        return if node[:max]&.zero?

        # The earlier iterations, if any.
        more = node[:max].nil? || node[:max] > 1
        reading = reading.then_read(dir, may_read: more && may_read?(node[:child]), nullable: true)
        each_call(node[:child], dir, reading, &)
      when :absence
        # X is read from the current position, or after it.
        each_call(node[:child], dir, reading.then_read(dir, may_read: true, nullable: true), &)
      when :concat
        children = dir == :forward ? node[:children] : node[:children].reverse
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

    # The groups (by their numbers) and the directions that the matching may
    # enter by a call, with the whole pattern read forward.
    def entered_groups
      entered = { [0, :forward] => true }
      queue = [[0, :forward]]
      until queue.empty?
        num, dir = queue.shift
        each_call(body(num), dir, Reading.start) do |call, call_dir, _|
          key = [call[:resolved_capture_num], call_dir]
          next if entered.key?(key)

          entered[key] = true
          queue << key
        end
      end
      entered.keys
    end

    # The calls of the ways back to a group that may read nothing.
    def empty_cycle_calls(edges)
      empty = edges.select { it.reading.none }
      empty.select { reaches?(target(it), it.from, empty) }.map(&:call)
    end

    # The calls of the groups of ways back (a strongly connected component of
    # the calls) that may read both forward and backward.
    def two_way_cycle_calls(edges)
      inner = edges.select { reaches?(target(it), it.from, edges) }
      inner.group_by { |edge| inner.map(&:from).select { same_component?(edge.from, it, edges) }.uniq.sort }
           .values
           .select { |group| group.any? { it.reading.forward } && group.any? { it.reading.backward } }
           .flatten
           .map(&:call)
    end

    def same_component?(a, b, edges) = reaches?(a, b, edges) && reaches?(b, a, edges)

    # Whether `to` is reached from `from` by the `edges`.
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
