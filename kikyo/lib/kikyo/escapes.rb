# frozen_string_literal: true

require_relative 'ir'
require_relative 'types'

require_relative 'escapes/clears'
require_relative 'escapes/embedded_fields'
require_relative 'escapes/expressions'
require_relative 'escapes/node'
require_relative 'escapes/statements'
require_relative 'escapes/summaries'
require_relative 'escapes/views'

module Kikyo
  # The arena of each allocation of a function: the objects that may be
  # reachable after it returns go in `arena`, the others in `scratch`, which it
  # releases at its exit. A call passes `arena` if a class of the objects that
  # the callee gives out escapes in the caller, and `scratch` otherwise.
  class Escapes
    include Expressions
    include Statements
    include Summaries
    include Views

    # The classes that a function reaches from its ports, by their indices.
    Summary = Data.define(:parts, :dirty, :written, :view, :frozen, :self_port, :params, :result)

    Result = Data.define(:by_decl, :embedded)

    def self.of(functions) = analyze(functions).by_decl

    # Each function is analyzed after the methods that it calls.
    def self.analyze(functions)
      by_decl = functions.to_h { [it.decl, it] }.compare_by_identity
      analyses = {}.compare_by_identity
      recursive = []
      callers = {}.compare_by_identity
      children = {}.compare_by_identity
      visit = lambda do |function|
        if analyses.key?(function.decl)
          recursive << function.decl if analyses[function.decl].nil?
          next
        end

        analyses[function.decl] = nil

        callees(function).each do |callee|
          (children[function.decl] ||= []) << callee
          (callers[callee] ||= []) << function.decl
          visit.call(by_decl.fetch(callee))
        end
        analyses[function.decl] = new(function, analyses)
      end
      functions.each { visit.call(it) }
      unless recursive.empty?
        # A shared leaf cannot reach a recursive caller. Keep independent
        # entry points that also use that leaf out of the recursion check.
        check_recursive_program(recursive.dup, callers, by_decl, analyses, roots: true)
        check_recursive_program(recursive, children, by_decl, analyses)
      end
      Clears.new(functions, analyses).check
      embedded = EmbeddedFields.new(functions, analyses)
      analyses.each_value { embedded.escape_owners(it) }
      Result.new(analyses, embedded)
    end

    # Recursive calls lack a complete escape summary. Growth of existing arrays
    # must use the caller's persistent arena throughout the recursive graph.
    def self.check_recursive_program(queue, links, by_decl, analyses, roots: false)
      seen = {}.compare_by_identity
      until queue.empty?
        decl = queue.pop
        next if seen[decl]

        seen[decl] = true
        queue.concat(links.fetch(decl, []))
      end
      seen.each_key do |decl|
        next if decl.arena_selector

        function = by_decl.fetch(decl)
        # Void callers may enter recursion on self or a persistent field
        # with scalar arguments. Calls outside this graph have full summaries.
        sequence = roots && decl.return_type == Types::VOID
        IR.walk(function.body) do |ir|
          sequence = false if ir.is_a?(IR::NewInstance) && seen[ir.init]
          next unless ir.is_a?(IR::Call) && seen[ir.callee]

          receiver = ir.receiver
          receiver = receiver.value if receiver.is_a?(IR::Variant)
          sequence &&= (receiver.nil? || receiver.is_a?(IR::FieldRef) || (receiver.is_a?(IR::LocalRef) && function.params.include?(receiver.local))) &&
                       ir.args.none? { Types.arena?(it.type) && !it.is_a?(IR::FieldRef) } && !Types.arena?(ir.type)
        end
        analyses.fetch(decl).use_persistent_arena! if decl.fallible
        unsupported = (decl.requires_escape_analysis && !sequence) || decl.arena_boundary
        IR.walk(function.body) do |ir|
          unsupported ||= ir.is_a?(IR::CArrayField) && ir.view?
          unsupported ||= ir.is_a?(IR::CCall) && ir.function.outputs.any? { %i[view list].include?(it.kind) }
        end
        next unless unsupported

        raise Error.at(decl.file.path, decl.node, "recursive programs cannot use arenas except for array growth, or borrow C arrays (#{decl})")
      end
    end

    # The key of an instance variable among the parts of a class of objects.
    def self.field_key(namespace, name) = :"#{namespace.c_prefix}@#{name}"

    def self.callees(function)
      callees = []
      IR.walk(function.body) do |ir|
        case ir
        when IR::Call then callees << ir.callee unless ir.callee.external
        when IR::NewInstance then callees << ir.init if ir.init
        end
      end
      callees
    end

    attr_reader :summary, :function

    def initialize(function, analyses)
      @function = function
      @analyses = analyses
      @places = {}.compare_by_identity
      # One class for each expression, also in the loops.
      @made = {}.compare_by_identity
      @bound = {}.compare_by_identity
      @loops = []
      @arena_boundaries = false
      decl = function.decl
      @self = decl.instance? ? Node.new : nil
      @ports = function.params.map { tracked?(it.type) ? Node.new : nil }
      @results = []
      @env = {}.compare_by_identity
      @clears = []
      @writes = []
      function.params.zip(@ports) { |local, node| bind(local, [node]) if node }
      run(function.body)
      check_writes
      [@self, *@ports, *@results].compact.each { escape(it) }
      @summary = summarize(@ports)
      @scratch = @places.each_key.any? { arena_of(it) == 'scratch' }
    end

    # Whether an object that `ir` makes may be in another object or be reachable after the function returns.
    def kept?(ir) = (@places[ir] || []).any? { it.find.escapes || it.find.stored }

    def use_persistent_arena!
      @persistent = true
      @scratch = false
    end

    def arena_of(ir)
      return 'arena' if @persistent

      nodes = @places[ir] or return 'arena'
      nodes.any? { it.find.escapes } ? 'arena' : 'scratch'
    end

    def scratch? = @scratch

    # An arena boundary replaces the arenas of the compiler, and so its `scratch`.
    def arena_boundaries? = @arena_boundaries

    def escapes?(local) = @bound.fetch(local, []).any? { it.find.escapes }

    # Each with the classes of its object and the locals at it.
    attr_reader :clears

    def self_node = @self&.find

    def port_nodes = [@self, *@ports, *@results].compact.map(&:find).uniq

    def result_nodes = @results

    # Marks the class and all that it reaches as reachable after the function returns.
    def escape(node)
      stack = [node]
      until stack.empty?
        node = stack.pop.find
        next if node.escapes

        node.escapes = true
        stack.concat(node.parts.values)
      end
    end

    # The `[owner, key]` of the parts that are each class.
    def owners
      @owners ||= begin
        owners = Hash.new { |h, k| h[k] = [] }.compare_by_identity
        seen = {}.compare_by_identity
        stack = [@self, *@ports, *@results, *@bound.values.flatten, *@made.values.flat_map(&:values),
                 *@places.values.flatten].compact
        until stack.empty?
          node = stack.pop.find
          next if seen[node]

          seen[node] = true
          node.parts.each do |key, part|
            child = part.find
            owners[child] << [node, key] unless owners[child].any? { |o, k| o.equal?(node) && k == key }
            stack << child
          end
        end
        owners
      end
    end

    def clear_contents(ir) = (@contents || {}).fetch(ir, [])

    # The objects that a `clear` puts back with the items of its object.
    Content = Data.define(:key, :field, :type, :contents)

    def put_contents(ir, contents)
      (@contents ||= {}.compare_by_identity)[ir] = contents
    end

    private

    def unify(left, right)
      return left || right if left.nil? || right.nil?

      left = left.find
      right = right.find
      return left if left.equal?(right)

      right.parent = left
      left.escapes ||= right.escapes
      left.dirty ||= right.dirty
      left.constant ||= right.constant
      left.written ||= right.written
      left.view ||= right.view
      left.frozen ||= right.frozen
      left.stored ||= right.stored
      right.parts.each do |key, part|
        left = left.find
        left.parts[key] = left.parts.key?(key) ? unify(left.parts[key], part) : part
      end
      right.parts.clear
      left.find
    end

    def unify_all(nodes) = nodes.reduce(nil) { |node, other| unify(node, other) }

    def part(nodes, key)
      nodes.map do |node|
        node = node.find
        (node.parts[key] ||= Node.new).find
      end.uniq
    end

    def store(nodes, key, values)
      part(nodes, key).each { |slot| values.each { unify(slot, it).stored = true } }
    end

    def made(ir, key = nil, dirty: true)
      (@made[ir] ||= {})[key] ||= Node.new(dirty:)
    end

    def place(ir, nodes)
      nodes.each { it.find.dirty = true }
      (@places[ir] ||= []).concat(nodes)
    end

    def bind(local, nodes)
      return unless tracked?(local.type)

      @env[local] = nodes
      (@bound[local] ||= []).concat(nodes)
    end

    def join(*envs)
      envs = envs.compact
      return nil if envs.empty?

      envs.each_with_object({}.compare_by_identity) do |env, joined|
        env.each { |local, nodes| joined[local] = joined.key?(local) ? joined[local] | nodes : nodes }
      end
    end

    def same?(left, right)
      return left.nil? && right.nil? if left.nil? || right.nil?
      return false unless left.size == right.size

      left.all? { |local, nodes| right.key?(local) && roots(nodes) == roots(right[local]) }
    end

    def roots(nodes) = nodes.map { it.find.object_id }.uniq.sort
  end
end
