# frozen_string_literal: true

require_relative 'c_api'
require_relative 'error'
require_relative 'types'

require_relative 'program/c_enums'
require_relative 'program/constants'
require_relative 'program/external_bindings'
require_relative 'program/inheritance'
require_relative 'program/method_decl'
require_relative 'program/method_definitions'
require_relative 'program/method_sets'
require_relative 'program/namespace'
require_relative 'program/signatures'
require_relative 'program/signature_store'
require_relative 'program/source_file'
require_relative 'program/type_resolution'

module Kikyo
  class Program
    include CEnums
    include Constants
    include MethodDefinitions
    include MethodSets
    include ExternalBindings
    include Inheritance
    include Signatures
    include TypeResolution

    State = Struct.new(:module_function, :private)

    Constant = Data.define(:name, :namespace, :type, :value, :doc, :node) do
      def c = "#{namespace.c_prefix.upcase}_#{name}"
    end

    ExternalConstant = Data.define(:name, :namespace, :type) do
      def symbol = "#{namespace.c_prefix.upcase}_#{name}"
      def indirect? = type.is_a?(Types::Record)
      def c = indirect? ? "(*#{symbol})" : symbol
    end

    StaticTable = Data.define(:name, :namespace, :type, :value, :path, :key) do
      def symbol = "#{namespace.c_prefix.upcase}_#{name}"
      def c = symbol
      def indirect? = false
    end

    TypeAlias = Data.define(:namespace, :file, :rbs, :line, :directives, :doc)

    Field = Data.define(:name, :type, :doc, :line, :reader, :writer)

    # A declaration of `@kikyo skip`: Ruby only.
    Skipped = Data.define(:name, :namespace, :node)

    CFunctionMethod = Data.define(:name, :namespace, :c_name, :params, :return_type, :unresolved, :node) do
      def instance? = false
      def to_s = "#{namespace.name}.#{name}"
    end

    attr_reader :tables, :host_methods, :signature_store, :project, :c_modules, :files, :namespaces, :top

    # `CApi::Mapping`.
    attr_reader :c_api

    # Exception codes follow declaration order.
    attr_reader :exceptions

    # The C of the structs of the C API whose arrays the translated methods
    # change, which are read by copies, not by pointers to their items.
    def changed_records = @changed_records ||= {}

    def initialize(paths, sources:, project:)
      @project = project
      @tables = []
      @top = Namespace.new([], nil, project)
      @top.kind = :module
      @namespaces = {}
      @exceptions = []
      @alias_types = {}
      # A type may be declared after its use, or in another file.
      @pending = []
      @hashed = []
      @c_modules = []
      @signature_store = SignatureStore.new(project, sources)
      @files = paths.map { SourceFile.new(it, sources.fetch(it) { File.read(it) }) }
      @expansions = project.expansions.dup
      @method_sources = {}
      @untyped_methods = {}
      @files.each { read_file(it) }
      unless @expansions.empty?
        owner, name = @expansions.keys.first
        raise ArgumentError, "missing expansion source #{owner}##{name}"
      end
      read_external_bindings
      read_inherited_signatures
      @untyped_methods = nil
      @signature_store.check!
      headers = project.headers(@c_modules.map(&:header).uniq, @c_modules.map(&:prefix))
      @c_api = CApi::Mapping.new(headers, @c_modules, project:, referenced: @files.flat_map { c_api_names(it.prism.value) }.uniq)
      @c_modules.each { it.mapping = @c_api }
      @c_api.c_enum = method(:c_enum_of)
      @host_methods = {}
      project.hosts.each do |host|
        api = @c_modules.find { it.prefix == host.prefix }
        type = api&.aliases&.[](:value_t)
        raise ArgumentError, "missing C import for host #{host.prefix}" unless type.is_a?(Types::Record)
        raise ArgumentError, "duplicate host #{host.prefix}" if @host_methods.key?(type)

        @host_methods[type] = [api, host.receivers]
      end
      bind_methods
      resolve_pending
      inherit_members
      each_namespace do |ns|
        next unless ns.indexed_fields

        fields = ns.indexed_fields
        unless fields.uniq == fields && fields.all? { ns.fields.key?(it) } && !ns.methods.keys.intersect?(%i[[] []=])
          raise Error.at(ns.file.path, ns.node, "indexed fields of #{ns.name} must be distinct declared fields without [] or []= methods")
        end
      end
    end

    def each_namespace(&) = @namespaces.each_value(&)

    def methods = declarations.reject(&:external)
    def external_methods = declarations.select(&:external)
    def declarations = @namespaces.values.flat_map { it.methods.values.grep(MethodDecl) }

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
      read_blocks(file) unless project.only_signatures?(file.path)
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
      if node.is_a?(Prism::MultiWriteNode) && !node.rest && node.rights.empty? && node.lefts.all?(Prism::ConstantTargetNode)
        return read_multiple_constants(file, ns, node)
      end

      signature = @signature_store.signature(file, ns, node)
      unless signature
        @untyped_methods[[ns, node.name]] = [file, node, state.dup] if ns.class? && node.is_a?(Prism::DefNode) && !node.receiver
        return
      end
      case node
      when Prism::ModuleNode, Prism::ClassNode then read_namespace(file, ns, node, signature.doc, signature.directives)
      when Prism::ConstantWriteNode then read_constant(file, ns, node, signature)
      when Prism::DefNode then read_method(ns, signature, state)
      when Prism::CallNode then read_call(file, ns, node, signature.doc, state)
      else raise Error.at(file.path, node, "a statement out of the subset in a module or a class: #{node.type}")
      end
    end

    def read_namespace(file, parent, node, doc, directives)
      raise Error.at(file.path, node, 'the name of a module or a class is a constant (not a path)') unless node.constant_path.is_a?(Prism::ConstantReadNode)

      name = node.constant_path.name.to_s
      return read_c_module(file, parent, node, directives) if directives.key?('c_header') || directives.key?('c_prefix')
      raise Error.at(file.path, node, "#{parent.children[name].name} is a module of C") if parent.children[name].is_a?(CApi)

      ns = namespace([*(parent == @top ? [] : parent.names), name], parent == @top ? nil : parent)
      kind = node.is_a?(Prism::ModuleNode) ? :module : :class
      kind = superclass_kind(file, ns, node) if kind == :class && node.superclass && ns.names.size > @project.root.size && !directives.key?('flatten')
      raise Error.at(file.path, node, "#{ns.name} is a #{ns.kind}") if ns.kind && ns.kind != kind

      ns.kind = kind
      ns.cext = true if directives.key?('cext')
      if directives.key?('skip')
        ns.skipped = true
        return
      end
      return read_exception(file, ns, node, doc) if kind == :exception

      unless doc.empty? || ns.names.size <= @project.root.size
        ns.doc = doc
        ns.file = file
        ns.node = node
      end
      if directives['fields']
        raise Error.at(file.path, node, "duplicate fields directive for #{ns.name}") if ns.indexed_fields

        ns.indexed_fields = directives['fields'].split.map(&:to_sym)
        ns.file = file
        ns.node = node
      end
      read_members(ns)
      state = State.new
      body = statements(node.body)
      expanded = expand_methods(file, ns, body)
      body.each do |stmt|
        next if stmt.is_a?(Prism::DefNode) && !stmt.receiver && expanded.key?(stmt.name)

        read_statement(file, ns, stmt, state)
      end
      expanded.each_value do |source, definition|
        signature = @signature_store.signature(source, ns, definition)
        raise Error.at(source.path, definition, "missing signature for #{definition.name}") unless signature

        read_method(ns, signature.with(source_path: file.path), State.new)
      end
    end

    def expand_methods(file, ns, body)
      methods = {}
      return methods if @expansions.empty?

      body.each do |stmt|
        next unless stmt.is_a?(Prism::DefNode) && !stmt.receiver

        spec = @expansions.delete([ns.name, stmt.name]) or next
        Evaluator::Expansion.new(file.path, spec).expand(stmt).each do |source, definition|
          name = definition.name
          raise Error.at(source.path, definition, "duplicate expansion for #{name}") if methods.key?(name)

          methods[name] = [source, definition]
        end
      end
      methods
    end

    def read_c_module(file, parent, node, values)
      names = [*parent.names, node.constant_path.name.to_s]
      name = names.join('::')
      form = '@kikyo c_header: PATH, c_prefix: PREFIX'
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
      superclass = lookup_namespace(names, ns.parent || @top) unless names == %w[StandardError]
      raise Error.at(file.path, node, "unknown superclass #{node.superclass.slice}") unless names == %w[StandardError] || superclass&.exception?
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

          field = ns.fields[arg.unescaped.to_sym]
          if field && !rbs
            ns.fields[field.name] = field.with(reader: true, writer: field.writer || node.name == :attr_accessor)
            next
          end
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
      raise Error.new(file.path, line, "@#{name} is declared twice") if ns.fields.key?(name) || ns.nil_fields.include?(name)

      if rbs.is_a?(RBS::Types::Bases::Nil) && !reader && !writer
        ns.nil_fields << name
        return
      end

      ns.fields[name] = Field.new(name:, type: [rbs, file], doc:, line:, reader:, writer:)
    end
  end
end
