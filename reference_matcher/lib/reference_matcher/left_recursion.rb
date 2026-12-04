# frozen_string_literal: true

module ReferenceMatcher
  # Finds a left recursion of a pattern: a group (or the whole pattern) that
  # the matching may enter again, at the same position and in the same
  # direction, without having read a character since it entered it. The
  # matching of such a pattern would never end, so the pattern is an error, at
  # a call of the recursion.
  #
  # It is judged on the tree, not on a string, taking every way the matching
  # may go:
  #
  # - each branch of an alternation and of a conditional may be taken, and
  #   every assertion may hold;
  # - the contents of a quantifier are read unless its upper bound is 0;
  # - an element may read nothing if it can match the empty string: an
  #   assertion, `\K`, `(?~X)`, a quantifier of the lower bound 0, a back
  #   reference to a group that may read nothing, a call of such a group;
  # - the contents of a lookahead are read forward, and those of a lookbehind
  #   backward, from the current position; so are the contents of `(?~X)`, in
  #   the direction of the absence;
  # - reading backward, the elements of a sequence are read from the last.
  #
  # Only the groups and the directions that the matching may enter count: a
  # group whose calls are on its right (`(?<a>x\g<a>|y)`) recurs on the left
  # when it is read backward, which is an error only if a lookbehind reaches
  # it.
  class LeftRecursion
    def initialize(root)
      @root = root
      @captures = {}
      collect_captures(root)
      @nullable = nullable_groups
    end

    # The first call (in the pattern) of a left recursion, or `nil`.
    def find
      entered = entered_groups
      edges = entered.to_h { |key| [key, head_calls(body(key[0]), key[1])] }
      calls = edges.flat_map do |key, heads|
        heads.select { |call, dir| reaches?([target_num(call), dir], key, edges) }.map(&:first)
      end
      calls.min_by { it[:span_offset] }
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

    def target_num(call) = call[:resolved_capture_num]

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
      when :char_type, :char_prop, :char_class, :string_prop, :char_name, :dot, :newline, :grapheme_cluster then false
      when :keep, :assertion, :absence then true
      when :back_ref then node[:resolved_capture_nums].any? { nullable[it] }
      when :call then nullable.key?(target_num(node))
      when :quantifier then node[:min].zero? || nullable?(node[:child], nullable)
      when :capture, :group, :atomic then nullable?(node[:child], nullable)
      when :conditional then nullable?(node[:yes_child], nullable) || nullable?(node[:no_child], nullable)
      when :concat then node[:children].all? { nullable?(it, nullable) }
      when :alt then node[:children].any? { nullable?(it, nullable) }
      else raise NotImplementedError, "node #{node[:type]}"
      end
    end

    # The calls (with the directions they are read in) that the matching of
    # `node` in the direction `dir` may reach without reading a character.
    def head_calls(node, dir)
      calls_in(node, dir, heads_only: true)
    end

    # The calls (with their directions) that the matching of `node` in the
    # direction `dir` may reach; with `heads_only`, those it may reach
    # without reading a character.
    def calls_in(node, dir, heads_only:)
      return [] if node.nil?

      case node[:type]
      when :call then [[node, dir]]
      when :assertion
        lookaround_dir = LOOKAROUND_DIRS[node[:assertion_type]]
        lookaround_dir ? calls_in(node[:child], lookaround_dir, heads_only:) : []
      when :quantifier
        node[:max]&.zero? ? [] : calls_in(node[:child], dir, heads_only:)
      when :concat
        calls_in_sequence(dir == :forward ? node[:children] : node[:children].reverse, dir, heads_only:)
      else
        children = []
        each_child(node) { children << it }
        children.flat_map { calls_in(it, dir, heads_only:) }
      end
    end

    def calls_in_sequence(children, dir, heads_only:)
      calls = []
      children.each do |child|
        calls.concat(calls_in(child, dir, heads_only:))
        break if heads_only && !nullable?(child)
      end
      calls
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
        calls_in(body(num), dir, heads_only: false).each do |call, call_dir|
          key = [target_num(call), call_dir]
          next if entered.key?(key)

          entered[key] = true
          queue << key
        end
      end
      entered.keys
    end

    # Whether the group and direction `to` is reached from `from` by the
    # calls that the matching may reach without reading a character.
    def reaches?(from, to, edges)
      visited = {}
      stack = [from]
      until stack.empty?
        key = stack.pop
        return true if key == to
        next if visited.key?(key)

        visited[key] = true
        edges.fetch(key, []).each { |call, dir| stack << [target_num(call), dir] }
      end
      false
    end
  end
end
