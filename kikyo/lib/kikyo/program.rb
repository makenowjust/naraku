# frozen_string_literal: true

require_relative 'c_api'
require_relative 'error'
require_relative 'types'

require_relative 'program/c_enums'
require_relative 'program/constants'
require_relative 'program/method_decl'
require_relative 'program/method_definitions'
require_relative 'program/namespace'
require_relative 'program/signatures'
require_relative 'program/source_file'
require_relative 'program/type_resolution'

module Kikyo
  class Program
    include CEnums
    include Constants
    include MethodDefinitions
    include Signatures
    include TypeResolution

    State = Struct.new(:module_function, :private)

    Constant = Data.define(:name, :namespace, :type, :value, :doc, :node) do
      def c = "#{namespace.c_prefix.upcase}_#{name}"
    end

    Field = Data.define(:name, :type, :doc, :line, :reader, :writer)

    ModuleAnnotations = Data.define(:strings)

    # A declaration of `@rbs skip`: Ruby only.
    Skipped = Data.define(:name, :namespace, :node)

    CFunctionMethod = Data.define(:name, :namespace, :c_name, :params, :return_type, :unresolved, :node) do
      def instance? = false
      def to_s = "#{namespace.name}.#{name}"
    end

    attr_reader :project, :c_modules, :files, :namespaces, :top

    # `CApi::Mapping`.
    attr_reader :c_api

    # Exception codes follow declaration order.
    attr_reader :exceptions

    # The C of the structs of the C API whose arrays the translated methods
    # change, which are read by copies, not by pointers to their items.
    def changed_records = @changed_records ||= {}

    def initialize(paths, sources:, project:)
      @project = project
      @top = Namespace.new([], nil, project)
      @top.kind = :module
      @namespaces = {}
      @exceptions = []
      @alias_types = {}
      # A type may be declared after its use, or in another file.
      @pending = []
      @hashed = []
      @c_modules = []
      @files = paths.map { SourceFile.new(it, sources.fetch(it) { File.read(it) }) }
      @files.each { read_file(it) }
      headers = project.headers(@c_modules.map(&:header).uniq, @c_modules.map(&:prefix))
      @c_api = CApi::Mapping.new(headers, @c_modules, project:, referenced: @files.flat_map { c_api_names(it.prism.value) }.uniq)
      @c_modules.each { it.mapping = @c_api }
      @c_api.c_enum = method(:c_enum_of)
      resolve_pending
    end

    def each_namespace(&) = @namespaces.each_value(&)

    def methods = @namespaces.values.flat_map { it.methods.values.grep(MethodDecl) }

    private

    def c_api_names(node)
      prefixes = @c_modules.to_h { [it.names.last, it.prefix] }
      found = []
      visit = lambda do |n|
        if n.is_a?(Prism::ConstantPathNode) && n.parent && (prefix = prefixes[n.parent.slice.split('::').last])
          found << "#{prefix.upcase}_#{n.name}"
        end
        n.compact_child_nodes.each { visit.call(it) }
      end
      visit.call(node)
      found
    end

    def namespace(names, parent)
      @namespaces[names.join('::')] ||= Namespace.new(names, parent, @project).tap do |ns|
        (parent || @top).children[names.last] = ns
      end
    end

    def read_file(file)
      statements(file.prism.value.statements).each { read_statement(file, @top, it, State.new) }
      read_blocks(file)
    end

    def resolve_pending
      @pending.each(&:call)
      @namespaces.each_value do |ns|
        ns.fields.transform_values! do |field|
          rbs, file = field.type
          field.with(type: resolve_type(rbs, ns, file, field.line))
        end
      end
      @hashed.each do |type, file, line|
        raise Error.new(file.path, line, "the keys of #{type} are not compared by their contents in C") unless Types.hashable?(type.key)
      end
    end

    def statements(node)
      case node
      when nil then []
      when Prism::StatementsNode then node.body
      else [node]
      end
    end

    def read_statement(file, ns, node, state)
      annotations, doc = file.leading_annotations(node)
      skip = annotations.any?(RBS::AST::Ruby::Annotations::SkipAnnotation)
      case node
      when Prism::ModuleNode, Prism::ClassNode then read_namespace(file, ns, node, doc, annotations, skip)
      when Prism::ConstantWriteNode then read_constant(file, ns, node, doc, skip)
      when Prism::DefNode then read_method(file, ns, node, doc, annotations, skip, state)
      when Prism::CallNode then read_call(file, ns, node, doc, state)
      else raise Error.at(file.path, node, "a statement out of the subset in a module or a class: #{node.type}")
      end
    end

    def read_namespace(file, parent, node, doc, annotations, skip)
      raise Error.at(file.path, node, 'the name of a module or a class is a constant (not a path)') unless node.constant_path.is_a?(Prism::ConstantReadNode)

      name = node.constant_path.name.to_s
      strings = annotations.grep(ModuleAnnotations).flat_map(&:strings)
      return read_c_module(file, parent, node, strings) unless strings.empty?
      raise Error.at(file.path, node, "#{parent.children[name].name} is a module of C") if parent.children[name].is_a?(CApi)

      ns = namespace([*(parent == @top ? [] : parent.names), name], parent == @top ? nil : parent)
      kind = node.is_a?(Prism::ModuleNode) ? :module : :class
      kind = :exception if kind == :class && node.superclass && ns.names.size > @project.root.size
      raise Error.at(file.path, node, "#{ns.name} is a #{ns.kind}") if ns.kind && ns.kind != kind

      ns.kind = kind
      if skip
        ns.skipped = true
        return
      end
      return read_exception(file, ns, node, doc) if kind == :exception

      unless doc.empty? || ns.names.size <= @project.root.size
        ns.doc = doc
        ns.file = file
        ns.node = node
      end
      state = State.new
      statements(node.body).each { read_statement(file, ns, it, state) }
    end

    def read_c_module(file, parent, node, strings)
      names = [*parent.names, node.constant_path.name.to_s]
      name = names.join('::')
      values = {}
      strings.each do |string|
        pairs = string.start_with?('kikyo:') ? string.delete_prefix('kikyo:').split(',').map { it.split(':', 2).map(&:strip) } : [[]]
        pairs.each do |key, value|
          unless %w[c_header c_prefix].include?(key) && !value.to_s.empty?
            raise Error.at(file.path, node, "an annotation out of the subset of a module: %a{#{string}}")
          end
          raise Error.at(file.path, node, "the module #{name} of C has one #{key}") if values.key?(key)

          values[key] = value
        end
      end
      form = '%a{kikyo:c_header: PATH, c_prefix: PREFIX}'
      header = values['c_header'] or raise Error.at(file.path, node, "the module #{name} of C needs its header: #{form}")
      prefix = values['c_prefix'] or raise Error.at(file.path, node, "the module #{name} of C needs the prefix of its names: #{form}")
      raise Error.at(file.path, node, "the module #{name} of C has no body") if node.body
      raise Error.at(file.path, node, "#{name} is defined twice") if parent.children.key?(names.last)

      api = CApi.new(names, parent == @top ? nil : parent, prefix, header)
      parent.children[names.last] = api
      @c_modules << api
    end

    def read_exception(file, ns, node, doc)
      names = node.superclass.slice.split('::')
      superclass = lookup_namespace(names, ns.parent) unless names == %w[StandardError]
      unless names == %w[StandardError] || superclass&.exception?
        raise Error.at(file.path, node, 'a translated class has no superclass, but an exception class, of StandardError ' \
                                        'or of an exception class before it')
      end
      raise Error.at(file.path, node, "the exception class #{ns.name} has no body") if node.body
      raise Error.at(file.path, node, "the exception class #{ns.name} is defined twice") if @exceptions.include?(ns)

      ns.superclass = superclass
      ns.doc = doc
      ns.file = file
      ns.node = node
      @exceptions << ns
    end

    def read_call(file, ns, node, doc, state)
      if node.receiver.nil? && node.arguments.nil? && node.block.nil?
        case node.name
        when :module_function
          return state.module_function = true unless ns.class?
        when :private then return state.private = true
        end
      end
      if node.receiver.nil? && %i[attr_reader attr_accessor].include?(node.name) && node.block.nil?
        rbs = file.trailing_type(node)
        node.arguments.arguments.each do |arg|
          raise Error.at(file.path, arg, 'an attribute is named by a symbol') unless arg.is_a?(Prism::SymbolNode)
          raise Error.at(file.path, node, "the attribute #{arg.unescaped} needs its type: #: TYPE") unless rbs

          add_field(file, ns, arg.unescaped.to_sym, rbs, doc, node.location.start_line,
                    reader: true, writer: node.name == :attr_accessor)
        end
        return
      end
      raise Error.at(file.path, node, "a call out of the subset in a module or a class: #{node.name}")
    end

    def add_field(file, ns, name, rbs, doc, line, reader: false, writer: false)
      raise Error.new(file.path, line, "instance variables are of a class: @#{name}") unless ns.class?
      raise Error.new(file.path, line, "@#{name} is declared twice") if ns.fields.key?(name)

      ns.fields[name] = Field.new(name:, type: [rbs, file], doc:, line:, reader:, writer:)
    end
  end
end
