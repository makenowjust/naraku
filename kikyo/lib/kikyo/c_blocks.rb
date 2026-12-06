# frozen_string_literal: true

require_relative 'c_code'
require_relative 'ir'

module Kikyo
  # The C functions of the blocks of `sort_by`, `sort_by!` and
  # `bsearch_index` for `CEmitter`, and their contexts.
  #
  # A block is a static function before the function of its method: of
  # `sort_by`, it compares two items by their keys (`ink_compiler_compare_t`);
  # of `bsearch_index`, it tells whether an item satisfies the condition
  # (`ink_compiler_predicate_t`). The values that it reads of the method (its
  # locals, and `self`) are the fields of a struct of its own, a variable of
  # which the call of the runtime passes as the context.
  module CBlocks
    include CCode

    private

    # The blocks of the function that are C functions of their own.
    def blocks_of(function)
      blocks = []
      IR.walk(function.body) { blocks << it if it.is_a?(IR::Block) }
      blocks
    end

    # The function of a block of `sort_by` (that compares two elements by
    # their keys) or of `bsearch_index` (the condition on an element), with
    # the type of its context before it if it has one.
    def block_function(out, function, block)
      start_function(out, function)
      name = @block_names[block]
      fields = context_fields(block)
      compare = block.body.is_a?(IR::SortKey)
      what = compare ? 'sort_by' : 'bsearch_index'
      unless fields.empty?
        out.line
        out.doc(["The values that the block of `#{what}` in `#{@method.name}` reads."])
        out.line('typedef struct {')
        out.indented { fields.each { |type, field| out.line("#{type} #{field};") } }
        out.line("} #{name}_context_t;")
      end
      out.line
      context = temp_name('context')
      if compare
        out.doc(["Compares two items by the key of the block of `sort_by` in `#{@method.name}`."])
        sides = [temp_name('left'), temp_name('right')]
        params = [*sides.map { "const void* #{it}" }, "void* #{context}"]
        out.function_head('static int', Call.new(name, params.map { text(it) }), ' {')
      else
        out.doc(["Whether an item satisfies the condition of the block of `bsearch_index` in `#{@method.name}`."])
        sides = [temp_name('element')]
        params = ["const void* #{sides[0]}", "void* #{context}"]
        out.function_head('static bool', Call.new(name, params.map { text(it) }), ' {')
      end
      out.indented do
        context_locals(fields, context, name)
        compare ? compare_body(block, *sides) : predicate_body(block, sides[0])
      end
      out.line('}')
    end

    # The fields of the context of the function of `block`: `self` if it
    # uses it, and the locals that it reads, as `[C type, name]`.
    def context_fields(block)
      fields = block.captures.map { [Types.c_value(it.type), it.c_name] }
      fields.unshift(["#{@method.namespace.c_struct}*", 'self']) if block_uses_self?(block)
      fields
    end

    def block_uses_self?(block)
      found = false
      IR.walk(block.body) do |ir|
        case ir
        when IR::FieldRef then found = true
        when IR::Call then found = true if ir.callee.instance? && ir.callee.uses_self && ir.receiver.nil?
        end
      end
      found
    end

    # The context of the function of `block` at its call: `NULL`, or the
    # address of a new variable of the values that it reads.
    def block_context(block)
      fields = context_fields(block)
      return 'NULL' if fields.empty?

      name = temp_name('context')
      values = fields.map { |_, field| ".#{field} = #{field}" }
      @out.line("#{@block_names[block]}_context_t #{name} = {#{values.join(', ')}};")
      "&#{name}"
    end

    # Declares the values of the context of a block function.
    def context_locals(fields, context, name)
      return @out.line("(void)#{context};") if fields.empty?

      captured = temp_name('captured')
      @out.line("const #{name}_context_t* #{captured} = #{context};")
      fields.each { |type, field| @out.line("#{type} #{field} = #{captured}->#{field};") }
    end

    # The locals of the block that its body reads.
    def used_params(block)
      used = block.params.map { false }
      IR.walk(block.body) do |ir|
        next unless ir.is_a?(IR::LocalRef)

        block.params.each_with_index { |local, i| used[i] = true if local.equal?(ir.local) }
      end
      used
    end

    # Declares the parameters of the block from the item at `pointer`.
    def element_params(block, pointer)
      used = used_params(block)
      return @out.line("(void)#{pointer};") if used.none?

      elem = Types.c_value(block.elem)
      if block.params.size == 1
        local = block.params[0]
        # The item that is a pointer is const, not what it points to.
        item = Types.reference?(block.elem) ? "#{elem} const*" : "const #{elem}*"
        @out.line("#{Types.c_value(local.type)} #{local.c_name} = *(#{item})#{pointer};")
        return
      end
      block.params.each_with_index do |local, i|
        next unless used[i]

        @out.line("#{Types.c_value(local.type)} #{local.c_name} = ((const #{elem}*)#{pointer})->#{block.elem.fields[i]};")
      end
    end

    # Writes the block with its parameters named `names` (those of the left
    # or the right item of a comparison).
    def on_side(block, names)
      saved = block.params.map { it&.c_name }
      block.params.each_with_index { |local, i| local.c_name = names[i] if local }
      yield
    ensure
      block.params.each_with_index { |local, i| local.c_name = saved[i] if local }
    end

    # Compares the keys of the two items, value by value, until two differ.
    def compare_body(block, left, right)
      sides = %w[left right].to_h { |side| [side, block.params.map { it && temp_name("#{it.c_name}_#{side}") }] }
      on_side(block, sides['left']) { element_params(block, left) }
      on_side(block, sides['right']) { element_params(block, right) }
      values = block.body.values
      values.each_with_index do |key, i|
        keys = sides.map do |side, names|
          on_side(block, names) do
            c = value(key)
            name = temp_name("key_#{side}")
            @out.statement("#{Types.c_value(key.type)} #{name} = ", c, ';')
            name
          end
        end
        if Types.reference?(key.type)
          # Arrays (or Strings) of integers, in their order.
          order = temp_name('order')
          @out.line("int #{order} = #{array_fn(Types.storage(key.type), :compare)}(#{keys[0]}, #{keys[1]});")
          @out.line(i == values.size - 1 ? "return #{order};" : "if (#{order} != 0) {")
          next if i == values.size - 1

          @out.indented { @out.line("return #{order};") }
          @out.line('}')
        elsif i == values.size - 1
          @out.line("return (#{keys[0]} > #{keys[1]}) - (#{keys[0]} < #{keys[1]});")
        else
          @out.line("if (#{keys[0]} != #{keys[1]}) {")
          @out.indented { @out.line("return #{keys[0]} < #{keys[1]} ? -1 : 1;") }
          @out.line('}')
        end
      end
    end

    def predicate_body(block, item)
      element_params(block, item)
      @out.statement('return ', value(block.body), ';')
    end
  end
end
