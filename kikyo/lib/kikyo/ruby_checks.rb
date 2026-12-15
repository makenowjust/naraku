# frozen_string_literal: true

require_relative '../kikyo'

require_relative 'ruby_checks/rewriter'

module Kikyo
  # Checks in Ruby, for the tests, of what the C of the translated methods
  # takes for granted. `with` has them only during its block, as they are slow.
  module RubyChecks
    class CheckError < StandardError; end

    module_function

    def install(paths, project: Project.new(prefix: 'kikyo'), root: Dir.pwd)
      program, functions = Dir.chdir(root) { project.translate(paths) }
      install_functions(functions, root)
      program
    end

    def install_functions(functions, root)
      functions.group_by { it.decl.file }.each do |file, list|
        rewriter = Rewriter.new(file.source)
        # The body before `rescue` is defined with its method.
        list.each do |function|
          rewriter.add(function)
          define(function.decl, rewriter, File.expand_path(file.path, root)) unless function.decl.body_of
        end
      end
    end

    def with(paths, project: Project.new(prefix: 'kikyo'), root: Dir.pwd)
      _, functions = Dir.chdir(root) { project.translate(paths) }
      saved = functions.reject { it.decl.body_of }.flat_map { saved_methods(it.decl) }
      install_functions(functions, root)
      yield
    ensure
      saved&.each do |owner, name, method, visibility|
        owner.send(:define_method, name, method)
        owner.send(visibility, name)
      end
    end

    # Those of the owner, not of a module that the tests prepend to it.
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

    def int(value, min, max, where)
      raise CheckError, "#{where}: #{value.inspect} is out of #{min}..#{max}" unless value.is_a?(Integer) && value.between?(min, max)

      value
    end

    def index(array, index, where)
      raise CheckError, "#{where}: the index #{index} is out of the array of #{array.size}" unless index.between?(0, array.size - 1)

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
