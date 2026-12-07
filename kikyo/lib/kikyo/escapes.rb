# frozen_string_literal: true

require_relative 'ir'
require_relative 'types'
require_relative 'clears'
require_relative 'views'

module Kikyo
  # The objects of the arena that each function may give out, and so the
  # arena of each of its allocations (kikyo/README.md, "Functions, errors and
  # memory").
  #
  # A function allocates the objects that may be reachable after it returns
  # (from its result, its parameters or `self`) from the arena that its caller
  # passes (`arena`), and the others from the other arena of the compiler
  # (`scratch`), which it releases at its exit.
  #
  # The objects are classes (`Node`) of the objects of the arena, found from
  # the types and the assignments of the body. The objects that an object has
  # are in the classes of its parts: the elements of an Array or a Set
  # (`:items`), the keys and the values of a Hash (`:keys`, `:values`), and
  # each instance variable of an instance and each field of a tuple, a Struct
  # or a union (by its name). A local has the classes of the values assigned
  # to it, from its assignment to the next one, along the statements (joined
  # after the branches and around the loops); an object put in another is in
  # the class of that part of it, which is then one class with it. The classes
  # of the parameters, of `self` and of the result escape, and so do their
  # parts.
  #
  # A call is read through the summary of its callee (`Summary`): the classes
  # that it may reach from its parameters, `self` and its result, as it puts
  # them in one another, which the classes of the arguments of the call take.
  # The callee allocates in its own `arena` the objects that it gives out, and
  # grows there the arrays that it reaches from them: the caller passes its
  # `arena` if one of those classes escapes in the caller, and its `scratch`
  # otherwise.
  #
  # `clear` of an Array, a Hash or a Set puts its items back into the arena
  # (kikyo/README.md, "Arenas"): the object must be one that nothing else may
  # have when it is cleared (`Clears`), and the objects that its items have
  # are put back with them if nothing else may have them either
  # (`clear_contents`).
  #
  # A write of an Array that the C API gives read in place is an error
  # (`Views`).
  class Escapes
    include Views

    # A class of objects: its root (`find`) has the classes of their parts
    # (`parts`, by their keys), whether they may be reachable after the
    # function returns (`escapes`), whether the function, or one that it
    # calls, may allocate one of them or grow one in its `arena` (`dirty`),
    # whether one of them may be a constant (`constant`, a static array of
    # C), whether the function, or one that it calls, may write one of them
    # (`written`), and the function of the C API that may give one of them
    # read in place (`view`, a `CApi::Signature`, or nil).
    class Node
      attr_accessor :parent, :escapes, :dirty, :constant, :written, :view
      attr_reader :parts

      def initialize(dirty: false, constant: false)
        @parts = {}
        @dirty = dirty
        @constant = constant
      end

      def find
        node = self
        node = node.parent while node.parent
        node
      end
    end

    # The classes that a function reaches from its ports (`self`, its
    # parameters and its result), as its callers see them: the indices of the
    # parts of each class (`parts`, by their keys), whether it is `dirty`,
    # whether it is `written` and its `view`, by its index; the indices of the
    # classes of `self` and of each parameter (`params`; nil for a port
    # without objects of the arena), and those of the result (`result`, an
    # Array).
    Summary = Data.define(:parts, :dirty, :written, :view, :self_port, :params, :result)

    # The analyses of `functions` (`IR::Function`), by their methods (each
    # after those of the methods that it calls), with the checks of their
    # `clear`s.
    def self.of(functions)
      by_decl = functions.to_h { [it.decl, it] }.compare_by_identity
      analyses = {}.compare_by_identity
      visit = lambda do |function|
        next if analyses.key?(function.decl)

        callees(function).each { visit.call(by_decl.fetch(it)) }
        analyses[function.decl] = new(function, analyses)
      end
      functions.each { visit.call(it) }
      Clears.new(functions, analyses).check
      analyses
    end

    # The methods that `function` calls (also the `initialize` of a new
    # instance).
    def self.callees(function)
      callees = []
      IR.walk(function.body) do |ir|
        case ir
        when IR::Call then callees << ir.callee
        when IR::NewInstance then callees << ir.init if ir.init
        end
      end
      callees
    end

    attr_reader :summary, :function

    def initialize(function, analyses)
      @function = function
      @analyses = analyses
      # The classes of each place that allocates, grows an array, a Hash or a
      # Set, or calls a function that may allocate in its `arena`: the place
      # is in `arena` if one of them escapes.
      @places = {}.compare_by_identity
      # The classes of the objects that an expression makes, once each (also
      # in the loops, whose bodies are read until the locals have all their
      # classes).
      @made = {}.compare_by_identity
      @bound = {}.compare_by_identity
      @loops = []
      @stages = false
      decl = function.decl
      @self = decl.instance? ? Node.new : nil
      @ports = function.params.map { Types.arena?(it.type) ? Node.new : nil }
      @results = []
      @env = {}.compare_by_identity
      # Each `clear` with the locals at it, each time that it is read.
      @clears = []
      # Each place that may write the objects of its classes, with them and
      # the function that it calls (nil for a write of its own).
      @writes = []
      function.params.zip(@ports) { |local, node| bind(local, [node]) if node }
      run(function.body)
      check_writes
      [@self, *@ports, *@results].compact.each { escape(it) }
      @summary = summarize(@ports)
      @scratch = @places.each_key.any? { arena_of(it) == 'scratch' }
    end

    # The C of the arena of the place `ir`: of the objects that it allocates,
    # of the array, the Hash or the Set that it grows, or that a call passes
    # to its callee. `arena` unless none of their classes escapes.
    def arena_of(ir)
      nodes = @places[ir] or return 'arena'
      nodes.any? { it.find.escapes } ? 'arena' : 'scratch'
    end

    # Whether a place is in `scratch`.
    def scratch? = @scratch

    # Whether the function runs a stage, or calls one that does: the stage
    # replaces the arenas of the compiler, and so its `scratch`.
    def stages? = @stages

    # Whether an object of the local `local` may escape.
    def escapes?(local) = @bound.fetch(local, []).any? { it.find.escapes }

    # The `clear`s of the function: each with the classes of its object and
    # the locals at it (each time that it is read).
    attr_reader :clears

    # The class of `self`, or nil.
    def self_node = @self&.find

    # The classes of the parameters, `self` and the result.
    def port_nodes = [@self, *@ports, *@results].compact.map(&:find).uniq

    # The classes that have each class, by their roots: the classes (roots)
    # and the keys of the parts that are it.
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

    # The objects that the `clear` `ir` puts back with the items of its
    # object, as `Clears` found them: `Content`s.
    def clear_contents(ir) = (@contents || {}).fetch(ir, [])

    # The objects that a `clear` puts back that its object has: those of the
    # part `key` (`:items`, `:keys`, `:values`) of its items, or of their field
    # `field` (of a tuple or a Struct), of `type` (an Array, a String, a Hash
    # or a Set, or one of them or `nil`), with those that they have
    # (`contents`).
    Content = Data.define(:key, :field, :type, :contents)

    # Keeps the objects that the `clear` `ir` puts back with its items.
    def put_contents(ir, contents)
      (@contents ||= {}.compare_by_identity)[ir] = contents
    end

    private

    # Classes.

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
      right.parts.each do |key, part|
        left = left.find
        left.parts[key] = left.parts.key?(key) ? unify(left.parts[key], part) : part
      end
      right.parts.clear
      left.find
    end

    def unify_all(nodes) = nodes.reduce(nil) { |node, other| unify(node, other) }

    # The classes of the part `key` of the objects of `nodes`.
    def part(nodes, key)
      nodes.map do |node|
        node = node.find
        (node.parts[key] ||= Node.new).find
      end.uniq
    end

    # Puts the objects of `values` in the part `key` of those of `nodes`.
    def store(nodes, key, values)
      part(nodes, key).each { |slot| values.each { unify(slot, it) } }
    end

    # The class of the objects that `ir` makes (`key` for another of them).
    def made(ir, key = nil, dirty: true)
      (@made[ir] ||= {})[key] ||= Node.new(dirty:)
    end

    # The place `ir` allocates the objects of `nodes`, or grows them.
    def place(ir, nodes)
      nodes.each { it.find.dirty = true }
      (@places[ir] ||= []).concat(nodes)
    end

    def escape(node)
      stack = [node]
      until stack.empty?
        node = stack.pop.find
        next if node.escapes

        node.escapes = true
        stack.concat(node.parts.values)
      end
    end

    # The summary of the classes reachable from the ports.
    def summarize(ports)
      index = {}.compare_by_identity
      parts = []
      dirty = []
      written = []
      view = []
      number = lambda do |node|
        return nil if node.nil?

        node = node.find
        return index[node] if index.key?(node)

        index[node] = parts.size
        parts << nil
        dirty << node.dirty
        written << node.written
        view << node.view
        parts[index[node]] = node.parts.transform_values { number.call(it) }
        index[node]
      end
      Summary.new(parts:, dirty:, written:, view:, self_port: number.call(@self), params: ports.map { number.call(it) },
                  result: @results.map { number.call(it) }.uniq)
    end

    # The locals along the statements.

    def bind(local, nodes)
      return unless Types.arena?(local.type)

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

    # Statements.

    def run(stmts)
      stmts.each do |stmt|
        break if @env.nil?

        statement(stmt)
      end
    end

    # Runs the branches from the locals before them, and joins the locals
    # after them.
    def branches(bodies)
      before = @env
      after = bodies.map do |body|
        @env = before.dup
        run(body)
        @env
      end
      @env = join(*after)
    end

    # Runs a loop (its body in the block) until the locals at its head have
    # all their classes; after it, those at the head (if its condition may be
    # false) and those of its `break`s.
    def loop_of(exits: true)
      frame = { breaks: [], nexts: [] }
      @loops << frame
      head = @env
      loop do
        frame[:breaks].clear
        frame[:nexts].clear
        @env = head.dup
        yield
        joined = join(head, @env, *frame[:nexts])
        break if same?(joined, head)

        head = joined
      end
      @loops.pop
      @env = join(*(exits ? [head] : []), *frame[:breaks])
    end

    def statement(ir)
      case ir
      when IR::Assign then assign(ir.target, value(ir.value))
      when IR::MultiAssign
        values = ir.values.map { value(it) }
        ir.targets.zip(values) { |target, nodes| assign(target, nodes) }
      when IR::Push then write(ir, add(ir, ir.array, :items, ir.value))
      when IR::MapPut then put(ir, ir.map, ir.key, ir.value)
      when IR::SetAdd then add(ir, ir.set, :items, ir.item)
      when IR::SetMerge
        set = value(ir.set)
        place(ir, set)
        store(set, :items, part(value(ir.array), :items))
      when IR::Drop then write(ir, value(ir.array))
      when IR::Clear
        nodes = value(ir.target)
        write(ir, nodes)
        @clears << [ir, nodes, @env.dup]
      when IR::SortInPlace
        write(ir, value(ir.array))
        block(ir.block, ir.array)
      when IR::Perform then value(ir.call)
      when IR::Stage
        @stages = true
        stage_writes(ir, ir.call.callee, ir.call.args.map { value(it) })
        # The result is copied into `arena`, and the caller reads nothing that
        # it had before the stage.
        assign(ir.target, [made(ir)]) if ir.target
      when IR::If
        value(ir.cond)
        branches([ir.then_body, ir.else_body])
      when IR::Case
        value(ir.subject)
        ir.arms.flat_map(&:first).each { value(it) }
        branches([*ir.arms.map(&:last), ir.else_body])
      when IR::While
        loop_of do
          value(ir.cond)
          run(ir.body)
        end
      when IR::Loop then loop_of(exits: false) { run(ir.body) }
      when IR::Each
        elements = elements(ir.array, ir.params)
        loop_of do
          elements.each { |local, nodes| bind(local, nodes) }
          run(ir.body)
        end
      when IR::Times
        value(ir.count)
        loop_of { run(ir.body) }
      when IR::Break, IR::Next
        @loops.last[ir.is_a?(IR::Break) ? :breaks : :nexts] << @env
        @env = nil
      when IR::Return
        @results.concat(value(ir.value)) if ir.value
        @env = nil
      when IR::RaisePattern, IR::RaiseCError, IR::RaiseInternal, IR::RaiseException
        parts(ir)
        @env = nil
      when IR::RescueCall
        before = @env
        statement(ir.stmt)
        after = @env
        @env = join(before, after)
        run(ir.handler)
        @env = after
      when IR::CResults
        nodes = expression(ir.call)
        ir.targets.compact.each { assign(it, nodes) }
      when IR::RescueClasses
        before = @env
        result = value(ir.call)
        @results.concat(result) if ir.target == :result
        ir.clauses.each do |clause|
          @env = before.dup
          run(clause.handler)
        end
        @env = nil
      # An expression whose value is not used (`h[k] ||= v`).
      else value(ir)
      end
    end

    # `array << value`, `set << item` (the place `ir`).
    def add(ir, container, key, item)
      nodes = value(container)
      place(ir, nodes)
      store(nodes, key, value(item))
      nodes
    end

    # `map[key] = value`, `map[key] ||= value` (the place `ir`).
    def put(ir, map, key, item)
      nodes = value(map)
      place(ir, nodes)
      store(nodes, :keys, value(key))
      store(nodes, :values, value(item))
      nodes
    end

    def assign(target, nodes)
      case target
      when IR::LocalTarget then bind(target.local, nodes)
      when IR::FieldTarget then store([@self], target.field.name, nodes)
      when IR::InstanceFieldTarget then store(value(target.instance), target.field.name, nodes)
      when IR::ElementTarget
        value(target.index)
        array = value(target.array)
        write(target, array)
        store(array, :items, nodes)
      when IR::MemberTarget then store(value(target.base), target.field, nodes)
      else raise ArgumentError, "unknown target #{target.class}"
      end
    end

    # The locals of an element of `array` (`params` of `Each`, `Quantified`
    # or `Block`: the element, a field of a tuple each, or the key and the
    # value of a Hash) with their classes.
    def elements(array, params)
      nodes = value(array)
      if array.type.is_a?(Types::Map)
        return params.zip(%i[keys values]).filter_map { |local, key| [local, part(nodes, key)] if local }
      end

      element = part(nodes, :items)
      return params[0] ? [[params[0], element]] : [] if params.size == 1

      params.zip(array.type.elem.fields).filter_map { |local, field| [local, part(element, field)] if local }
    end

    # Expressions: the classes of the objects of the value (none for a value
    # without objects of the arena), after those of its parts.

    def value(ir)
      return [] if ir.nil?

      nodes = expression(ir)
      Types.arena?(ir.type) ? nodes.map(&:find).uniq : []
    end

    def expression(ir)
      case ir
      when IR::LocalRef then @env.fetch(ir.local, [])
      when IR::FieldRef then part([@self], ir.field.name)
      when IR::Element
        value(ir.index)
        part(value(ir.array), :items)
      when IR::InstanceField then part(value(ir.instance), ir.field.name)
      when IR::Member then part(value(ir.base), ir.field)
      when IR::Pop
        array = value(ir.array)
        write(ir, array)
        part(array, :items)
      when IR::Some, IR::Unwrap, IR::Narrowed, IR::ToUnion, IR::Variant then value(ir.value)
      when IR::ByteView
        value(ir.start)
        value(ir.length)
        value(ir.string)
      when IR::Choice
        value(ir.cond)
        value(ir.then_value) | value(ir.else_value)
      when IR::CaseValue
        value(ir.subject)
        ir.arms.reduce(value(ir.else_value)) do |nodes, (values, arm)|
          values.each { value(it) }
          nodes | value(arm)
        end
      when IR::Compose
        node = made(ir, dirty: false)
        ir.values.zip(ir.type.fields) { |field, name| store([node], name, value(field)) }
        [node]
      when IR::Call then call(ir, ir.callee, ir.receiver ? value(ir.receiver) : [@self].compact, ir.args)
      when IR::NewArray, IR::NewMap then allocate(ir)
      when IR::CArrayField
        value(ir.base)
        nodes = [made(ir)]
        allocate_all(ir, nodes, ir.type)
        nodes
      when IR::FilledArray
        value(ir.size)
        nodes = allocate(ir)
        store(nodes, :items, value(ir.value))
        nodes
      when IR::DupArray, IR::Uniq then allocate(ir, ir.array)
      when IR::Flatten
        nodes = allocate(ir)
        store(nodes, :items, part(part(value(ir.array), :items), :items))
        nodes
      when IR::SortedCopy
        nodes = allocate(ir, ir.array)
        block(ir.block, ir.array)
        nodes
      when IR::BsearchIndex
        block(ir.block, ir.array)
        value(ir.fallback)
        []
      when IR::Slice
        value(ir.start)
        value(ir.length)
        allocate(ir, ir.array)
      when IR::Concat
        nodes = allocate(ir, ir.left)
        store(nodes, :items, part(value(ir.right), :items))
        nodes
      when IR::ArrayLiteral
        nodes = allocate(ir)
        ir.elements.each { store(nodes, :items, value(it)) }
        nodes
      when IR::NewInstance
        nodes = allocate(ir)
        call(ir, ir.init, nodes, ir.args) if ir.init
        nodes
      when IR::MapCache then part(put(ir, ir.map, ir.key, ir.value), :values)
      when IR::PushValue
        nodes = add(ir, ir.array, :items, ir.value)
        write(ir, nodes)
        nodes
      when IR::Quantified
        elements(ir.array, ir.params).each { |local, nodes| bind(local, nodes) }
        value(ir.cond)
        []
      when IR::CCall
        ir.args.each { value(it) }
        # The results are new, of the arena of the call, with all that they
        # have (one class of the objects of all of them), or read in place.
        nodes = [made(ir)]
        nodes[0].view = ir.function if ir.function.outputs.any? { %i[view ranges].include?(it.kind) }
        ir.results.each { allocate_all(ir, nodes, it) }
        ir.results.any? { Types.arena?(it) } ? nodes : []
      # A constant String is a static array of C.
      when IR::ConstRef
        node = made(ir, dirty: false)
        node.constant = true
        [node]
      when IR::NilLit then []
      # The copy has the parts of the struct (taken as the same classes).
      when IR::With
        nodes = value(ir.base)
        fields = ir.values
        fields.each { |name, field| store(nodes, name, value(field)) }
        nodes
      else
        raise ArgumentError, "unknown expression #{ir.class}" if Types.arena?(ir.type)

        parts(ir)
        []
      end
    end

    # The values of the parts of an expression whose value has no objects of
    # the arena (`a.size`, `a == b`, `x + 1`, `s.merge(kind: k)`, ...).
    def parts(ir) = ir.to_h.each_value { visit(it) }

    def visit(ir)
      case ir
      when ::Array then ir.each { visit(it) }
      when IR::SortKey then visit(ir.values)
      when Data then value(ir) if ir.class.name.start_with?('Kikyo::IR::') && ir.respond_to?(:type)
      end
    end

    # A block of the library (`sort_by`, `bsearch_index`) on the elements of
    # `array`: it reads them and the locals that it captures.
    def block(block, array)
      elements(array, block.params).each { |local, nodes| bind(local, nodes) }
      visit(block.body)
    end

    # The objects of `nodes`, of the type `type`, and all the objects that
    # they have, new of the place `ir` (the results of the C API).
    def allocate_all(ir, nodes, type)
      return unless Types.arena?(type)

      case type
      when Types::Optional then return allocate_all(ir, nodes, type.inner)
      when Types::Tuple, Types::Record
        type.fields.zip(type.types) { |field, inner| allocate_all(ir, part(nodes, field), inner) }
        return
      end
      place(ir, nodes)
      case type
      when Types::Array, Types::Set then allocate_all(ir, part(nodes, :items), type.elem)
      when Types::Map
        allocate_all(ir, part(nodes, :keys), type.key)
        allocate_all(ir, part(nodes, :values), type.value)
      end
    end

    # The new object of the place `ir`, which has the elements of `source` (a
    # copy of an array).
    def allocate(ir, source = nil)
      nodes = [made(ir)]
      place(ir, nodes)
      return nodes unless source && Types.arena?(source.type)

      sources = value(source)
      (ir.type.is_a?(Types::Map) ? %i[keys values] : %i[items]).each { store(nodes, it, part(sources, it)) }
      nodes
    end

    # A call of `callee` (the place `ir`) on the objects `receivers` (of its
    # `self`) with `args`: its summary applied to the classes of the
    # arguments, and the classes of its result. A class that the callee
    # reaches from two ports, or twice from one, is one class of the classes
    # of the caller there.
    def call(ir, callee, receivers, args)
      values = args.map { value(it) }
      @stages ||= @analyses.fetch(callee).stages?
      summary = @analyses.fetch(callee).summary
      images = {}
      instantiate = lambda do |index, nodes|
        return if index.nil? || nodes.empty?

        if images.key?(index)
          images[index] = [unify_all(images[index] + nodes)]
        else
          images[index] = nodes
          summary.parts[index].each { |key, inner| instantiate.call(inner, part(nodes, key)) }
        end
      end
      instantiate.call(summary.self_port, receivers) if callee.instance?
      summary.params.zip(values) { |index, nodes| instantiate.call(index, nodes) }
      # The classes that the callee reaches from its `self` and its
      # arguments; the others are of the objects that it makes, which it
      # writes before the caller has them (not an Array read in place).
      reached = images.keys
      result = summary.result.flat_map do |index|
        # A class that the callee makes, of the objects of its result.
        instantiate.call(index, [made(ir, index)]) unless images.key?(index)
        images[index]
      end
      images.each do |index, nodes|
        place(ir, nodes) if summary.dirty[index]
        write(ir, nodes, callee) if summary.written[index] && reached.include?(index)
        nodes.each { it.find.view ||= summary.view[index] }
      end
      result
    end
  end
end
