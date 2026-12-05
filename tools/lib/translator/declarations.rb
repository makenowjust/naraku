# frozen_string_literal: true

require 'prism'
require 'rbs'

require_relative 'error'
require_relative 'types'

module Translator
  # A Ruby file to translate: its source, the tree of Prism, and the blocks
  # of comments associated with the nodes (by the rbs gem, as for inline
  # RBS).
  class SourceFile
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

    # The block of comments on the lines just before `node` (or `nil`).
    def leading_block(node) = @comments.leading_block(node)&.block

    # The block of comments at the end of the last line of `node` (or `nil`).
    def trailing_block(node) = @comments.trailing_block(node)&.block

    # The type of the trailing annotation `#: TYPE` of `node` (an RBS type),
    # or `nil` without one.
    def trailing_type(node)
      block = trailing_block(node) or return nil
      annotation = block.trailing_annotation([])
      case annotation
      when RBS::AST::Ruby::Annotations::NodeTypeAssertion then annotation.type
      when RBS::AST::Ruby::CommentBlock::AnnotationSyntaxError
        raise Error.new(path, block.start_line, "a syntax error of the annotation: #{annotation.error.message}")
      end
    end

    # The annotations of the leading block of `node`: `[annotations, doc]`,
    # where `doc` is the text of its comments before them (the lines of the
    # documentation).
    def leading_annotations(node)
      block = leading_block(node)
      return [[], []] if block.nil? || signature?(block)

      annotations(block)
    end

    # Whether the block of comments is a block of RBS (`@rbs!`), which
    # `Program` reads apart from the nodes.
    def signature?(block) = block.comments.first.location.slice.match?(/\A#\s*@rbs!\s*\z/)

    def annotations(block)
      found = []
      block.each_paragraph([]) do |paragraph|
        case paragraph
        when RBS::AST::Ruby::CommentBlock::AnnotationSyntaxError
          raise Error.new(path, paragraph.location.start_line, "a syntax error of the annotation: #{paragraph.error.message}")
        when RBS::Location then nil
        else found << paragraph
        end
      end
      [found, doc_lines(block)]
    end

    # The lines of the text of the comments of `block` before the first
    # annotation, without the blank lines at the end.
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

  # A module or a class of the translated Ruby. `Naraku` and
  # `Naraku::Compiler` (the root) only hold the others (and the types of
  # their `@rbs!` blocks).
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

    def name = names.join('::')
    def class? = kind == :class

    # The part of the C names of its declarations (`ink_class_set`): `ink`
    # and the names below `Naraku::Compiler`, in snake case.
    def c_prefix = ['ink', *names.drop(Program::ROOT.size).map { Translator.snake(it) }].join('_')

    # The C struct of the instance variables of a class.
    def c_struct = "#{c_prefix}_t"

    # The namespaces from this one out to the top (for the lookup of a
    # constant or a type, as Ruby looks up constants).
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

  # A constant of a translated module: an integer of a type.
  Constant = Data.define(:name, :namespace, :type, :value, :doc, :node) do
    def c = "#{namespace.c_prefix.upcase}_#{name}"
  end

  # An instance variable of a translated class (a field of its C struct).
  Field = Data.define(:name, :type, :doc, :line)

  # A method of a translated module or class: `kind` is `:module` (of
  # `module_function`), `:singleton` (`def self.x`) or `:instance`.
  class MethodDecl
    attr_reader :name, :namespace, :kind, :params, :return_type, :node, :file, :doc
    # `fallible`: whether it may fail (`Checker#mark_calls`); `uses_self`:
    # whether an instance method reads or writes its instance variables,
    # also by the methods it calls (otherwise its C function takes no
    # `self`).
    attr_accessor :private, :fallible, :uses_self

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
    end

    def instance? = kind == :instance
    def initializer? = instance? && name == :initialize

    def c_name
      base = initializer? ? 'init' : Translator.snake(name.to_s.delete_suffix('?').delete_suffix('!'))
      "#{namespace.c_prefix}_#{base}"
    end

    def to_s = "#{namespace.name}#{instance? ? '#' : '.'}#{name}"
  end

  # A declaration that the translator skips (`@rbs skip`): Ruby only.
  Skipped = Data.define(:name, :namespace, :node)

  def self.snake(name) = name.gsub(/([a-z\d])([A-Z])/, '\1_\2').gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2').downcase

  # The declarations of the translated files: the namespaces, with their
  # types, constants, structs and methods (the bodies are checked by
  # `Checker`).
  class Program
    # The namespace of the compiler, under which the names of C begin.
    ROOT = %w[Naraku Compiler].freeze

    PRELUDE = File.expand_path('prelude.rbs', __dir__)

    # Whether `module_function` and `private` are in effect in the body of a
    # module or a class.
    State = Struct.new(:module_function, :private)

    attr_reader :files, :namespaces, :top

    # The program of the files `paths` (with their sources in `sources`, or
    # read).
    def initialize(paths, sources: {})
      @top = Namespace.new([], nil)
      @top.kind = :module
      @namespaces = {}
      @prelude = read_prelude
      @alias_types = {}
      @files = paths.map { SourceFile.new(it, sources.fetch(it) { File.read(it) }) }
      # The types are resolved after all the files are read, as a type may
      # be declared after its use, or in another file.
      @pending = []
      @files.each { read_file(it) }
      resolve_pending
    end

    # The namespaces that have methods or declarations of their own.
    def each_namespace(&) = @namespaces.each_value(&)

    def methods = @namespaces.values.flat_map { it.methods.values.grep(MethodDecl) }

    # The type of an RBS type written in `ns`.
    def resolve_type(type, ns, file, line)
      case type
      when RBS::Types::Bases::Bool then Types::BOOL
      when RBS::Types::Bases::Void then Types::VOID
      when RBS::Types::Alias then resolve_alias(type.name, ns, file, line)
      when RBS::Types::ClassInstance
        if type.name.to_s == 'Array' && type.args.size == 1
          Types::Array.new(resolve_type(type.args[0], ns, file, line))
        elsif type.args.empty? && (record = lookup(type.name, ns, :records))
          record
        else
          raise Error.new(file.path, line, "unknown type: #{type}")
        end
      else raise Error.new(file.path, line, "a type out of the subset: #{type}")
      end
    end

    # Looks up the name of a constant, type or method (a TypeName of RBS, or
    # an Array of names) from `ns`, in the table `table` of the namespaces.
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

    # The namespace of the names `names` (a constant path) from `ns`.
    def lookup_namespace(names, ns)
      ns.nesting.each do |start|
        found = names.reduce(start) { |n, part| n&.children&.[](part) }
        return found if found
      end
      nil
    end

    private

    def read_prelude
      _, _, decls = RBS::Parser.parse_signature(File.read(PRELUDE))
      decls.to_h { [it.name.name, it] }
    end

    def resolve_alias(type_name, ns, file, line)
      if type_name.namespace.empty? && @prelude.key?(type_name.name)
        name = type_name.name
        return Types::INTS[name] || (name == :error_code ? Types::ERROR_CODE : raise(Error.new(file.path, line, "unknown type #{name}")))
      end
      decl = lookup(type_name, ns, :aliases) or raise Error.new(file.path, line, "unknown type: #{type_name}")
      @alias_types[decl] ||= alias_type(decl)
    end

    # The type of a declared alias: an enum, a tuple, or another type.
    def alias_type(decl)
      ns, file, rbs, line = decl
      type = rbs.type
      name = "#{ns.name}::#{rbs.name.name}"
      c_base = "#{ns.c_prefix}_#{rbs.name.name}"
      doc = rbs.comment&.string.to_s.lines(chomp: true)
      case type
      when RBS::Types::Union
        symbols = type.types.map do |member|
          unless member.is_a?(RBS::Types::Literal) && member.literal.is_a?(Symbol)
            raise Error.new(file.path, line, "a union of the subset is of symbols (an enum): #{type}")
          end

          member.literal
        end
        Types::Enum.new(name:, c: "#{c_base}_t", prefix: c_base.upcase, symbols:, doc:)
      when RBS::Types::Tuple
        fields = rbs.annotations.map(&:string).grep(/\Afields:/).first&.delete_prefix('fields:')&.split
        raise Error.new(file.path, line, "a tuple needs the names of its fields: %a{fields: NAME...} (#{name})") unless fields&.size == type.types.size

        types = type.types.map { resolve_type(it, ns, file, line) }
        Types::Tuple.new(name:, c: "#{c_base}_t", fields: fields.map(&:to_sym), types:, doc:)
      else resolve_type(type, ns, file, line)
      end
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

    # Resolves the types of the declarations, in the order of the files.
    def resolve_pending
      @pending.each(&:call)
      @namespaces.each_value do |ns|
        ns.fields.transform_values! do |field|
          rbs, file = field.type
          field.with(type: resolve_type(rbs, ns, file, field.line))
        end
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
      when Prism::ModuleNode, Prism::ClassNode then read_namespace(file, ns, node, doc, skip)
      when Prism::ConstantWriteNode then read_constant(file, ns, node, doc, skip)
      when Prism::DefNode then read_method(file, ns, node, doc, annotations, skip, state)
      when Prism::CallNode then read_call(file, ns, node, doc, state)
      else raise Error.at(file.path, node, "a statement out of the subset in a module or a class: #{node.type}")
      end
    end

    def read_namespace(file, parent, node, doc, skip)
      raise Error.at(file.path, node, 'the name of a module or a class is a constant (not a path)') unless node.constant_path.is_a?(Prism::ConstantReadNode)

      ns = namespace([*(parent == @top ? [] : parent.names), node.constant_path.name.to_s], parent == @top ? nil : parent)
      kind = node.is_a?(Prism::ClassNode) ? :class : :module
      raise Error.at(file.path, node, "#{ns.name} is a #{ns.kind}") if ns.kind && ns.kind != kind

      ns.kind = kind
      if skip
        ns.skipped = true
        return
      end
      if node.is_a?(Prism::ClassNode) && node.superclass && !ns.names.size.between?(0, ROOT.size)
        raise Error.at(file.path, node, 'a translated class has no superclass')
      end

      unless doc.empty? || ns.names.size <= ROOT.size
        ns.doc = doc
        ns.file = file
        ns.node = node
      end
      state = State.new
      statements(node.body).each { read_statement(file, ns, it, state) }
    end

    def read_constant(file, ns, node, doc, skip)
      name = node.name.to_s
      return ns.constants[name] = Skipped.new(name:, namespace: ns, node:) if skip

      value = node.value
      if struct_new?(value)
        ns.records[name] = read_record(file, ns, name, value, doc)
      elsif value.is_a?(Prism::IntegerNode)
        rbs = file.trailing_type(node) or raise Error.at(file.path, node, "the constant #{name} needs its type: #: TYPE")
        @pending << lambda do
          type = resolve_type(rbs, ns, file, node.location.start_line)
          raise Error.at(file.path, node, "the value of #{name} is not of #{type}") unless type.is_a?(Types::Int) && type.include?(value.value..value.value)

          ns.constants[name] = Constant.new(name:, namespace: ns, type:, value: value.value, doc:, node:)
        end
      else
        raise Error.at(file.path, node, "a constant of the subset is an integer or a Struct (or @rbs skip): #{name}")
      end
    end

    def struct_new?(node)
      node.is_a?(Prism::CallNode) && node.name == :new && node.receiver.is_a?(Prism::ConstantReadNode) &&
        node.receiver.name == :Struct && node.block.nil?
    end

    # A Struct whose members have the types of their trailing annotations.
    def read_record(file, ns, name, node, doc)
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
      record = Types::Record.new(name: "#{ns.name}::#{name}", c: "#{ns.c_prefix}_#{Translator.snake(name)}_t",
                                 fields:, types: [], docs:, doc:)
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
      method_type = method_type(file, node, annotations)
      private = state.private
      raise Error.at(file.path, node, "#{name} is defined twice") if ns.methods.key?(name)

      ns.methods[name] = nil
      @pending << lambda do
        params = params(file, ns, node, method_type)
        return_type = resolve_type(method_type.type.return_type, ns, file, node.location.start_line)
        return_type = Types::VOID if kind == :instance && name == :initialize
        ns.methods[name] = MethodDecl.new(name:, namespace: ns, kind:, params:, return_type:, node:, file:, doc:,
                                          private:)
      end
    end

    def method_type(file, node, annotations)
      types = annotations.grep(RBS::AST::Ruby::Annotations::ColonMethodTypeAnnotation)
      others = annotations - types
      raise Error.at(file.path, node, "an annotation out of the subset of a method: #{others.first.class.name.split('::').last}") unless others.empty?

      if types.empty?
        rbs = file.trailing_type(node)
        raise Error.at(file.path, node, "the method #{node.name} needs its type: #: (PARAMS) -> TYPE") unless rbs && node.parameters.nil?

        return RBS::MethodType.new(type_params: [], type: RBS::Types::Function.empty(rbs), block: nil, location: nil)
      end
      raise Error.at(file.path, node, "the method #{node.name} has one type (no overloads)") if types.size > 1

      types[0].method_type
    end

    def params(file, ns, node, method_type)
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

        [name, resolve_type(param.type, ns, file, node.location.start_line)]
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
      if node.receiver.nil? && node.name == :attr_reader && node.block.nil?
        rbs = file.trailing_type(node)
        node.arguments.arguments.each do |arg|
          raise Error.at(file.path, arg, 'an attribute is named by a symbol') unless arg.is_a?(Prism::SymbolNode)
          raise Error.at(file.path, node, "the attribute #{arg.unescaped} needs its type: #: TYPE") unless rbs

          add_field(file, ns, arg.unescaped.to_sym, rbs, doc, node.location.start_line)
        end
        return
      end
      raise Error.at(file.path, node, "a call out of the subset in a module or a class: #{node.name}")
    end

    def add_field(file, ns, name, rbs, doc, line)
      raise Error.new(file.path, line, "instance variables are of a class: @#{name}") unless ns.class?
      raise Error.new(file.path, line, "@#{name} is declared twice") if ns.fields.key?(name)

      ns.fields[name] = Field.new(name:, type: [rbs, file], doc:, line:)
    end

    # The blocks of comments that are not of a node: `@rbs!` (types) and
    # `@rbs @ivar: TYPE` (instance variables), in the namespace of the
    # module or the class around them.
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

    # The RBS of an `@rbs!` block: its lines after the first, without the
    # `#` and their common indentation.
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

        ns.aliases[decl.name.name] = [ns, file, decl, line]
      end
    end

    # The innermost translated namespace whose body has the line.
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
