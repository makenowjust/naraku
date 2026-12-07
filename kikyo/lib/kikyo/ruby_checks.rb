# frozen_string_literal: true

require_relative '../kikyo'

module Kikyo
  # The checks in Ruby of what the C of the translated methods takes for
  # granted, for the tests: a value out of its C type or an index out of its
  # array raises `CheckError` where the C would wrap around or read out of
  # the array.
  #
  # The checks make the methods slower; `with` has them only while its block
  # runs.
  module RubyChecks
    # A value out of its C type, or an index out of its array.
    class CheckError < StandardError; end

    module_function

    # Defines the translated methods of `paths` again with the checks.
    def install(paths)
      root = File.expand_path('../../..', __dir__)
      program, functions = Dir.chdir(root) { Kikyo.translate(paths) }
      functions.group_by { it.decl.file }.each do |file, list|
        rewriter = Rewriter.new(file.source)
        # The function of the statements of a method before its `rescue` is
        # of the method, defined with the other.
        list.each do |function|
          rewriter.add(function)
          define(function.decl, rewriter, File.join(root, file.path)) unless function.decl.body_of
        end
      end
      program
    end

    # Runs the block with the translated methods of `paths` checked, and then
    # defines them again as they were.
    def with(paths)
      root = File.expand_path('../../..', __dir__)
      _, functions = Dir.chdir(root) { Kikyo.translate(paths) }
      saved = functions.reject { it.decl.body_of }.flat_map { saved_methods(it.decl) }
      install(paths)
      yield
    ensure
      saved&.each do |owner, name, method, visibility|
        owner.send(:define_method, name, method)
        owner.send(visibility, name)
      end
    end

    # The definitions of a translated method in Ruby, two of a method of
    # `module_function`. The method is that of the owner, not of a module
    # that the tests prepend to it.
    def saved_methods(method)
      mod = Object.const_get(method.namespace.names.join('::'))
      owners =
        case method.kind
        when :module then [mod.singleton_class, mod]
        when :singleton then [mod.singleton_class]
        else [mod]
        end
      owners.map do |owner|
        visibility =
          if owner.private_method_defined?(method.name) then :private
          elsif owner.protected_method_defined?(method.name) then :protected
          else :public
          end
        defined = owner.instance_method(method.name)
        defined = defined.super_method until defined.owner == owner
        [owner, method.name, defined, visibility]
      end
    end

    def define(method, rewriter, path)
      node = method.node
      names = method.namespace.names
      kinds = method.namespace.nesting.reverse.map { it.class? ? 'class' : 'module' }
      opening = names.zip(kinds).map { |name, kind| "#{kind} #{name}; " }.join
      visibility =
        if method.kind == :module then "; module_function :#{method.name}"
        elsif method.private then "; private :#{method.name}"
        end
      text = "#{opening}#{rewriter.rewrite(node)}#{visibility}#{'; end' * names.size}"
      TOPLEVEL_BINDING.eval(text, path, node.location.start_line)
    end

    # The checks that the rewritten methods call.

    def int(value, min, max, where)
      raise CheckError, "#{where}: #{value.inspect} is out of #{min}..#{max}" unless value.is_a?(Integer) && value.between?(min, max)

      value
    end

    def index(array, index, where)
      raise CheckError, "#{where}: the index #{index} is out of the array of #{array.size}" unless index.between?(0, array.size - 1)

      index
    end

    # The start of a part of an array: at most its size, as Ruby gives nil
    # after it.
    def start(array, start, where)
      raise CheckError, "#{where}: the start #{start} is out of the array of #{array.size}" unless start.between?(0, array.size)

      start
    end

    # The bytes of a String given to a function of the C API: in the String,
    # as Ruby gives fewer or nil.
    def byteslice(string, start, length, where)
      unless start.between?(0, string.bytesize) && length.between?(0, string.bytesize - start)
        raise CheckError, "#{where}: the bytes from #{start}, #{length} of them, are out of the String of #{string.bytesize}"
      end

      string.byteslice(start, length)
    end

    def nonempty(array, where)
      raise CheckError, "#{where}: the array is empty" if array.empty?

      array
    end

    # The source of the methods with the checks put in.
    class Rewriter
      CHECKS = '::Kikyo::RubyChecks'

      def initialize(source)
        @source = source
        @edits = {}.compare_by_identity
        @path = nil
      end

      def add(function)
        @path = function.decl.file.path
        IR.walk(function.body) do |ir|
          case ir
          when IR::Arith, IR::Negate then int(ir.node, ir.type) if ir.overflow
          when IR::Convert then int(ir.node, ir.type) if ir.check
          when IR::Divisor then edit(ir.node, [:int, 1, ir.type.max, where(ir.node)])
          when IR::Element, IR::ElementTarget then element(ir)
          when IR::GetByte then edit(ir.node.arguments.arguments[0], [:index, ir.node.receiver, where(ir.node)])
          when IR::ArrayMax, IR::Pop, IR::Drop then edit(ir.node.receiver, [:nonempty, where(ir.node)])
          when IR::Some then int(ir.value.node, ir.type.inner, ir.type.inner.max - 1) if ir.check
          when IR::BitsBit then edit(ir.index.node, [:int, 0, ir.type.width - 1, where(ir.node)])
          when IR::BitsOp then edit(ir.right.node, [:int, 0, ir.left.type.width, where(ir.node)]) if ir.op == :>>
          when IR::Bitwise then edit(ir.right.node, [:int, 0, ir.type.max.bit_length - 1, where(ir.node)]) if ir.check
          when IR::Slice then edit(ir.start.node, [:start, ir.node.receiver, where(ir.node)])
          when IR::ByteView then edit(ir.node, [:byteslice, ir.node, where(ir.node)])
          end
        end
      end

      def int(node, type, max = type.max) = edit(node, [:int, type.min, max, where(node)])

      def edit(node, edit) = (@edits[node] ||= []) << edit

      def element(ir)
        node = ir.node
        receiver = node.receiver
        if ir.is_a?(IR::Element) && ir.which != :index
          edit(receiver, [:nonempty, where(node)])
        else
          index = node.arguments.arguments[0]
          edit(index, [:index, receiver, where(node)])
        end
      end

      def where(node) = "#{@path}:#{node.location.start_line}"

      # The source of `node` with the checks of it and of the nodes in it.
      def rewrite(node)
        text = +''
        pos = node.location.start_offset
        node.compact_child_nodes.sort_by { it.location.start_offset }.each do |child|
          location = child.location
          next if location.start_offset < pos

          text << @source.byteslice(pos, location.start_offset - pos)
          text << rewrite(child)
          pos = location.end_offset
        end
        text << @source.byteslice(pos, node.location.end_offset - pos)
        @edits.fetch(node, []).reduce(text) { |inner, edit| check(inner, edit) }
      end

      def check(text, edit)
        case edit
        in [:int, min, max, where] then "#{CHECKS}.int((#{text}), #{min}, #{max}, #{where.dump})"
        in [:index, receiver, where] then "#{CHECKS}.index((#{rewrite(receiver)}), (#{text}), #{where.dump})"
        in [:start, receiver, where] then "#{CHECKS}.start((#{rewrite(receiver)}), (#{text}), #{where.dump})"
        in [:nonempty, where] then "#{CHECKS}.nonempty((#{text}), #{where.dump})"
        in [:byteslice, node, where]
          start, length = node.arguments.arguments.map { rewrite(it) }
          "#{CHECKS}.byteslice((#{rewrite(node.receiver)}), (#{start}), (#{length}), #{where.dump})"
        end
      end
    end
  end
end
