# frozen_string_literal: true

require 'prism'
require 'rbs'

require_relative '../generated_files'
require_relative 'api_doc'

module Generators
  # The documentation of the API of the Ruby extension, from its sources in C
  # and in Ruby. A form in C that is not read is an error. The output is the
  # text of the sources, not what Prism prints, so that it does not depend on
  # the version of Prism.
  module RubyApiDoc
    NOTICE = GeneratedFiles.notice(__FILE__)
    ROOT = GeneratedFiles::ROOT
    C_SOURCES = 'ext/naraku/{*.c,*_bindings.h}'
    RUBY_SOURCES = 'lib/**/*.rb'
    HEADERS = 'include/**/*.h'
    C_API = 'Naraku::C'
    # It is of `nk_error_t`, an enumeration of the codes, not a type of data of C.
    CLASS_OF_RUBY_IN_C_API = 'Error'

    CONVENTIONS = <<~MARKDOWN
      The descriptions are the comments of the sources, and the types are
      inline RBS:

      - In Ruby (`lib/`): the comment just before a `def`, an `attr_reader`
        (for all its names), a constant, a `class` or a `module`, with no
        empty line between them.
      - The type of a method is its `#: METHOD-TYPE` or its `@rbs`
        annotations, and the type of an attribute is the `#: TYPE` after it.
      - A member of a `Data.define` or of a `Struct.new` is on a line of its
        own with its type after it (`:name, #: TYPE`), and its description
        is the comment just before it.
      - A method or an attribute that C defines in a class that Ruby reopens,
        and a type of a class, is declared in the class by a comment of its
        own: its description and the line `@rbs!` with the indented
        declarations in RBS after it.
      - `@defgroup ID TITLE`, in the comment of a class or a module, declares
        a group of its page; the lines after it are the introduction of the
        group. `@group ID` puts the definition of the comment in the group,
        and in the comment of a class or a module, it puts there the
        definitions that are not put in another group.
      - A constant of a module or a class (as `Error = C::Error`) is another
        name of it, described by its comment as a constant; a `class` or a
        `module` of that name reopens the one that it names, whose page has
        the definitions of both.
      - A method whose name begins with `_`, a private one, and anything with
        `@nodoc` in its comment are not documented.
      - The constants that a module takes from another one, by
        `MODULE.constants.grep(/\\APREFIX/).each { const_set(...) }` (by their
        names without the prefix) or by
        `MODULE.constants.each { const_set(...) }` (all of them, by their
        names), are described together, by the comment before it.
      - A name of the C API in backticks (as `` `nk_encoding_fold` ``) becomes
        a link to its documentation.

      A documented method, attribute or member without a type, a type that is
      not RBS, a documented definition in no group, and a group that is not
      declared are errors. `Naraku::C` has the types and the groups of the C
      API that it binds.
    MARKDOWN

    # `c_names` are the identifiers in the function in C of a method; `calls`
    # are the methods that a method in Ruby calls on a constant. `types` are
    # the method types in RBS, or the type of an attribute. `groups` are the
    # groups that the comment of a constant declares.
    Entry = Struct.new(:kind, :name, :types, :parameters, :arity, :code, :doc, :group, :groups, :file, :line, :origin,
                       :visibility, :nodoc, :c_names, :calls, :family, keyword_init: true) do
      def public? = visibility == :public && !nodoc && !name.start_with?('_')
    end

    # The constants of a definer in C, or the ones taken from the module `source`.
    Family = Struct.new(:definer, :doc, :group, :file, :uses, :source, :prefix, keyword_init: true)

    Group = Struct.new(:id, :title, :intro, keyword_init: true)

    # The first of `files` is the one that defines it first.
    Namespace = Struct.new(:path, :kind, :superclass, :doc, :files, :definitions, :nodoc, :hidden, :groups, :group, :line,
                           keyword_init: true) do
      def name = path.split('::').last

      def public_entries(kind) = definitions.values.select { it.kind == kind && it.public? }.sort_by(&:name)

      def constants = public_entries(:constant)

      def class_methods = public_entries(:class_method)

      def instance_methods = public_entries(:instance_method)

      def types = public_entries(:type)

      def public_entries_of_all_kinds = [*constants, *types, *class_methods, *instance_methods]

      def describe(comment)
        self.doc ||= comment.text
        self.nodoc ||= comment.nodoc
        self.group ||= comment.group
        comment.groups.each do |group|
          raise NotImplementedError, "#{path}: the group `#{group.id}` is declared twice" if groups.any? { it.id == group.id }

          groups << group
        end
      end
    end

    # `groups` are the declared groups; `group` is the group of the definition.
    Comment = Struct.new(:text, :group, :groups, :nodoc)

    # The methods that are private whatever `private` says.
    PRIVATE_NAMES = %w[initialize initialize_copy initialize_clone initialize_dup respond_to_missing?].freeze

    module_function

    # ---- Comments

    TAG = /\A@(\S+)(?:\s+(.*))?\z/

    # `lines` are without `#`. An annotation of inline RBS (`@rbs ...`,
    # `: ...`) or of Kikyo (`@kikyo ...`) with its indented lines after it is
    # not the description.
    def parse_comment(lines, where = nil)
      lines = lines.map(&:rstrip)
      text = []
      comment = Comment.new(nil, nil, [], false)
      until lines.empty?
        line = lines.shift
        stripped = line.strip
        tag, value = TAG.match(stripped)&.captures
        if line.start_with?(':') || tag&.start_with?('rbs') || tag == 'kikyo'
          indent = line[/\A */].size
          lines.shift while lines.first && !lines.first.strip.empty? && lines.first[/\A */].size > indent
        elsif tag == 'group'
          comment.group = value.to_s.strip
        elsif tag == 'defgroup'
          id, title = value.to_s.strip.split(/\s+/, 2)
          raise NotImplementedError, "#{where}: a @defgroup without an id or a title" unless id && title

          intro = []
          intro << lines.shift while lines.first && !lines.first.strip.empty? && !lines.first.strip.start_with?('@')
          comment.groups << Group.new(id:, title:, intro: dedent(intro))
        elsif tag == 'nodoc'
          comment.nodoc = true
        elsif tag
          raise NotImplementedError, "#{where}: an unknown tag `@#{tag}`"
        else
          text << line
        end
      end
      comment.text = dedent(text)
      comment
    end

    def dedent(lines)
      lines = lines.dup
      lines.shift while lines.first&.strip&.empty?
      lines.pop while lines.last&.strip&.empty?
      return nil if lines.empty?

      indent = lines.reject(&:empty?).map { it[/\A */].size }.min
      lines.map { it[indent..] || '' }.join("\n")
    end

    def comment_lines_before(lines, line)
      first = line - 1
      first -= 1 while first.positive? && lines[first - 1].match?(/\A\s*#/)
      lines[first...(line - 1)].grep_v(/\A\s*#\s*(rubocop:|frozen_string_literal:|-\*-)|\A#!/).map { it.chomp.sub(/\A\s*#/, '') }
    end

    # `line` is from 1. `@nodoc` may be after the code of the line.
    def ruby_comment(lines, line, where = nil)
      comment = parse_comment(comment_lines_before(lines, line), where)
      comment.nodoc ||= lines[line - 1].match?(/\S.*#\s*@nodoc\b/)
      comment
    end

    def c_comment_offset(source, offset)
      before = source[0...offset].rstrip
      before.end_with?('*/') ? before.rindex('/*') : nil
    end

    # A comment in C is not a description.
    def c_nodoc?(source, offset)
      start = c_comment_offset(source, offset)
      !start.nil? && source[start...offset].match?(%r{^[\s*/]*@nodoc[\s*/]*$})
    end

    def parse_method_type(text, where)
      RBS::Parser.parse_method_type(text, require_eof: true)
    rescue RBS::ParsingError => e
      raise NotImplementedError, "#{where}: the type is not RBS: #{text} (#{e.message})"
    end

    def parse_type(text, where)
      RBS::Parser.parse_type(text, require_eof: true)
    rescue RBS::ParsingError => e
      raise NotImplementedError, "#{where}: the type is not RBS: #{text} (#{e.message})"
    end

    # The names of the parameters of `parameters` (of Prism) in the method type
    # where it has none.
    def named(method_type, parameters)
      return method_type unless parameters

      function = method_type.type
      return method_type unless function.is_a?(RBS::Types::Function)

      name = lambda { |params, names|
        if names.size == params.size
          params.zip(names).map do |param, n|
            param.name ? param : param.class.new(type: param.type, name: n)
          end
        else
          params
        end
      }
      positional = ->(nodes) { nodes.map { it.respond_to?(:name) ? it.name : nil } }
      rest = parameters.rest.is_a?(Prism::RestParameterNode) ? parameters.rest.name : nil
      updated = function.update(
        required_positionals: name.call(function.required_positionals, positional.call(parameters.requireds)),
        optional_positionals: name.call(function.optional_positionals, positional.call(parameters.optionals)),
        rest_positionals: function.rest_positionals && (rest ? name.call([function.rest_positionals], [rest]).first : function.rest_positionals),
        trailing_positionals: name.call(function.trailing_positionals, positional.call(parameters.posts))
      )
      method_type.update(type: updated)
    end

    # ---- The model

    class Model
      attr_reader :namespaces, :c_api

      def initialize(c_api = nil)
        @c_api = c_api
        @namespaces = {}
        @private_constants = {}
        @taken = []
        @aliases = {}
      end

      def add_alias(path, target)
        @aliases[path] = target
      end

      def aliased(path) = @aliases.fetch(path, path)

      def namespace(path, kind, file, superclass: nil)
        namespace = @namespaces[path] ||= Namespace.new(path:, kind:, files: [file], definitions: {}, nodoc: false, hidden: false,
                                                        groups: [])
        namespace.superclass = superclass if superclass
        namespace
      end

      def add(namespace, entry)
        entry.visibility = :private if entry.kind != :constant && PRIVATE_NAMES.include?(entry.name)
        namespace.definitions[[entry.kind, entry.name]] = entry
        return unless entry.kind == :instance_method && entry.name == 'initialize'

        # `initialize` is `new`, without a `new` of the class itself.
        existing = namespace.definitions[[:class_method, 'new']]
        return if existing && existing.origin != :initialize

        constructor = entry.dup
        constructor.kind = :class_method
        constructor.name = 'new'
        constructor.origin = :initialize
        constructor.visibility = :public
        namespace.definitions[[:class_method, 'new']] = constructor
      end

      def set_visibility(namespace, kind, name, visibility)
        entry = namespace.definitions[[kind, name]]
        entry.visibility = visibility if entry
        @private_constants["#{namespace.path}::#{name}"] = visibility == :private if kind == :constant
      end

      # Added when all the sources are read.
      def take_constants(namespace, source, prefix, comment:, file:, code:)
        @taken << [namespace, source, Family.new(doc: comment.text, group: comment.group, file:, uses: [code], prefix:)]
      end

      def add_taken_constants
        @taken.each do |namespace, source, family|
          family.source = resolve(source, namespace.path)
          from = @namespaces[family.source] || raise(NotImplementedError, "#{family.file}: the module `#{source}` is not found")
          from.constants.select { it.name.start_with?(family.prefix) }.each do |constant|
            add(namespace, Entry.new(kind: :constant, name: constant.name.delete_prefix(family.prefix), code: family.uses.first,
                                     file: family.file, origin: :def, visibility: :public, nodoc: false, family:))
          end
        end
      end

      # A constant that is a module or a class is not documented as a constant:
      # its comment describes the class.
      def finish
        add_taken_constants
        @namespaces.each_value do |namespace|
          namespace.definitions.delete_if do |(kind, name), entry|
            inner = kind == :constant && @namespaces["#{namespace.path}::#{name}"]
            next false unless inner

            inner.describe(Comment.new(entry.doc, entry.group, entry.groups || [], entry.nodoc))
            true
          end
          namespace.superclass &&= resolve(namespace.superclass, namespace.path)
          namespace.files = [namespace.files.first, *namespace.definitions.each_value.map(&:file)].uniq
        end
        # After all the constants are seen.
        @namespaces.each_key { |path| @namespaces[path].hidden = hidden?(path) }
        self
      end

      def hidden?(path)
        parts = path.split('::')
        (1..parts.size).any? do |size|
          outer = parts.take(size).join('::')
          @namespaces[outer]&.nodoc || @private_constants[outer] || parts[size - 1].start_with?('_')
        end
      end

      def resolve(name, scope)
        name = name.delete_prefix('::')
        parts = scope.split('::')
        parts.size.downto(0) do |size|
          path = [*parts.take(size), name].join('::')
          return aliased(path) if @namespaces.key?(path) || @aliases.key?(path)
        end
        name
      end

      def public_namespaces = @namespaces.values.reject(&:hidden).sort_by(&:path)

      def c_api?(path) = !@c_api.nil? && (path == @c_api || path.start_with?("#{@c_api}::"))
    end

    # ---- The sources in Ruby

    class RubyReader
      Scope = Struct.new(:namespace, :singleton, :visibility)

      ATTRIBUTES = { attr_reader: %i[attr_reader], attr_writer: %i[attr_writer], attr_accessor: %i[attr_reader attr_writer] }.freeze
      VISIBILITIES = {
        private: %i[private], public: %i[public], protected: %i[protected],
        private_class_method: %i[private class_method], public_class_method: %i[public class_method],
        private_constant: %i[private constant], public_constant: %i[public constant]
      }.freeze

      def initialize(model, file, source)
        @model = model
        @file = file
        @lines = source.lines
        result = Prism.parse(source)
        raise "#{file}: #{result.errors.first.message}" if result.failure?

        @program = result.value
        @comments = result.comments
        @embedded = embedded_blocks
        read_inline_types(source, result)
      end

      def where(line) = "#{@file}:#{line}"

      def read_inline_types(source, result)
        inline = RBS::InlineParser.parse(RBS::Buffer.new(name: @file, content: source), result)
        inline.diagnostics.each do |diagnostic|
          next unless diagnostic.is_a?(RBS::InlineParser::Diagnostic::AnnotationSyntaxError)

          line = diagnostic.location.start_line
          next if @embedded.any? { |block| block[:lines].cover?(line) }

          raise NotImplementedError, "#{where(line)}: #{diagnostic.message}"
        end
        @inline = {}
        visit_members = lambda do |members|
          members.each do |member|
            @inline[member.node] = member if member.respond_to?(:node)
            visit_members.call(member.members) if member.respond_to?(:members)
          end
        end
        visit_members.call(inline.declarations)
      end

      def read = visit_all(@program.statements, Scope.new(nil, false, :public))

      def visit_all(statements, scope)
        return unless statements.is_a?(Prism::StatementsNode)

        statements.body.each { visit(it, scope) }
      end

      # Returns the `[kind, name]` of the entries that it defines.
      def visit(node, scope)
        case node
        when Prism::ModuleNode, Prism::ClassNode then visit_namespace(node, scope)
        when Prism::SingletonClassNode
          visit_all(node.body, Scope.new(scope.namespace, true, :public)) if node.expression.is_a?(Prism::SelfNode) && scope.namespace
        when Prism::DefNode then visit_def(node, scope)
        when Prism::ConstantWriteNode then visit_constant(node, scope)
        when Prism::CallNode then visit_call(node, scope)
        end || []
      end

      def comment_of(node) = RubyApiDoc.ruby_comment(@lines, node.location.start_line, where(node.location.start_line))

      def path_in(scope, name) = [scope.namespace&.path, name.delete_prefix('::')].compact.join('::')

      def visit_namespace(node, scope)
        kind = node.is_a?(Prism::ClassNode) ? :class : :module
        superclass = node.superclass.slice if kind == :class && node.superclass
        namespace = @model.namespace(@model.aliased(path_in(scope, node.constant_path.slice)), kind, @file, superclass:)
        namespace.line ||= node.location.start_line
        namespace.describe(comment_of(node))
        visit_all(node.body, Scope.new(namespace, false, :public))
        visit_embedded(node, namespace)
        []
      end

      # The comments of their own with `@rbs!`: `{lines:, at:, rbs:}`, `at`
      # being the line of `@rbs!`.
      def embedded_blocks
        blocks = []
        own = @comments.select { @lines[it.location.start_line - 1].match?(/\A\s*#/) }
        own.chunk_while { |a, b| b.location.start_line == a.location.start_line + 1 }.each do |own|
          at = own.index { it.slice.match?(/\A#\s*@rbs!\s*\z/) }
          next unless at

          rbs = own.drop(at + 1).map { it.slice.delete_prefix('#') }
          blocks << { lines: own.first.location.start_line..own.last.location.start_line,
                      at: own[at].location.start_line, description: own.take(at).map { it.slice.delete_prefix('#') }, rbs: }
        end
        blocks
      end

      # The declarations of `@rbs!` in the body of `node`, not in a statement
      # of it.
      def visit_embedded(node, namespace)
        body = node.respond_to?(:body) ? node.body : nil
        statements = body.is_a?(Prism::StatementsNode) ? body.body : []
        inside = statements.map { it.location.start_line..it.location.end_line }
        range = node.location.start_line..node.location.end_line
        @embedded.each do |block|
          next unless range.cover?(block[:at]) && inside.none? { it.cover?(block[:at]) }

          add_embedded(namespace, block)
        end
      end

      def add_embedded(namespace, block)
        comment = RubyApiDoc.parse_comment(block[:description], where(block[:at]))
        content = RubyApiDoc.dedent(block[:rbs]).to_s
        begin
          _, _, decls = RBS::Parser.parse_signature("class EMBEDDED\n#{content}\nend\n")
        rescue RBS::ParsingError => e
          raise NotImplementedError, "#{where(block[:at])}: the declarations are not RBS: #{e.message}"
        end
        decls.first.members.each do |member|
          singleton = member.respond_to?(:kind) && member.kind == :singleton
          kind = singleton ? :class_method : :instance_method
          if member.is_a?(RBS::AST::Declarations::TypeAlias)
            @model.add(namespace, Entry.new(kind: :type, name: member.name.to_s, types: member.type.to_s, doc: comment.text,
                                            group: comment.group, file: @file, line: block[:at], origin: :type_alias,
                                            visibility: :public, nodoc: comment.nodoc, calls: []))
            next
          end
          declared = case member
                     when RBS::AST::Members::MethodDefinition
                       [[member.name.to_s, member.overloads.map { it.method_type.to_s }, :rbs]]
                     when RBS::AST::Members::AttrReader then [[member.name.to_s, member.type.to_s, :attr_reader]]
                     when RBS::AST::Members::AttrWriter then [["#{member.name}=", member.type.to_s, :attr_writer]]
                     when RBS::AST::Members::AttrAccessor
                       [[member.name.to_s, member.type.to_s, :attr_reader], ["#{member.name}=", member.type.to_s, :attr_writer]]
                     else []
                     end
          declared.each do |name, types, origin|
            entry = namespace.definitions[[kind, name]]
            if entry
              # Defined otherwise, an attribute is its method.
              types = origin == :attr_writer ? ["(#{types} value) -> #{types}"] : ["() -> #{types}"] if types.is_a?(::String)
              entry.types = types
              entry.doc = comment.text
              entry.group = comment.group
              entry.nodoc ||= comment.nodoc
            else
              @model.add(namespace, Entry.new(kind:, name:, types:, doc: comment.text, group: comment.group, file: @file,
                                              line: block[:at], origin:, visibility: :public, nodoc: comment.nodoc, calls: []))
            end
          end
        end
      end

      def def_types(node)
        member = @inline[node]
        method_type = member&.method_type
        return nil if method_type.nil? || method_type.empty?

        annotations = method_type.type_annotations
        if annotations.is_a?(RBS::AST::Ruby::Members::MethodTypeAnnotation::DocStyle)
          untyped = annotations.all_param_annotations.any? { it.is_a?(Symbol) || it == true }
          raise NotImplementedError, "#{where(node.location.start_line)}: a parameter of `#{node.name}` has no type" if untyped
          raise NotImplementedError, "#{where(node.location.start_line)}: `#{node.name}` has no return type" unless annotations.return_type_annotation
        end
        method_type.overloads.map { RubyApiDoc.named(it.method_type, node.parameters).to_s }
      end

      def visit_def(node, scope)
        return [] unless scope.namespace
        return [] if node.receiver && !node.receiver.is_a?(Prism::SelfNode)

        class_method = node.receiver || scope.singleton
        comment = comment_of(node)
        entry = Entry.new(
          kind: class_method ? :class_method : :instance_method, name: node.name.to_s, types: def_types(node),
          parameters: parameters_of(node.parameters), doc: comment.text, group: comment.group, file: @file,
          line: node.location.start_line, origin: :def, nodoc: comment.nodoc, calls: calls_in(node.body),
          visibility: node.receiver ? :public : scope.visibility
        )
        @model.add(scope.namespace, entry)
        [[entry.kind, entry.name]]
      end

      # The parameters as `Method#parameters` gives them.
      def parameters_of(parameters)
        return [] unless parameters

        list = parameters.requireds.map { [:req, it.respond_to?(:name) ? it.name : nil].compact }
        list += parameters.optionals.map { [:opt, it.name] }
        list << [:rest, parameters.rest.name || :*] if parameters.rest.is_a?(Prism::RestParameterNode)
        list += parameters.posts.map { [:req, it.respond_to?(:name) ? it.name : nil].compact }
        parameters.keywords.each do |keyword|
          list << [keyword.is_a?(Prism::RequiredKeywordParameterNode) ? :keyreq : :key, keyword.name]
        end
        case parameters.keyword_rest
        when Prism::KeywordRestParameterNode then list << [:keyrest, parameters.keyword_rest.name || :**]
        when Prism::NoKeywordsParameterNode then list << [:nokey]
        when Prism::ForwardingParameterNode then list.push(%i[rest *], %i[keyrest **], %i[block &])
        end
        list << [:block, parameters.block.name || :&] if parameters.block
        list
      end

      def calls_in(node)
        return [] unless node

        own = node.is_a?(Prism::CallNode) && constant?(node.receiver) ? ["#{node.receiver.slice}.#{node.name}"] : []
        (own + node.compact_child_nodes.flat_map { calls_in(it) }).uniq
      end

      def constant?(node) = node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

      def code_of(node)
        code = @lines[(node.location.start_line - 1)..(node.location.end_line - 1)].map(&:chomp)
        RubyApiDoc.dedent(code.map { it.sub(/\s*#:.*\z/, '') })
      end

      def visit_constant(node, scope)
        comment = comment_of(node)
        if scope.namespace
          entry = Entry.new(kind: :constant, name: node.name.to_s, code: code_of(node), doc: comment.text, group: comment.group,
                            groups: comment.groups, file: @file, line: node.location.start_line, origin: :def,
                            visibility: :public, nodoc: comment.nodoc)
          @model.add(scope.namespace, entry)
        end
        visit_class_value(node, scope)
        visit_alias(node, scope)
        scope.namespace ? [[:constant, node.name.to_s]] : []
      end

      def visit_alias(node, scope)
        return unless scope.namespace && constant?(node.value)

        target = @model.resolve(node.value.slice, scope.namespace.path)
        @model.add_alias(path_in(scope, node.name.to_s), target) if @model.namespaces.key?(target)
      end

      # A constant of `Data.define(...)` or `Struct.new(...)` is a class.
      def visit_class_value(node, scope)
        value = node.value
        return unless value.is_a?(Prism::CallNode) && value.receiver.is_a?(Prism::ConstantReadNode)

        base = value.receiver.name
        return unless (base == :Data && value.name == :define) || (base == :Struct && value.name == :new)

        namespace = @model.namespace(path_in(scope, node.name.to_s), :class, @file, superclass: base.to_s)
        namespace.line ||= node.location.start_line
        origins = base == :Data ? %i[member] : %i[member attr_writer]
        (value.arguments&.arguments || []).grep(Prism::SymbolNode).each do |symbol|
          add_member(namespace, symbol, value, origins)
        end
        return unless value.block.is_a?(Prism::BlockNode)

        visit_all(value.block.body, Scope.new(namespace, false, :public))
        visit_embedded(value.block, namespace)
      end

      # A member on a line of its own has the type after it, and the comment
      # before it.
      def add_member(namespace, symbol, call, origins)
        line = symbol.location.start_line
        comment = @comments.find { it.location.start_line == line && it.location.start_offset > symbol.location.end_offset }
        type = comment && comment.slice[/\A#:\s*(.*)\z/, 1]
        RubyApiDoc.parse_type(type, where(line)) if type
        comment = if line > call.location.start_line
                    RubyApiDoc.ruby_comment(@lines, line, where(line))
                  else
                    Comment.new(nil, nil, [], false)
                  end
        add_attribute(namespace, symbol.unescaped, origins, comment, :public, line:, type:)
      end

      def add_attribute(namespace, name, origins, comment, visibility, line:, type:, singleton: false)
        origins.map do |origin|
          method_name = origin == :attr_writer ? "#{name}=" : name
          kind = singleton ? :class_method : :instance_method
          parameters = origin == :attr_writer ? [[:req]] : []
          @model.add(namespace, Entry.new(kind:, name: method_name, types: type, parameters:, doc: comment.text, group: comment.group,
                                          file: @file, line:, origin:, visibility:, nodoc: comment.nodoc, calls: []))
          [kind, method_name]
        end
      end

      def visit_call(node, scope)
        return [] if takes_constants?(node, scope)
        return [] unless scope.namespace && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode))

        if ATTRIBUTES.key?(node.name)
          comment = comment_of(node)
          annotation = @inline[node]&.type_annotation
          type = annotation&.type&.to_s
          names = (node.arguments&.arguments || []).filter_map { it.unescaped if it.respond_to?(:unescaped) }
          names.flat_map do |name|
            add_attribute(scope.namespace, name, ATTRIBUTES[node.name], comment, scope.visibility, line: node.location.start_line,
                                                                                                   type:, singleton: scope.singleton)
          end
        elsif VISIBILITIES.key?(node.name)
          visit_visibility(node, scope)
        else
          []
        end
      end

      # Reads `MODULE.constants.grep(/\APREFIX/).each { const_set(...) }` or
      # `MODULE.constants.each { const_set(...) }`.
      def takes_constants?(node, scope)
        return false unless scope.namespace && node.name == :each && node.block.is_a?(Prism::BlockNode)
        return false unless node.block.slice.match?(/\bconst_set\b/)

        constants = node.receiver
        prefix = ''
        if constants.is_a?(Prism::CallNode) && constants.name == :grep
          pattern = constants.arguments&.arguments&.first
          prefix = pattern.is_a?(Prism::RegularExpressionNode) && pattern.unescaped[/\A\\A(\w+)\z/, 1]
          constants = constants.receiver
        end
        return false unless prefix && constants.is_a?(Prism::CallNode) && constants.name == :constants && constant?(constants.receiver)

        @model.take_constants(scope.namespace, constants.receiver.slice, prefix, comment: comment_of(node), file: @file,
                                                                                 code: code_of(node))
        true
      end

      def visit_visibility(node, scope)
        visibility, target = VISIBILITIES[node.name]
        arguments = node.arguments&.arguments || []
        if arguments.empty?
          scope.visibility = visibility unless target
          return []
        end
        default_kind = target == :constant ? :constant : :instance_method
        default_kind = :class_method if target == :class_method || (target.nil? && scope.singleton)
        arguments.flat_map { it.is_a?(Prism::ArrayNode) ? it.elements : [it] }.flat_map do |argument|
          defined = if argument.respond_to?(:unescaped)
                      [[default_kind, argument.unescaped]]
                    else
                      visit(argument, scope)
                    end
          defined.each { |kind, name| @model.set_visibility(scope.namespace, kind, name, visibility) }
        end
      end
    end

    # ---- The sources in C

    class CReader
      # The `head` of a macro is all its definition.
      Function = Struct.new(:name, :parameters, :file, :offset, :head, :body, keyword_init: true)
      Macro = Struct.new(:name, :parameters, :file, :offset, :head, keyword_init: true)
      # `declared` is whether `variable` is declared there (`VALUE x = ...`).
      Call = Struct.new(:name, :arguments, :file, :offset, :line_offset, :variable, :declared, keyword_init: true)

      NAMESPACES = {
        'rb_define_module' => [:module, nil, 0, nil], 'rb_define_module_under' => [:module, 0, 1, nil],
        'rb_define_class' => [:class, nil, 0, 1], 'rb_define_class_under' => [:class, 0, 1, 2]
      }.freeze
      # A module function is documented as its public singleton method.
      METHODS = {
        'rb_define_method' => %i[instance_method public], 'rb_define_private_method' => %i[instance_method private],
        'rb_define_protected_method' => %i[instance_method protected], 'rb_define_singleton_method' => %i[class_method public],
        'rb_define_module_function' => %i[class_method public]
      }.freeze
      IGNORED = %w[rb_define_alloc_func].freeze

      def initialize(model, sources, headers = {})
        @model = model
        @sources = sources
        @code = sources.transform_values { CReader.without_comments(it) }
        @headers = headers
        @variables = {}
        @locals = Hash.new { |hash, function| hash[function] = {} }
        # And all of them, as static functions of different files may share a name.
        @functions = {}
        @all_functions = []
        @macros = []
      end

      # Spaces in the place of the comments, so that the offsets are kept.
      def self.without_comments(source)
        source.gsub(%r{"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|//[^\n]*|/\*.*?\*/}m) do |token|
          token.start_with?('/') ? token.gsub(/[^\n]/, ' ') : token
        end
      end

      def read
        @code.each { |file, code| scan_functions(file, code) }
        calls = @code.flat_map { |file, code| calls_of(file, code, /\brb_define_\w+\(/) }
        namespaces, others = calls.partition { NAMESPACES.key?(it.name) }
        define_namespaces(namespaces)
        others.each { define(it) }
      end

      def line_of(file, offset) = @sources.fetch(file)[0...offset].count("\n") + 1

      def fail_at(call, message)
        raise NotImplementedError, "#{call.file}:#{line_of(call.file, call.offset)}: #{message}"
      end

      # In the module of the C API, a comment is only `@nodoc` or `@group`.
      def refuse_description(path, file, offset)
        return unless @model.c_api?(path)

        source = @sources.fetch(file)
        comment = RubyApiDoc.c_comment_offset(source, offset)
        return unless comment
        return if source[comment...offset].match?(%r{\A/\*\s*@(group\s+\S+|nodoc)\s*\*/\s*\z})

        raise NotImplementedError,
              "#{file}:#{line_of(file, comment)}: a description in `#{@model.c_api}` (remove the comment: the page links to the C API)"
      end

      def group_in_c(file, offset)
        source = @sources.fetch(file)
        comment = RubyApiDoc.c_comment_offset(source, offset)
        comment && source[comment...offset][%r{\A/\*\s*@group\s+(\S+)\s*\*/}, 1]
      end

      def hidden_in_c?(path)
        parts = path.split('::')
        (1..parts.size).any? { @model.namespaces[parts.take(it).join('::')]&.nodoc }
      end

      def refuse_definition(call, path, what)
        return if @model.c_api?(path) || hidden_in_c?(path)

        fail_at(call, "`#{what}` is defined in C, out of #{@model.c_api ? "`#{@model.c_api}`" : 'the module of the C API'}")
      end

      def scan_functions(file, code)
        # The type of a function may be on the line before its name.
        code.scan(/^((?:[A-Za-z_]\w*(?:[ \t*]+|\n))+)(\w+)\(([^()]*)\)[ \t]*\{[ \t]*$/) do
          match = Regexp.last_match
          finish = code.index(/^\}/, match.end(0)) || code.size
          parameters = match[3].split(',').map { it.strip[/\w+\z/] }.reject { it == 'void' }
          function = Function.new(name: match[2], parameters:, file:, offset: match.begin(0),
                                  head: match.begin(0)...match.end(0), body: match.end(0)...finish)
          @functions[function.name] ||= function
          @all_functions << function
        end
        code.scan(/^#[ \t]*define[ \t]+(\w+)\(([^()]*)\)(?:[^\n]*\\\n)*[^\n]*/) do
          match = Regexp.last_match
          @macros << Macro.new(name: match[1], parameters: match[2].split(',').map(&:strip), file:,
                               offset: match.begin(0), head: match.begin(0)...match.end(0))
        end
      end

      def calls_of(file, code, pattern)
        calls = []
        code.scan(pattern) do
          match = Regexp.last_match
          arguments, = CReader.arguments_at(code, match.begin(0) + match[0].index('('))
          line_offset = (code.rindex("\n", match.begin(0)) || -1) + 1
          before = code[line_offset...match.begin(0)]
          calls << Call.new(name: match[0][/\A\w+/], arguments:, file:, offset: match.begin(0), line_offset:,
                            variable: before[/(\w+)\s*=\s*\z/, 1], declared: before.match?(/\w[\s*]+\w+\s*=\s*\z/))
        end
        calls
      end

      # The arguments of the call whose `(` is at `open`, and the offset of its `)`.
      def self.arguments_at(code, open)
        arguments = []
        depth = 0
        start = open + 1
        index = open
        while index < code.size
          case code[index]
          when '"', "'"
            quote = code[index]
            index += 1
            index += code[index] == '\\' ? 2 : 1 while index < code.size && code[index] != quote
          when '(', '[', '{' then depth += 1
          when ')', ']', '}'
            depth -= 1
            if depth.zero?
              arguments << code[start...index].strip
              return [arguments.reject(&:empty?), index]
            end
          when ','
            if depth == 1
              arguments << code[start...index].strip
              start = index + 1
            end
          end
          index += 1
        end
        raise "unterminated call at #{open}"
      end

      def string_of(argument) = argument[/\A"((?:\\.|[^"\\])*)"\z/, 1]

      def function_around(call) = @all_functions.find { it.file == call.file && it.body.cover?(call.offset) }

      def path_of(variable, call)
        function = function_around(call)
        (function && @locals[function][variable]) || @variables[variable]
      end

      def class_of(variable, call)
        path_of(variable, call) || variable[/\Arb_[cem]([A-Z]\w*)\z/, 1]
      end

      # One in another is defined after it, wherever its definition is.
      def define_namespaces(calls)
        until calls.empty?
          ready, calls = calls.partition { NAMESPACES.fetch(it.name)[1].nil? || path_of(it.arguments[0], it) }
          fail_at(calls.first, "the module or the class of `#{calls.first.arguments[0]}` is not found") if ready.empty?
          ready.each do |call|
            kind, outer, name, superclass = NAMESPACES.fetch(call.name)
            literal = string_of(call.arguments[name]) || fail_at(call, 'the name is not a string literal')
            path = [outer && path_of(call.arguments[outer], call), literal].compact.join('::')
            superclass &&= class_of(call.arguments[superclass], call)
            namespace = @model.namespace(path, kind, call.file, superclass: superclass == 'Object' ? nil : superclass)
            refuse_description(path, call.file, call.line_offset)
            namespace.nodoc ||= RubyApiDoc.c_nodoc?(@sources.fetch(call.file), call.line_offset)
            # A module around the module of the C API is defined on the way to it.
            reopened = namespace.files.first.end_with?('.rb') && namespace.kind == kind
            refuse_definition(call, path, path) unless reopened || @model.c_api&.start_with?("#{path}::")
            function = call.declared && function_around(call)
            (function ? @locals[function] : @variables)[call.variable] = path if call.variable
          end
        end
      end

      def namespace_at(variable, call)
        path = path_of(variable, call) || fail_at(call, "the module or the class of `#{variable}` is not found")
        @model.namespaces.fetch(path)
      end

      def namespace_of(call) = namespace_at(call.arguments[0], call)

      def define(call)
        if METHODS.key?(call.name)
          define_method(call)
        elsif call.name == 'rb_define_const'
          define_constant(call)
        elsif !IGNORED.include?(call.name)
          fail_at(call, "`#{call.name}` is not read")
        end
      end

      def define_method(call)
        kind, visibility = METHODS.fetch(call.name)
        name = string_of(call.arguments[1]) || fail_at(call, 'the name of the method is not a string literal')
        function = @functions[call.arguments[2].scan(/\w+/).last] || fail_at(call, "the function `#{call.arguments[2]}` is not found")
        arity = Integer(call.arguments[3])
        namespace = namespace_of(call)
        refuse_definition(call, namespace.path, "#{namespace.path}#{kind == :class_method ? '.' : '#'}#{name}")
        refuse_description(namespace.path, function.file, function.offset)
        body = @code.fetch(function.file)[function.body]
        parameters = arity >= 0 ? function.parameters.drop(1) : []
        fail_at(call, "`#{function.name}` does not take #{arity} arguments") if arity >= 0 && parameters.size != arity
        entry = Entry.new(
          kind:, name:, parameters: parameters.map { [:req, it.to_sym] }, arity:, file: function.file,
          line: line_of(function.file, function.offset), origin: :c, visibility:, nodoc: false,
          group: group_in_c(function.file, function.offset), c_names: body.scan(/\b[A-Za-z_]\w*\b/).uniq, calls: []
        )
        @model.add(namespace, entry)
      end

      def define_constant(call)
        name = string_of(call.arguments[1])
        return define_family(call) unless name

        namespace = namespace_of(call)
        refuse_definition(call, namespace.path, "#{namespace.path}::#{name}")
        refuse_description(namespace.path, call.file, call.line_offset)
        @model.add(namespace, Entry.new(kind: :constant, name:, file: call.file, origin: :c, visibility: :public, nodoc: false))
      end

      # A definer is the function or the macro around the `rb_define_const`
      # whose name is a parameter of it. The module of a macro is the one where
      # the macro is called.
      def define_family(call)
        function = function_around(call)
        macro = @macros.find { it.file == call.file && it.head.cover?(call.offset) }
        definer = macro || function || fail_at(call, 'the name of the constant is not a string literal')
        name = call.arguments[1]
        prefix = ''
        if macro
          match = /\A(?:#(\w+)|&\(#(\w+)\)\[sizeof\("([^"]*)"\) - 1\])\z/.match(name)
          name = match && (match[1] || match[2])
          prefix = match[3].to_s if match
        end
        index = name && definer.parameters.index(name)
        fail_at(call, "the name of the constant is not a parameter of `#{definer.name}`") unless index

        uses = uses_of(definer, index, !macro)
        fail_at(call, "no calls of `#{definer.name}` are found") if uses.empty?
        uses.group_by { |_, use| namespace_at(call.arguments[0], macro ? use : call) }.each do |namespace, group|
          refuse_description(namespace.path, definer.file, definer.offset)
          family = Family.new(definer: definer.name, file: definer.file)
          group.each do |constant, use|
            name = constant.delete_prefix(prefix)
            refuse_definition(use, namespace.path, "#{namespace.path}::#{name}")
            refuse_description(namespace.path, use.file, use.line_offset)
            @model.add(namespace, Entry.new(kind: :constant, name:, file: definer.file, origin: :c, visibility: :public, nodoc: false,
                                            family:))
          end
        end
      end

      # The names that the calls of a definer give as its argument `index`, also
      # through a macro of a list (`LIST(DEFINER)`).
      def uses_of(definer, index, literal)
        @code.flat_map do |file, code|
          next [] unless literal || file == definer.file

          direct = calls_of(file, code, /\b#{definer.name}\(/).reject { file == definer.file && definer.head.cover?(it.offset) }
          lists = calls_of(file, code, /\b\w+\(\s*#{definer.name}\s*\)/)
          (direct + lists).sort_by(&:offset).flat_map do |use|
            next list_items(use.name, index).map { [it, use] } unless use.name == definer.name

            name = use.arguments[index]
            name = string_of(name) || fail_at(use, 'the name of the constant is not a string literal') if literal
            [[name, use]]
          end
        end
      end

      def list_items(name, index)
        @lists ||= {}
        @lists[name] ||= @headers.merge(@sources).each_value.filter_map do |text|
          next unless text.include?(name)

          match = /^#[ \t]*define[ \t]+#{name}\((\w+)\)((?:[^\n]*\\\n)*[^\n]*)/.match(CReader.without_comments(text))
          match && calls_of(nil, match[2], /\b#{match[1]}\(/).map(&:arguments)
        end.first || raise(NotImplementedError, "the macro `#{name}` of a list is not found")
        @lists[name].map { it[index] }
      end
    end

    # ---- Reading

    def files(pattern) = Dir[File.join(ROOT, pattern)].to_h { [GeneratedFiles.source_path(it), File.read(it)] }.sort.to_h

    def read(c_sources: files(C_SOURCES), ruby_sources: files(RUBY_SOURCES), headers: files(HEADERS), c_api: C_API)
      model = Model.new(c_api)
      # Compiler is loaded before the extension reopens it to define Runtime.
      preloaded, ruby_sources = ruby_sources.partition { |file, _| file == 'lib/naraku/compiler.rb' }
      preloaded.each { |file, source| RubyReader.new(model, file, source).read }
      CReader.new(model, c_sources, headers).read
      ruby_sources.each { |file, source| RubyReader.new(model, file, source).read }
      model.finish
    end

    def model = @model ||= read

    def inputs
      [C_SOURCES, RUBY_SOURCES, HEADERS, 'rakelib/generators/c_ext{.rb,/*.rb}', 'kikyo/lib/**/*.rb'].flat_map { Dir[File.join(ROOT, it)] }
                                                                                                    .map { GeneratedFiles.source_path(it) }.sort +
        [GeneratedFiles.source_path(File.join(__dir__, 'api_doc.rb')), GeneratedFiles.source_path(File.join(__dir__, 'api_doc/layout.rb'))]
    end

    # Bindings may be regenerated between building the rules and writing the pages.
    def namespace_paths = read.public_namespaces.map(&:path)

    # ---- The C API

    # `group` is a `Generators::ApiDoc::Group`.
    Target = Struct.new(:page, :anchor, :callable, :group, keyword_init: true) do
      def to_s = anchor ? "#{page}##{anchor}" : page
    end

    def c_index
      @c_index ||= begin
        groups = ApiDoc.groups.to_h { [ApiDoc.page_of(it.id), it] }
        ApiDoc.targets.transform_values do |page, anchor, entry|
          callable = entry.kind == :function || entry.code.match?(/\A#\s*define\s+\w+\(/)
          Target.new(page: "c/#{page}", anchor:, callable:, group: groups.fetch(page))
        end
      end
    end

    def c_types
      @c_types ||= begin
        require_relative 'c_ext'
        { methods: CExt.ruby_types, aliases: CExt.ruby_type_aliases, reader: CExt.method(:reader_type) }
      end
    end

    # ---- Writing

    def page_path(path) = "ruby/#{path.gsub('::', '/')}.md"

    def relative(from, to) = Pathname(to.to_s).relative_path_from(Pathname(from).dirname).to_s

    class Writer
      def initialize(model, c_index, c_types = { methods: {}, aliases: {}, reader: nil })
        @model = model
        @c_index = c_index
        @c_types = c_types
        @pages = model.public_namespaces.to_h { [it.path, RubyApiDoc.page_path(it.path)] }
      end

      def generated_line = "<!-- #{NOTICE} -->"

      def link(from, name)
        target = @c_index[name] || @pages[@model.aliased(name)]
        target && target != from ? "[`#{name}`](#{RubyApiDoc.relative(from, target)})" : "`#{name}`"
      end

      def linked(from, text)
        text.split(/(^```.*?^```$)/m).each_slice(2).map do |prose, code|
          "#{prose.gsub(/(?<!\[)`([^`\n]+)`/) { link(from, Regexp.last_match(1)) }}#{code}"
        end.join
      end

      def callee(from, namespace, name)
        constant, function = name.split('.', 2)
        target = @model.namespaces[@model.resolve(constant, namespace.path)]
        found = target&.definitions&.[]([:class_method, function])
        return nil unless found&.origin == :c

        page = @pages[target.path]
        label = "`#{target.path}.#{function}`"
        [found, page ? "[#{label}](#{RubyApiDoc.relative(from, page)}##{ApiDoc.anchor(function)})" : label]
      end

      def c_calls(from, namespace, entry)
        through = (entry.calls || []).filter_map { callee(from, namespace, it) }
        [through.flat_map { |found, _| found.c_names.select { @c_index[it]&.callable } }.uniq, through.map(&:last)]
      end

      def source_line(from, namespace, entry)
        how = { attr_reader: 'An attribute, defined', attr_writer: 'An attribute, defined', member: 'A member, defined',
                rbs: 'Declared', type_alias: 'A type, declared' }
        line = "#{how.fetch(entry.origin, 'Defined')} in `#{entry.file}`"
        line += ' (`initialize`)' if entry.origin == :initialize
        return "#{line}." if %i[constant type].include?(entry.kind)

        names, through = c_calls(from, namespace, entry)
        return "#{line}." if names.empty?

        line += ". Calls #{names.map { link(from, it) }.join(', ')}"
        through.empty? ? "#{line}." : "#{line} (through #{through.join(', ')})."
      end

      def write_code(out, language, code)
        out.puts "```#{language}"
        out.puts code
        out.puts '```'
        out.puts
      end

      def write_description(out, from, doc)
        out.puts doc ? linked(from, doc) : '(No description.)'
        out.puts
      end

      def where(entry) = entry.line ? "#{entry.file}:#{entry.line}" : entry.file

      def label(namespace, entry) = "#{namespace.path}#{{ constant: '::', type: '::', class_method: '.' }.fetch(entry.kind, '#')}#{entry.name}"

      def signature(namespace, entry)
        types = entry.types or raise NotImplementedError, "#{where(entry)}: `#{label(namespace, entry)}` has no type"
        case entry.origin
        when :type_alias then return Writer.wrap("type #{entry.name} = #{types}")
        when :attr_reader, :member then return "attr_reader #{entry.name}: #{types}"
        when :attr_writer then return "attr_writer #{entry.name.delete_suffix('=')}: #{types}"
        end
        head = if entry.origin == :initialize
                 'def initialize: '
               else
                 "def #{'self.' if entry.kind == :class_method}#{entry.name}: "
               end
        types = Array(types)
        return Writer.wrap(head + types.first) if types.one?

        [head + types.first, *types.drop(1).map { "#{' ' * (head.size - 2)}| #{it}" }].join("\n")
      end

      def group_of(namespace, entry)
        id = entry.group || entry.family&.group || namespace.group
        raise NotImplementedError, "#{where(entry)}: `#{label(namespace, entry)}` is in no group" unless id

        namespace.groups.find { it.id == id } ||
          raise(NotImplementedError, "#{where(entry)}: `#{label(namespace, entry)}` is in the group `#{id}`, which is not declared")
      end

      def check(namespace)
        namespace.public_entries_of_all_kinds.each do |entry|
          group_of(namespace, entry)
          signature(namespace, entry) unless entry.kind == :constant
        end
      end

      def constant_items(entries)
        families, singles = entries.partition(&:family)
        ApiDoc.runs(singles) + families.group_by(&:family).values
      end

      def self.title_of(item)
        return "`#{item.name}`" unless item.is_a?(Array)

        family = item.first.family
        return "`#{ApiDoc.prefix_of(item.map(&:name))}*` (#{item.size} constants)" unless family

        "The constants #{Writer.taken(family)}`#{family.source}` (#{item.size} constants)"
      end

      def self.taken(family) = family.prefix.empty? ? 'of ' : "`#{family.prefix}*` of "

      def write_constant(out, from, namespace, item)
        out.puts "### #{Writer.title_of(item)}"
        out.puts
        if !item.is_a?(Array)
          write_code(out, 'ruby', item.code)
          write_description(out, from, item.doc)
          out.puts source_line(from, namespace, item)
        elsif (family = item.first.family)
          write_code(out, 'ruby', family.uses.join("\n"))
          write_description(out, from, family.doc)
          out.puts item.map { "`#{it.name}`" }.join(",\n")
          out.puts
          out.puts "Defined in `#{family.file}`, from the constants #{Writer.taken(family)}#{link(from, family.source)}."
        else
          write_code(out, 'ruby', item.map(&:code).join("\n"))
          out.puts "#{item.size} constants."
          out.puts
          out.puts "Defined in #{item.map { "`#{it.file}`" }.uniq.join(', ')}."
        end
        out.puts
      end

      def write_method(out, from, namespace, entry)
        out.puts "### `#{{ class_method: '.', type: '' }.fetch(entry.kind, '#')}#{entry.name}`"
        out.puts
        write_code(out, 'rbs', signature(namespace, entry))
        write_description(out, from, entry.doc)
        out.puts source_line(from, namespace, entry)
        out.puts
      end

      # ---- The module of the C API

      def snake_case(name) = name.gsub(/([a-z0-9])([A-Z])/, '\1_\2').downcase

      def c_type_of(namespace) = "nk_#{snake_case(namespace.name)}_t"

      def c_name_of(namespace, entry)
        if namespace.path == @model.c_api
          entry.kind == :constant ? "NK_#{entry.name}" : "nk_#{entry.name}"
        elsif entry.kind == :constant
          "#{c_type_of(namespace).delete_suffix('_t')}_#{entry.name.downcase}"
        else
          raise NotImplementedError, "#{entry.file}: no item of the C API for the method `#{entry.name}` of `#{namespace.path}`"
        end
      end

      def c_target(name, of) = @c_index[name] || raise(NotImplementedError, "the C API has no `#{name}`, for `#{of}`")

      def c_link(from, name, of) = "[`#{name}`](#{RubyApiDoc.relative(from, c_target(name, of))})"

      WIDTH = 100

      # A declaration of RBS longer than WIDTH with the items of its first
      # bracket that has items on lines of their own.
      def self.wrap(text)
        return text if text.size <= WIDTH || text.include?("\n")

        alternatives = alternatives_of(text)
        return alternatives.join("\n#{' ' * text.index('=')}| ") if alternatives

        from = 0
        while (open = text.index(/[({]/, from))
          items, close = items_at(text, open)
          return text unless close
          return [text[..open], *items.map { "  #{it}," }.tap { it[-1] = it[-1].delete_suffix(',') }, text[close..]].join("\n") unless items.empty?

          from = close + 1
        end
        text
      end

      # The types of a union out of brackets after `type NAME =`.
      def self.alternatives_of(text)
        return nil unless text.start_with?('type ')

        depth = 0
        start = 0
        items = []
        text.each_char.with_index do |char, i|
          case char
          when '(', '[', '{' then depth += 1
          when ')', ']', '}' then depth -= 1
          when '|'
            next unless depth.zero?

            items << text[start...i].rstrip
            start = i + 1
          end
        end
        return nil if items.empty?

        [*items, text[start..]].map(&:strip)
      end

      # The items separated by `,` in the bracket at `open`, and the offset of
      # its closing bracket.
      def self.items_at(text, open)
        depth = 0
        items = []
        start = open + 1
        (open...text.size).each do |i|
          case text[i]
          when '(', '[', '{' then depth += 1
          when ')', ']', '}'
            depth -= 1
            if depth.zero?
              items << text[start...i].strip
              return [items.reject(&:empty?), i]
            end
          when ','
            if depth == 1
              items << text[start...i].strip
              start = i + 1
            end
          end
        end
        [items, nil]
      end

      def c_api_page?(namespace)
        @model.c_api?(namespace.path) && namespace.path != "#{@model.c_api}::#{CLASS_OF_RUBY_IN_C_API}"
      end

      def c_method_type(namespace, entry)
        return @c_types[:reader].call(entry.name, entry.parameters.first&.last) if entry.name.end_with?('_t') && @c_types[:reader]

        @c_types[:methods].fetch(entry.name) do
          raise NotImplementedError, "#{where(entry)}: no type of `#{label(namespace, entry)}` from the C API"
        end
      end

      # The items of the page of a module of the C API by the groups of C:
      # `{group => [[kind, item, c_name]]}`.
      def c_api_items(namespace)
        items = Hash.new { |hash, key| hash[key] = [] }
        name = ->(entry) { c_name_of(namespace, entry) }
        of = ->(entry) { label(namespace, entry) }
        if namespace.path == @model.c_api
          @c_types[:aliases].each do |stem, (c_name, type)|
            items[c_target(c_name, stem).group] << [:type, [stem, type], c_name]
          end
        end
        namespace.constants.group_by { [c_target(name.call(it), of.call(it)).to_s] }.each_value do |place|
          ApiDoc.runs(place.map { it.dup.tap { |entry| entry.doc = nil } }).each do |item|
            first = item.is_a?(Array) ? item.first : item
            items[c_target(name.call(first), of.call(first)).group] << [:constant, item, nil]
          end
        end
        namespace.instance_methods.each { name.call(it) }
        namespace.class_methods.each do |entry|
          items[c_target(name.call(entry), of.call(entry)).group] << [:class_method, entry, name.call(entry)]
        end
        order = ApiDoc.groups
        items.sort_by { |group, _| order.index(group) }.to_h
      end

      def write_c_api_page(out, from, namespace)
        if namespace.path != @model.c_api
          out.puts c_link(from, c_type_of(namespace), namespace.path)
          out.puts
        end
        write_inner(out, from, namespace.path)
        c_api_items(namespace).each do |group, items|
          out.puts "## #{group.title}"
          out.puts
          constants, others = items.partition { it.first == :constant }
          unless constants.empty?
            singles, runs = constants.map { it[1] }.partition { !it.is_a?(Array) }
            singles.each { out.puts "- `#{it.name}`: #{c_link(from, c_name_of(namespace, it), label(namespace, it))}" }
            out.puts unless singles.empty?
            runs.each do |run|
              out.puts "### `#{ApiDoc.prefix_of(run.map(&:name))}*` (#{run.size} constants)"
              out.puts
              run.each { out.puts "- `#{it.name}`: #{c_link(from, c_name_of(namespace, it), label(namespace, it))}" }
              out.puts
            end
          end
          others.each do |kind, item, c_name|
            if kind == :type
              stem, type = item
              out.puts "### `#{stem}`"
              out.puts
              RubyApiDoc.parse_type(type, stem)
              write_code(out, 'rbs', Writer.wrap("type #{stem} = #{type}"))
            else
              out.puts "### `.#{item.name}`"
              out.puts
              type = c_method_type(namespace, item)
              RubyApiDoc.parse_method_type(type, label(namespace, item))
              write_code(out, 'rbs', Writer.wrap("def self.#{item.name}: #{type}"))
            end
            out.puts c_link(from, c_name, item.is_a?(Entry) ? label(namespace, item) : c_name)
            out.puts
          end
        end
      end

      def write_inner(out, from, path)
        inner = @model.public_namespaces.select { it.path.start_with?("#{path}::") && !it.path.delete_prefix("#{path}::").include?('::') }
        return if inner.empty?

        out.puts '## Modules and classes'
        out.puts
        inner.each { out.puts "- #{link(from, it.path)}" }
        out.puts
      end

      def write_groups(out, from, namespace)
        by_group = namespace.public_entries_of_all_kinds.group_by { group_of(namespace, it) }
        namespace.groups.each do |group|
          entries = by_group.fetch(group, [])
          next if entries.empty?

          out.puts "## #{group.title}"
          out.puts
          write_description(out, from, group.intro) if group.intro
          constant_items(entries.select { it.kind == :constant }).each { write_constant(out, from, namespace, it) }
          entries.reject { it.kind == :constant }.each { write_method(out, from, namespace, it) }
        end
      end

      def write_page(out, path)
        namespace = @model.namespaces.fetch(path)
        raise ArgumentError, "not a documented module or class: #{path}" if namespace.hidden

        from = @pages.fetch(path)
        out.puts generated_line
        out.puts
        out.puts "# #{path}"
        out.puts
        superclass = namespace.superclass && ", a subclass of #{link(from, namespace.superclass)}"
        files = namespace.files.map { "`#{it}`" }
        out.puts "A #{namespace.kind}#{superclass}, defined in #{[files[..-2].join(', '), files.last].reject(&:empty?).join(' and ')}."
        out.puts
        return write_c_api_page(out, from, namespace) if c_api_page?(namespace)

        check(namespace)
        write_description(out, from, namespace.doc)
        write_inner(out, from, path)
        write_groups(out, from, namespace)
      end

      def write_index(out)
        from = 'ruby/README.md'
        namespaces = @model.public_namespaces
        namespaces.each { check(it) unless c_api_page?(it) }
        out.puts generated_line
        out.puts
        out.puts '# The API of the Ruby extension of Naraku'
        out.puts
        out.puts 'The documentation of the modules and the classes of the Ruby extension, made'
        out.puts 'from the definitions and the comments of its sources in C (`ext/naraku/`)'
        out.puts "and in Ruby (`lib/`) (`rake doc`, `#{GeneratedFiles.source_path(__FILE__)}`)."
        out.puts 'The public constants and methods only: not the methods whose names begin'
        out.puts 'with `_`, the private ones, and the ones with `@nodoc`.'
        out.puts
        if @pages.key?('Naraku::C')
          out.puts "#{link(from, 'Naraku::C')} is the C API as it is, function by function, defined in C, by the"
          out.puts 'groups of the C API. The other modules and classes are the API of the'
          out.puts 'extension for its users, defined in Ruby by the functions of `Naraku::C`.'
          out.puts
        end
        out.puts '| Module or class | Constants | Class methods | Instance methods |'
        out.puts '|---|--:|--:|--:|'
        namespaces.each do |namespace|
          out.puts "| [#{namespace.path}](#{RubyApiDoc.relative(from, @pages.fetch(namespace.path))}) | " \
                   "#{namespace.constants.size} | #{namespace.class_methods.size} | #{namespace.instance_methods.size} |"
        end
        out.puts
        out.puts '## Writing the descriptions'
        out.puts
        out.puts CONVENTIONS
      end
    end

    def page(out, path) = Writer.new(model, c_index, c_types).write_page(out, path)

    def index(out) = Writer.new(model, {}, c_types).write_index(out)
  end
end
