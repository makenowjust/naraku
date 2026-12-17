# frozen_string_literal: true

require_relative '../kikyo'

require_relative 'ruby_checks/rewriter'

module Kikyo
  # Checks in Ruby, for the tests, of what the C of the translated methods
  # takes for granted. `with` has them only during its block, as they are slow.
  module RubyChecks
    class CheckError < StandardError; end

    # Wrap the receiver so Ruby evaluates it and the arguments exactly once,
    # including the read and write of a compound assignment.
    Access = Data.define(:receiver, :where) do
      def [](index, *rest)
        if rest.empty?
          RubyChecks.index(receiver, index, where)
        else
          RubyChecks.start(receiver, index, where)
        end
        receiver[index, *rest]
      end

      def []=(index, *rest, value)
        if rest.empty?
          RubyChecks.index(receiver, index, where)
        else
          length = rest.first
          RubyChecks.start(receiver, index, where)
          unless length.between?(0, receiver.size - index) && value.size == length
            raise CheckError, "#{where}: cannot replace #{length} items at #{index} of #{receiver.size} with #{value.size} items"
          end
        end
        receiver[index, *rest] = value
      end

      def getbyte(index)
        RubyChecks.index(receiver, index, where)
        receiver.getbyte(index)
      end

      def slice!(start, length)
        RubyChecks.start(receiver, start, where)
        receiver.slice!(start, length)
      end

      def byteslice(start, length) = RubyChecks.byteslice(receiver, start, length, where)
    end

    module_function

    def required(value, where)
      raise CheckError, "#{where}: missing required lookup value" if value.nil?

      value
    end

    def capacity(array, size, where)
      raise CheckError, "#{where}: need #{size} items in an array of #{array.size}" if array.size < size

      array
    end

    def translate(input, project, root)
      return [input.program, input.functions] if input.is_a?(Translation)

      Dir.chdir(root) { project.translate(input) }
    end

    def install(input, project: Project.new(prefix: 'kikyo'), root: Dir.pwd)
      program, functions = translate(input, project, root)
      install_functions(functions, root)
      program
    end

    # A dispatch function has no Ruby definition. Specializations, default
    # argument wrappers and rescue bodies share their original definition.
    def install_functions(functions, root)
      functions.group_by { it.decl.node }.each do |node, group|
        next unless node.is_a?(Prism::DefNode)

        method = group.map(&:decl).find { !it.body_of && it.name == node.name }
        next unless method

        rewriter = Rewriter.new(method.file.source)
        group.each { rewriter.add(it) if it.decl.body_of || it.decl.name == method.name }
        yield method if block_given?
        define(method, rewriter, File.expand_path(method.file.path, root))
      end
    end

    def with(input, project: Project.new(prefix: 'kikyo'), root: Dir.pwd)
      _, functions = translate(input, project, root)
      saved = []
      install_functions(functions, root) { |method| saved.concat(saved_methods(method)) }
      yield
    ensure
      saved&.reverse_each do |owner, name, method, visibility|
        if method
          owner.send(:define_method, name, method)
          owner.send(visibility, name)
        elsif owner.method_defined?(name, false) || owner.private_method_defined?(name, false)
          owner.send(:remove_method, name)
        end
      end
    end

    # Those of the owner, not of a module that the tests prepend to it.
    def saved_methods(method)
      mod = Object.const_get(method.owner.names.join('::'))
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
        defined = nil
        if owner.method_defined?(method.name, false) || owner.private_method_defined?(method.name, false)
          defined = owner.instance_method(method.name)
          defined = defined.super_method until defined.owner == owner
        end
        [owner, method.name, defined, visibility]
      end
    end

    def define(method, rewriter, path)
      node = method.node
      names = method.owner.names
      kinds = method.owner.nesting.reverse.map { it.class? ? 'class' : 'module' }
      opening = names.zip(kinds).map { |name, kind| "#{kind} #{name}; " }.join
      visibility =
        if method.kind == :module then "; module_function :#{method.name}"
        elsif method.private then "; private :#{method.name}"
        end
      definition = rewriter.rewrite(node)
      # Project#add_instance_methods normalizes a generated def self.name
      # to an instance method in Prism. The source still contains "self.".
      definition = "def #{definition.byteslice((node.name_loc.start_offset - node.location.start_offset)..)}" if method.instance? && !node.receiver
      text = "#{opening}#{definition}#{visibility}#{'; end' * names.size}"
      TOPLEVEL_BINDING.eval(text, path, node.location.start_line)
    end

    def int(value, min, max, where)
      raise CheckError, "#{where}: #{value.inspect} is out of #{min}..#{max}" unless value.is_a?(Integer) && value.between?(min, max)

      value
    end

    def index(array, index, where)
      size = array.is_a?(String) ? array.bytesize : array.size
      raise CheckError, "#{where}: the index #{index} is out of the array of #{size}" unless index.between?(0, size - 1)

      index
    end

    # At most the size, as Ruby gives nil after it.
    def start(array, start, where)
      raise CheckError, "#{where}: the start #{start} is out of the array of #{array.size}" unless start.between?(0, array.size)

      start
    end

    # In the String, as Ruby gives fewer bytes or nil.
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
  end
end
