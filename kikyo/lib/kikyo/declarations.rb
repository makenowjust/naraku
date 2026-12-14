# frozen_string_literal: true

require 'prism'
require 'rbs'

require_relative 'c_api'
require_relative 'c_enums'
require_relative 'error'
require_relative 'headers'
require_relative 'types'

module Kikyo
  class SourceFile
    # RBS reads `@rbs %a{...}` as a method type, so Kikyo reads that of a module itself.
    MODULE_ANNOTATIONS = /\A@rbs((?:\s+%a\{[^}]*\})+)\s*\z/

    attr_reader :path, :source, :prism, :comments, :buffer

    def initialize(path, source)
      @path = path
      @source = source
      @prism = Prism.parse(source, filepath: path)
      unless @prism.success?
        error = @prism.errors.first
        raise Error.new(path, error.location.start_line, "cannot parse: #{error.message}")
      end
      @buffer = RBS::Buffer.new(name: Pathname(path), content: source)
      @comments = RBS::InlineParser::CommentAssociation.build(@buffer, @prism)
    end

    def leading_block(node) = @comments.leading_block(node)&.block

    def trailing_block(node) = @comments.trailing_block(node)&.block

    def trailing_type(node)
      block = trailing_block(node) or return nil
      annotation = block.trailing_annotation([])
      case annotation
      when RBS::AST::Ruby::Annotations::NodeTypeAssertion then annotation.type
      when RBS::AST::Ruby::CommentBlock::AnnotationSyntaxError
        raise Error.new(path, block.start_line, "a syntax error of the annotation: #{annotation.error.message}")
      end
    end

    def leading_annotations(node)
      block = leading_block(node)
      return [[], []] if block.nil? || signature?(block)

      annotations(block, of_module: node.is_a?(Prism::ModuleNode))
    end

    def signature?(block) = block.comments.first.location.slice.match?(/\A#\s*@rbs!\s*\z/)

    def annotations(block, of_module: false)
      found = []
      block.each_paragraph([]) do |paragraph|
        case paragraph
        when RBS::AST::Ruby::CommentBlock::AnnotationSyntaxError
          if of_module && (match = MODULE_ANNOTATIONS.match(paragraph.location.local_source))
            found << ModuleAnnotations.new(match[1].scan(/%a\{([^}]*)\}/).flatten.map(&:strip))
            next
          end
          raise Error.new(path, paragraph.location.start_line, "a syntax error of the annotation: #{paragraph.error.message}")
        when RBS::Location then nil
        else found << paragraph
        end
      end
      [found, doc_lines(block)]
    end

    def doc_lines(block)
      lines = []
      block.comments.each do |comment|
        slice = comment.location.slice
        break if slice.start_with?('#:') || slice.match?(/\A#\s*@rbs/)

        lines << slice.sub(/\A#\s?/, '')
      end
      lines.pop while lines.last&.strip&.empty?
      lines
    end
  end

  # `Naraku` and `Naraku::Compiler` only hold the others.
  class Namespace
    attr_reader :names, :parent, :aliases, :constants, :records, :methods, :fields, :children
    attr_accessor :kind, :doc, :file, :node, :skipped

    def initialize(names, parent)
      @names = names
      @parent = parent
      @aliases = {}
      @constants = {}
      @records = {}
      @methods = {}
      @fields = {}
      @children = {}
      @doc = []
    end

    # Nil for `StandardError`.
    attr_accessor :superclass

    def name = names.join('::')
    def class? = kind == :class

    def exception? = kind == :exception

    def c_code = c_prefix.upcase

    def subclass_of?(other) = equal?(other) || (!superclass.nil? && superclass.subclass_of?(other))

    def c_prefix
      below = names.first(Program::ROOT.size) == Program::ROOT ? names.drop(Program::ROOT.size) : names.drop(1)
      ['ink', *below.map { Kikyo.snake(it) }].join('_')
    end

    def c_struct = "#{c_prefix}_t"

    def nesting
      list = []
      ns = self
      while ns
        list << ns
        ns = ns.parent
      end
      list
    end
  end

  Constant = Data.define(:name, :namespace, :type, :value, :doc, :node) do
    def c = "#{namespace.c_prefix.upcase}_#{name}"
  end

  Field = Data.define(:name, :type, :doc, :line, :reader, :writer)

  # `kind` is `:module` (of `module_function`), `:singleton` or `:instance`.
  class MethodDecl
    attr_reader :name, :namespace, :kind, :params, :return_type, :node, :file, :doc
    # `uses_self` and `exceptions` include those of the methods it calls.
    attr_accessor :private, :fallible, :uses_self, :exceptions, :stage, :noarena, :c_errors
    # Whether it takes the compiler but no arena: a method of `%a{kikyo:noarena}` that may raise.
    attr_accessor :throws
    # Whether it may run in the statements of a method before its `rescue`.
    attr_accessor :rescued

    # The method whose statements before `rescue` this one has, or nil.
    attr_accessor :body_of

    # For each parameter, whether it is a Struct that the method does not
    # assign, which it takes as a pointer.
    attr_accessor :pointer_params

    def initialize(name:, namespace:, kind:, params:, return_type:, node:, file:, doc:, private:)
      @name = name
      @namespace = namespace
      @kind = kind
      @params = params
      @return_type = return_type
      @node = node
      @file = file
      @doc = doc
      @private = private
      @fallible = false
      @uses_self = false
      @exceptions = []
      @stage = false
      @noarena = false
      @throws = false
      @rescued = false
      @body_of = nil
      @pointer_params = params.map { false }
    end

    def instance? = kind == :instance
    def initializer? = instance? && name == :initialize

    def c_name
      base =
        if initializer? then 'init'
        elsif name == :[] then 'at'
        else Kikyo.snake(name.to_s.delete_suffix('?').delete_suffix('!'))
        end
      "#{namespace.c_prefix}_#{base}"
    end

    def to_s = "#{namespace.name}#{instance? ? '#' : '.'}#{name}"
  end

  ModuleAnnotations = Data.define(:strings)

  # A declaration of `@rbs skip`: Ruby only.
  Skipped = Data.define(:name, :namespace, :node)

  CFunctionMethod = Data.define(:name, :namespace, :c_name, :params, :return_type, :unresolved, :node) do
    def instance? = false
    def to_s = "#{namespace.name}.#{name}"
  end

  def self.snake(name) = name.gsub(/([a-z\d])([A-Z])/, '\1_\2').gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2').downcase

  class Program
    include CEnums

    ROOT = %w[Naraku Compiler].freeze

    State = Struct.new(:module_function, :private)

    attr_reader :files, :namespaces, :top

    # `CApi::Mapping`.
    attr_reader :c_api

    # The error code of each is `INK_COMPILER_EXCEPTIONS` and its index.
    attr_reader :exceptions

    # The C of the structs of the C API whose arrays the translated methods
    # change, which are read by copies, not by pointers to their items.
    def changed_records = @changed_records ||= {}

    def initialize(paths, sources: {})
      @top = Namespace.new([], nil)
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
      headers = Headers.of(@c_modules.map(&:header).uniq, @c_modules.map(&:prefix))
      @c_api = CApi::Mapping.new(headers, @c_modules, referenced: @files.flat_map { c_api_names(it.prism.value) }.uniq)
      @c_modules.each { it.mapping = @c_api }
      @c_api.c_enum = method(:c_enum_of)
      resolve_pending
    end

    def each_namespace(&) = @namespaces.each_value(&)

    def methods = @namespaces.values.flat_map { it.methods.values.grep(MethodDecl) }

    def resolve_type(type, ns, file, line, variables: [])
      case type
      when RBS::Types::Bases::Bool then Types::BOOL
      when RBS::Types::Bases::Void then Types::VOID
      when RBS::Types::Variable
        raise Error.new(file.path, line, "a type out of the subset: #{type}") unless variables.include?(type.name)

        Types::Variable.new(type.name)
      when RBS::Types::Optional
        inner = resolve_type(type.type, ns, file, line, variables:)
        raise Error.new(file.path, line, "a type out of the subset: #{type} (nil of #{inner})") unless Types.optional_of?(inner)

        Types::Optional.new(inner)
      when RBS::Types::Alias then resolve_alias(type.name, ns, file, line)
      when RBS::Types::ClassInstance then resolve_class(type, ns, file, line, variables)
      else raise Error.new(file.path, line, "a type out of the subset: #{type}")
      end
    end

    def lookup(type_name, ns, table)
      *path, name = type_name.is_a?(::Array) ? type_name : [*type_name.namespace.path.map(&:to_s), type_name.name]
      key = table == :aliases ? name.to_sym : name.to_s
      starts = type_name.is_a?(RBS::TypeName) && type_name.namespace.absolute? ? [@top] : ns.nesting
      starts.each do |start|
        found = path.reduce(start) { |n, part| n&.children&.[](part) }
        value = found&.public_send(table)&.[](key)
        return value if value
      end
      nil
    end

    def lookup_namespace(names, ns)
      [*ns.nesting, @top].each do |start|
        found = names.reduce(start) { |n, part| n&.children&.[](part) }
        return found if found
      end
      nil
    end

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

    def resolve_class(type, ns, file, line, variables)
      args = type.args.map { resolve_type(it, ns, file, line, variables:) }
      case [type.name.to_s, args.size]
      in ['Array', 1] then Types::Array.new(args[0])
      in ['String', 0] then Types::STRING
      in ['Hash', 2] then Types::Map.new(*args).tap { @hashed << [it, file, line] }
      in ['Set', 1] then Types::Set.new(args[0]).tap { @hashed << [it, file, line] }
      in [_, 0]
        names = [*type.name.namespace.path.map(&:to_s), type.name.name.to_s]
        klass = lookup_namespace(names, ns)
        raise Error.new(file.path, line, "#{type} is Ruby only (@rbs skip)") if klass.is_a?(Namespace) && klass.skipped

        lookup(type.name, ns, :records) || (Types::Instance.new(klass) if klass&.class?) or
          raise Error.new(file.path, line, "unknown type: #{type}")
      else raise Error.new(file.path, line, "unknown type: #{type}")
      end
    end

    def annotation(decl, key) = decl.annotations.map(&:string).find { it.start_with?("#{key}:") }&.delete_prefix("#{key}:")&.strip

    def resolve_alias(type_name, ns, file, line)
      return Types::INTS.fetch(type_name.name) if type_name.namespace.empty? && Types::INTS.key?(type_name.name)

      begin
        decl = lookup(type_name, ns, :aliases)
      rescue CApi::Unsupported => e
        raise Error.new(file.path, line, e.message)
      end
      raise Error.new(file.path, line, "unknown type: #{type_name}") unless decl
      return decl unless decl.is_a?(::Array)

      @alias_types[decl] ||= alias_type(decl)
    end

    def alias_type(decl)
      ns, file, rbs, line = decl
      type = rbs.type
      name = "#{ns.name}::#{rbs.name.name}"
      c_base = "#{ns.c_prefix}_#{rbs.name.name}"
      doc = rbs.comment&.string.to_s.lines(chomp: true)
      case type
      when RBS::Types::Union
        return union_type(type, ns, file, line, name, c_base, doc) if type.types.all?(RBS::Types::ClassInstance)

        symbols = type.types.map do |member|
          unless member.is_a?(RBS::Types::Literal) && member.literal.is_a?(Symbol)
            raise Error.new(file.path, line, "a union of the subset is of symbols (an enum): #{type}")
          end

          member.literal
        end
        c_enum = annotation(rbs, 'kikyo:c_enum')
        return c_enum_type(c_enum, file, line, name, c_base, symbols, doc) if c_enum

        Types::Enum.new(name:, c: "#{c_base}_t", stem: c_base, prefix: c_base.upcase, symbols:, doc:)
      when RBS::Types::ClassInstance
        width = annotation(rbs, 'kikyo:bits') or return resolve_type(type, ns, file, line)
        raise Error.new(file.path, line, "a set of bits is an Integer (#{name})") unless type.name.to_s == 'Integer' && type.args.empty?
        raise Error.new(file.path, line, "the bits of #{name} are a positive number: %a{kikyo:bits: N}") unless width.match?(/\A[1-9]\d*\z/)

        Types::Bits.new(name:, c: "#{c_base}_t", stem: c_base, width: Integer(width), doc:)
      when RBS::Types::Tuple
        fields = annotation(rbs, 'kikyo:fields')&.split
        raise Error.new(file.path, line, "a tuple needs the names of its fields: %a{kikyo:fields: NAME...} (#{name})") unless fields&.size == type.types.size

        types = type.types.map { resolve_type(it, ns, file, line) }
        Types::Tuple.new(name:, c: "#{c_base}_t", stem: c_base, fields: fields.map(&:to_sym), types:, doc:)
      else resolve_type(type, ns, file, line)
      end
    end

    def union_type(type, ns, file, line, name, c_base, doc)
      variants = type.types.map do |member|
        record = resolve_type(member, ns, file, line)
        raise Error.new(file.path, line, "a union of the subset is of the classes of Data, not #{member}") unless record.is_a?(Types::Record) && record.data

        record
      end
      symbols = variants.map { Kikyo.snake(it.short_name).to_sym }
      raise Error.new(file.path, line, "the classes of the union #{name} have the same names") unless symbols.uniq.size == symbols.size
      raise Error.new(file.path, line, "a class of the union #{name} is named None (the tag of nil)") if symbols.include?(:none)

      tag_doc = ["The classes of the values of `#{c_base}_t` (`:none` for `nil`)."]
      tag = Types::Enum.new(name: "#{name} tag", c: "#{c_base}_tag_t", stem: "#{c_base}_tag", prefix: c_base.upcase,
                            symbols: [:none, *symbols], doc: tag_doc)
      Types::Union.new(name:, c: "#{c_base}_t", stem: c_base, variants:, tag:, doc:)
    end

    def namespace(names, parent)
      @namespaces[names.join('::')] ||= Namespace.new(names, parent).tap do |ns|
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
      kind = :exception if kind == :class && node.superclass && ns.names.size > ROOT.size
      raise Error.at(file.path, node, "#{ns.name} is a #{ns.kind}") if ns.kind && ns.kind != kind

      ns.kind = kind
      if skip
        ns.skipped = true
        return
      end
      return read_exception(file, ns, node, doc) if kind == :exception

      unless doc.empty? || ns.names.size <= ROOT.size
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

    def read_constant(file, ns, node, doc, skip)
      name = node.name.to_s
      return ns.constants[name] = Skipped.new(name:, namespace: ns, node:) if skip

      value = node.value
      if struct_new?(value)
        ns.records[name] = read_record(file, ns, name, value, doc, data: false)
      elsif data_define?(file, value)
        ns.records[name] = read_record(file, ns, name, value, doc, data: true)
      elsif (rbs = file.trailing_type(node))
        @pending << lambda do
          type = resolve_type(rbs, ns, file, node.location.start_line)
          case type
          when Types::Int, Types::Bits
            const_value = constant_bits(file, ns, value)
            fits = type.is_a?(Types::Int) ? type.include?(const_value..const_value) : const_value.between?(0, type.max)
            raise Error.at(file.path, node, "the value of #{name} is not of #{type}") unless fits
          when Types::Str
            raise Error.at(file.path, node, "the value of #{name} is a string literal") unless value.is_a?(Prism::StringNode)

            const_value = value.unescaped.b.freeze
          else
            raise Error.at(file.path, node, "a constant of the subset is an integer, a set of bits, a String or a Struct: #{name}")
          end
          ns.constants[name] = Constant.new(name:, namespace: ns, type:, value: const_value, doc:, node:)
        end
      else
        raise Error.at(file.path, node, "the constant #{name} needs its type: #: TYPE (or @rbs skip)")
      end
    end

    def constant_bits(file, ns, node)
      case node
      when Prism::IntegerNode then node.value
      when Prism::ParenthesesNode
        body = node.body
        raise Error.at(file.path, node, 'parentheses of a constant have an expression') unless body.is_a?(Prism::StatementsNode) && body.body.size == 1

        constant_bits(file, ns, body.body[0])
      when Prism::ConstantReadNode
        const = ns.constants[node.name.to_s]
        unless const.is_a?(Constant) && const.value.is_a?(Integer)
          raise Error.at(file.path, node, "#{node.name} is not a constant of an integer before it of the module")
        end

        const.value
      when Prism::CallNode
        args = node.arguments&.arguments || []
        unless %i[<< >> | & ^ + - *].include?(node.name) && node.receiver && args.size == 1 && !node.block
          raise Error.at(file.path, node, "an operation out of a constant: #{node.name}")
        end

        constant_bits(file, ns, node.receiver).public_send(node.name, constant_bits(file, ns, args[0]))
      else raise Error.at(file.path, node, "an expression out of a constant: #{node.type}")
      end
    end

    def struct_new?(node)
      node.is_a?(Prism::CallNode) && node.name == :new && node.receiver.is_a?(Prism::ConstantReadNode) &&
        node.receiver.name == :Struct && node.block.nil?
    end

    def data_define?(file, node)
      return false unless node.is_a?(Prism::CallNode) && node.name == :define && node.receiver.is_a?(Prism::ConstantReadNode) &&
                          node.receiver.name == :Data

      block = node.block
      return true if block.nil?

      body = statements(block.is_a?(Prism::BlockNode) ? block.body : nil)
      unless block.is_a?(Prism::BlockNode) && body.all?(Prism::DefNode)
        raise Error.at(file.path, node, 'the block of a Data of the subset has methods (which are Ruby only)')
      end

      true
    end

    def read_record(file, ns, name, node, doc, data:)
      members = node.arguments&.arguments || []
      fields = []
      types = []
      docs = []
      members.each do |member|
        raise Error.at(file.path, member, 'a member of a Struct is a symbol') unless member.is_a?(Prism::SymbolNode)

        rbs = file.trailing_type(member) or raise Error.at(file.path, member, "the member #{member.unescaped} needs its type: #: TYPE")
        fields << member.unescaped.to_sym
        types << rbs
        docs << (file.leading_block(member)&.then { file.doc_lines(it) } || [])
      end
      stem = "#{ns.c_prefix}_#{Kikyo.snake(name)}"
      record = Types::Record.new(name: "#{ns.name}::#{name}", c: "#{stem}_t", stem:, fields:, types: [], docs:, doc:,
                                 extern: false, data:)
      @pending << -> { types.each { record.types << resolve_type(it, ns, file, node.location.start_line) } }
      record
    end

    def read_method(file, ns, node, doc, annotations, skip, state)
      name = node.name
      if skip
        ns.methods[name] = Skipped.new(name:, namespace: ns, node:)
        return
      end

      kind =
        if node.receiver.is_a?(Prism::SelfNode) then :singleton
        elsif node.receiver then raise Error.at(file.path, node, 'a method of the subset is of self or of the module')
        elsif state.module_function then :module
        elsif ns.class? then :instance
        else raise Error.at(file.path, node, "a method of a module is a module_function: #{name}")
        end
      method_type, strings = method_type(file, node, annotations)
      stage = strings.include?('kikyo:stage')
      noarena = strings.include?('kikyo:noarena')
      private = state.private
      raise Error.at(file.path, node, "#{name} is defined twice") if ns.methods.key?(name)

      c_name = c_function_name(file, node, strings, method_type, kind, stage, noarena)
      unless c_name || method_type.type_params.empty?
        raise Error.at(file.path, node, "#{name} has type variables, which only a method of %a(kikyo:c: NAME) has")
      end

      ns.methods[name] = nil
      line = node.location.start_line
      @pending << lambda do
        typed = params(file, node, method_type)
        next ns.methods[name] = c_function(file, ns, node, c_name, method_type, typed) if c_name

        params = typed.map { |param, type| [param, resolve_type(type, ns, file, line)] }
        return_type = resolve_type(method_type.type.return_type, ns, file, line)
        return_type = Types::VOID if kind == :instance && name == :initialize
        ns.methods[name] = MethodDecl.new(name:, namespace: ns, kind:, params:, return_type:, node:, file:, doc:,
                                          private:).tap do |decl|
          decl.stage = stage
          decl.noarena = noarena
        end
      end
    end

    def c_function_name(file, node, strings, method_type, kind, stage, noarena)
      found = strings.grep(/\Akikyo:c:/)
      return nil if found.empty?

      name = found[0][/\Akikyo:c:\s*([a-z]\w*(?:\{\w+\}\w*)*)\z/, 1]
      raise Error.at(file.path, node, "the C of #{node.name} is one function: %a(kikyo:c: NAME)") unless found.size == 1 && name
      raise Error.at(file.path, node, "#{node.name} of %a(kikyo:c: #{name}) is a method of self or a module_function") if kind == :instance
      raise Error.at(file.path, node, "#{node.name} of %a(kikyo:c: #{name}) is not a stage") if stage
      raise Error.at(file.path, node, "#{node.name} of %a(kikyo:c: #{name}) is not %a{kikyo:noarena}") if noarena

      variables = method_type.type_params.map(&:name)
      unknown = name.scan(/\{(\w+)\}/).flatten.map(&:to_sym) - variables
      raise Error.at(file.path, node, "{#{unknown[0]}} of %a(kikyo:c: #{name}) is not a type variable of #{node.name}") unless unknown.empty?

      name
    end

    def c_function(file, ns, node, c_name, method_type, typed)
      line = node.location.start_line
      variables = method_type.type_params.map(&:name)
      params = typed.map { |param, type| [param, resolve_type(type, ns, file, line, variables:)] }
      return_type = resolve_type(method_type.type.return_type, ns, file, line, variables:)
      CFunctionMethod.new(name: node.name, namespace: ns, c_name:, params:, return_type:, unresolved: nil, node:)
    rescue Error => e
      unresolved = e.message.delete_prefix("#{e.path}:#{e.line}: ")
      CFunctionMethod.new(name: node.name, namespace: ns, c_name:, params: nil, return_type: nil, unresolved:, node:)
    end

    def method_type(file, node, annotations)
      types = annotations.grep(RBS::AST::Ruby::Annotations::ColonMethodTypeAnnotation)
      others = annotations - types
      raise Error.at(file.path, node, "an annotation out of the subset of a method: #{others.first.class.name.split('::').last}") unless others.empty?

      if types.empty?
        rbs = file.trailing_type(node)
        raise Error.at(file.path, node, "the method #{node.name} needs its type: #: (PARAMS) -> TYPE") unless rbs && node.parameters.nil?

        return [RBS::MethodType.new(type_params: [], type: RBS::Types::Function.empty(rbs), block: nil, location: nil), []]
      end
      raise Error.at(file.path, node, "the method #{node.name} has one type (no overloads)") if types.size > 1

      strings = types[0].annotations.map { it.string.strip }
      unknown = strings.reject { %w[kikyo:stage kikyo:noarena].include?(it) || it.start_with?('kikyo:c:') }
      raise Error.at(file.path, node, "an annotation out of the subset of a method: %a{#{unknown.first}}") unless unknown.empty?

      [types[0].method_type, strings]
    end

    def params(file, node, method_type)
      params = node.parameters
      others = params && [*params.optionals, params.rest, *params.posts, *params.keywords, params.keyword_rest, params.block]
      raise Error.at(file.path, node, "the parameters of #{node.name} are positional and required") if others&.any?
      raise Error.at(file.path, node, "a method of the subset takes no block: #{node.name}") if method_type.block

      names = params ? params.requireds.map(&:name) : []
      function = method_type.type
      unless function.optional_positionals.empty? && function.rest_positionals.nil? && function.trailing_positionals.empty? &&
             function.required_keywords.empty? && function.optional_keywords.empty? && function.rest_keywords.nil?
        raise Error.at(file.path, node, "the type of #{node.name} has positional and required parameters")
      end

      types = function.required_positionals
      raise Error.at(file.path, node, "the type of #{node.name} has #{types.size} parameters for #{names.size}") unless types.size == names.size

      names.zip(types).map do |name, param|
        raise Error.at(file.path, node, "the parameter #{param.name} of the type of #{node.name} is #{name}") if param.name && param.name != name

        [name, param.type]
      end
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

    def read_blocks(file)
      file.comments.blocks.each do |block|
        next unless block.leading?

        if file.signature?(block)
          read_signature(file, block)
        elsif block.comments.any? { it.location.slice.match?(/\A#\s*@rbs\s+@/) }
          ns = namespace_at(file, block.start_line)
          annotations, = file.annotations(block)
          annotations.each do |annotation|
            unless annotation.is_a?(RBS::AST::Ruby::Annotations::InstanceVariableAnnotation)
              raise Error.new(file.path, block.start_line, 'a block of the instance variables has only @rbs @NAME: TYPE')
            end

            add_field(file, ns, annotation.ivar_name.to_s.delete_prefix('@').to_sym, annotation.type, [],
                      annotation.location.start_line)
          end
        end
      end
    end

    def read_signature(file, block)
      ns = namespace_at(file, block.start_line)
      lines = block.comments.drop(1).map { it.location.slice.delete_prefix('#') }
      indent = lines.reject { it.strip.empty? }.map { it[/\A */].size }.min || 0
      text = lines.map { it[indent..] || '' }.join("\n")
      begin
        _, _, decls = RBS::Parser.parse_signature(text)
      rescue RBS::ParsingError => e
        raise Error.new(file.path, block.start_line + e.location.start_line, "a syntax error of the RBS: #{e.message}")
      end
      decls.each do |decl|
        line = block.start_line + decl.location.start_line
        raise Error.new(file.path, line, 'an @rbs! block of the subset declares types (type NAME = TYPE)') unless decl.is_a?(RBS::AST::Declarations::TypeAlias)
        raise Error.new(file.path, line, 'a generic type is out of the subset') unless decl.type_params.empty?

        unknown = decl.annotations.map(&:string).reject { it.start_with?('kikyo:bits:', 'kikyo:fields:', 'kikyo:c_enum:') }
        raise Error.new(file.path, line, "an annotation out of the subset of a type: %a{#{unknown.first}}") unless unknown.empty?

        ns.aliases[decl.name.name] = [ns, file, decl, line]
      end
    end

    def namespace_at(file, line)
      found = @top
      visit = lambda do |node, ns|
        statements(node).each do |child|
          next unless child.is_a?(Prism::ModuleNode) || child.is_a?(Prism::ClassNode)
          next unless child.location.start_line < line && line < child.location.end_line

          inner = @namespaces[[*ns.names, child.constant_path.name.to_s].join('::')]
          found = inner
          visit.call(child.body, inner)
        end
      end
      visit.call(file.prism.value.statements, @top)
      raise Error.new(file.path, line, 'a block of the annotations out of the modules') if found == @top

      found
    end
  end
end
