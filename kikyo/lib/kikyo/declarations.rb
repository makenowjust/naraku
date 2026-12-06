# frozen_string_literal: true

require 'prism'
require 'rbs'

require_relative 'c_api'
require_relative 'error'
require_relative 'headers'
require_relative 'types'

module Kikyo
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

    # The exception class that an exception class inherits, nil for
    # `StandardError`.
    attr_accessor :superclass

    def name = names.join('::')
    def class? = kind == :class

    # Whether it is an exception class (`class Unsupported < StandardError;
    # end`), whose `raise` returns its error code (`c_code`).
    def exception? = kind == :exception

    # The error code of an exception class in C (`INK_AUTOMATON_UNSUPPORTED`).
    def c_code = c_prefix.upcase

    # Whether an exception class is `other` or inherits it.
    def subclass_of?(other) = equal?(other) || (!superclass.nil? && superclass.subclass_of?(other))

    # The part of the C names of its declarations (`ink_class_set`): `ink`
    # and the names below `Naraku::Compiler`, in snake case.
    def c_prefix
      below = names.first(Program::ROOT.size) == Program::ROOT ? names.drop(Program::ROOT.size) : names.drop(1)
      ['ink', *below.map { Kikyo.snake(it) }].join('_')
    end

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

  # An instance variable of a translated class (a field of its C struct);
  # `reader`: whether `attr_reader` declares it, which the other translated
  # methods read.
  Field = Data.define(:name, :type, :doc, :line, :reader, :writer)

  # A method of a translated module or class: `kind` is `:module` (of
  # `module_function`), `:singleton` (`def self.x`) or `:instance`.
  class MethodDecl
    attr_reader :name, :namespace, :kind, :params, :return_type, :node, :file, :doc
    # `fallible`: whether it may fail (`Checker#mark_calls`); `uses_self`:
    # whether an instance method reads or writes its instance variables,
    # also by the methods it calls (otherwise its C function takes no
    # `self`); `exceptions`: the exception classes that it may raise, also
    # by the methods it calls, and does not rescue (`CallGraph.mark`);
    # `stage`: whether it is a stage of the compilation (`%a{stage}`), which
    # runs in an arena of its own, its result copied out of it (`Stages`);
    # `c_errors`: whether it may raise `Naraku::C::Error` (it calls a function
    # of the C API that returns an error code, but that of `rescue
    # Naraku::C::Error`, or raises it, also through the methods it calls).
    attr_accessor :private, :fallible, :uses_self, :exceptions, :stage, :c_errors

    # The method whose statements before `rescue` of exception classes this
    # one has (a function of C of its own, `Checker#rescued_classes`), or
    # nil.
    attr_accessor :body_of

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
      @body_of = nil
    end

    # Whether the type `type` (an annotation `#: (PARAMS) -> TYPE`) of the
    # method `node` is of a stage (`%a{stage}`, the only annotation of it).
    def self.stage?(file, node, type)
      unknown = type.annotations.map(&:string) - ['stage']
      raise Error.at(file.path, node, "an annotation out of the subset of a method: %a{#{unknown.first}}") unless unknown.empty?

      !type.annotations.empty?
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

  # A declaration that Kikyo skips (`@rbs skip`): Ruby only.
  Skipped = Data.define(:name, :namespace, :node)

  def self.snake(name) = name.gsub(/([a-z\d])([A-Z])/, '\1_\2').gsub(/([A-Z]+)([A-Z][a-z])/, '\1_\2').downcase

  # The declarations of the translated files: the namespaces, with their
  # types, constants, structs and methods (the bodies are checked by
  # `Checker`).
  class Program
    # The namespace of the compiler, under which the names of C begin.
    ROOT = %w[Naraku Compiler].freeze

    # The namespaces of the C API in `Naraku` (`CApi`), and the prefixes of
    # their C names.
    C_API = { 'C' => 'nk', 'Internal' => 'ink' }.freeze

    # Whether `module_function` and `private` are in effect in the body of a
    # module or a class.
    State = Struct.new(:module_function, :private)

    attr_reader :files, :namespaces, :top

    # The types of the C API (`CApi::Mapping`).
    attr_reader :c_api

    # The exception classes of the translated files, in their order: the
    # error code of each is `INK_COMPILER_EXCEPTIONS` (of
    # naraku/internal/compiler_runtime.h) and its index.
    attr_reader :exceptions

    # The program of the files `paths` (with their sources in `sources`, or
    # read).
    def initialize(paths, sources: {})
      @top = Namespace.new([], nil)
      @top.kind = :module
      @namespaces = {}
      @exceptions = []
      @alias_types = {}
      # The types are resolved after all the files are read, as a type may
      # be declared after its use, or in another file.
      @pending = []
      # The Hash and Set types, whose keys are checked when all the types are
      # resolved: `[type, file, line]`.
      @hashed = []
      @files = paths.map { SourceFile.new(it, sources.fetch(it) { File.read(it) }) }
      @c_api = CApi::Mapping.new(Headers.default, referenced: @files.flat_map { c_api_names(it.prism.value) }.uniq)
      naraku = namespace(%w[Naraku], nil)
      naraku.kind = :module
      C_API.each { |name, prefix| naraku.children[name] = CApi.new([*naraku.names, name], naraku, prefix, @c_api) }
      @files.each { read_file(it) }
      resolve_pending
    end

    # The namespaces that have methods or declarations of their own.
    def each_namespace(&) = @namespaces.each_value(&)

    # The translated methods.
    def methods = @namespaces.values.flat_map { it.methods.values.grep(MethodDecl) }

    # The type of an RBS type written in `ns`.
    def resolve_type(type, ns, file, line)
      case type
      when RBS::Types::Bases::Bool then Types::BOOL
      when RBS::Types::Bases::Void then Types::VOID
      when RBS::Types::Optional
        inner = resolve_type(type.type, ns, file, line)
        raise Error.new(file.path, line, "a type out of the subset: #{type} (nil of #{inner})") unless Types.optional_of?(inner)

        Types::Optional.new(inner)
      when RBS::Types::Alias then resolve_alias(type.name, ns, file, line)
      when RBS::Types::ClassInstance then resolve_class(type, ns, file, line)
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

    # The namespace of the names `names` (a constant path) from `ns`, as Ruby
    # finds it: from the modules around `ns`, and then from the top
    # (`Naraku::C`).
    def lookup_namespace(names, ns)
      [*ns.nesting, @top].each do |start|
        found = names.reduce(start) { |n, part| n&.children&.[](part) }
        return found if found
      end
      nil
    end

    private

    # The C names of the constants of the C API that the Ruby of `node` writes
    # (`NK_NAME` of `C::NAME`, `INK_NAME` of `Internal::NAME`).
    def c_api_names(node)
      found = []
      visit = lambda do |n|
        if n.is_a?(Prism::ConstantPathNode) && n.parent && (prefix = C_API[n.parent.slice.split('::').last])
          found << "#{prefix.upcase}_#{n.name}"
        end
        n.compact_child_nodes.each { visit.call(it) }
      end
      visit.call(node)
      found
    end

    # An Array, a Hash or a Set, a String, a Struct, an object of the C API,
    # or a translated class (its instance).
    def resolve_class(type, ns, file, line)
      args = type.args.map { resolve_type(it, ns, file, line) }
      case [type.name.to_s, args.size]
      in ['Array', 1] then Types::Array.new(args[0])
      in ['String', 0] then Types::STRING
      in ['Hash', 2] then Types::Map.new(*args).tap { @hashed << [it, file, line] }
      in ['Set', 1] then Types::Set.new(args[0]).tap { @hashed << [it, file, line] }
      in [_, 0]
        names = [*type.name.namespace.path.map(&:to_s), type.name.name.to_s]
        klass = lookup_namespace(names, ns)
        lookup(type.name, ns, :records) || (Types::Instance.new(klass) if klass&.class? && !klass.skipped) or
          raise Error.new(file.path, line, "unknown type: #{type}")
      else raise Error.new(file.path, line, "unknown type: #{type}")
      end
    end

    # The value of the annotation `%a{KEY: VALUE}` of an RBS declaration, or
    # nil.
    def annotation(decl, key) = decl.annotations.map(&:string).find { it.start_with?("#{key}:") }&.delete_prefix("#{key}:")&.strip

    # The type of an alias: an integer of Kikyo (`u32`), a type of the C API
    # (`C::case_fold_t`), or a type of the `@rbs!` blocks.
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

    # The type of a declared alias: an enum, a tuple, or another type.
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
        Types::Enum.new(name:, c: "#{c_base}_t", stem: c_base, prefix: c_base.upcase, symbols:, doc:)
      when RBS::Types::ClassInstance
        width = annotation(rbs, 'bits') or return resolve_type(type, ns, file, line)
        raise Error.new(file.path, line, "a set of bits is an Integer (#{name})") unless type.name.to_s == 'Integer' && type.args.empty?
        raise Error.new(file.path, line, "the bits of #{name} are a positive number: %a{bits: N}") unless width.match?(/\A[1-9]\d*\z/)

        Types::Bits.new(name:, c: "#{c_base}_t", stem: c_base, width: Integer(width), doc:)
      when RBS::Types::Tuple
        fields = annotation(rbs, 'fields')&.split
        raise Error.new(file.path, line, "a tuple needs the names of its fields: %a{fields: NAME...} (#{name})") unless fields&.size == type.types.size

        types = type.types.map { resolve_type(it, ns, file, line) }
        Types::Tuple.new(name:, c: "#{c_base}_t", stem: c_base, fields: fields.map(&:to_sym), types:, doc:)
      else resolve_type(type, ns, file, line)
      end
    end

    # A union of the classes of Data: their values, tagged by their classes.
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

    # Resolves the types of the declarations, in the order of the files.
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
      kind = node.is_a?(Prism::ModuleNode) ? :module : :class
      # A translated class with a superclass is an exception class.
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

    # An exception class: a class without a body whose superclass is
    # `StandardError` or an exception class before it.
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

    # The value of a constant of an integer or of a set of bits: an
    # expression of integer literals, the constants before it in the module,
    # and `<< >> | & ^ + - *`.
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

    # `Data.define(...)`, with a block of methods, which are Ruby only (as
    # `kind` of the operations of the IR).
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

    # A Struct (or a Data, `data`) whose members have the types of their
    # trailing annotations.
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
      method_type, stage = method_type(file, node, annotations)
      private = state.private
      raise Error.at(file.path, node, "#{name} is defined twice") if ns.methods.key?(name)

      ns.methods[name] = nil
      @pending << lambda do
        params = params(file, ns, node, method_type)
        return_type = resolve_type(method_type.type.return_type, ns, file, node.location.start_line)
        return_type = Types::VOID if kind == :instance && name == :initialize
        ns.methods[name] = MethodDecl.new(name:, namespace: ns, kind:, params:, return_type:, node:, file:, doc:,
                                          private:).tap { it.stage = stage }
      end
    end

    # The type of a method, and whether it is a stage of the compilation
    # (`#: %a{stage} (PARAMS) -> TYPE`, the only annotation of a method type).
    def method_type(file, node, annotations)
      types = annotations.grep(RBS::AST::Ruby::Annotations::ColonMethodTypeAnnotation)
      others = annotations - types
      raise Error.at(file.path, node, "an annotation out of the subset of a method: #{others.first.class.name.split('::').last}") unless others.empty?

      if types.empty?
        rbs = file.trailing_type(node)
        raise Error.at(file.path, node, "the method #{node.name} needs its type: #: (PARAMS) -> TYPE") unless rbs && node.parameters.nil?

        return [RBS::MethodType.new(type_params: [], type: RBS::Types::Function.empty(rbs), block: nil, location: nil), false]
      end
      raise Error.at(file.path, node, "the method #{node.name} has one type (no overloads)") if types.size > 1

      [types[0].method_type, MethodDecl.stage?(file, node, types[0])]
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
      # An attribute that the other translated methods read, and, of
      # `attr_accessor`, write.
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
