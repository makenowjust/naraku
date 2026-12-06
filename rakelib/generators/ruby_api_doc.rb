# frozen_string_literal: true

require 'prism'

require_relative '../generated_files'
require_relative 'api_doc'

module Generators
  # The generator of the documentation of the API of the Ruby extension in
  # Markdown (docs/api/ruby): a page per module or class and the index, from
  # the sources of the extension in C (ext/naraku/*.c) and in Ruby
  # (lib/**/*.rb), which define the API together.
  #
  # - The sources in Ruby are read with Prism: `module`, `class`, `class <<
  #   self`, `def`, `attr_reader` (`attr_writer`, `attr_accessor`), the
  #   constants (a `Data.define` or a `Struct.new` is a class with its
  #   members), the comments of the attributes that the code does not define
  #   by an `attr_reader` (`##` and `:attr_reader: NAME`, e.g., of the
  #   members), the constants taken from another module
  #   (`MODULE.constants.grep(/\APREFIX/).each { const_set(...) }`, or
  #   without `grep`), and
  #   `private` and the like. Other ways to define a method are not read.
  # - The sources in C are read as text: the calls of `rb_define_module`,
  #   `rb_define_class`, `rb_define_method`, `rb_define_module_function`,
  #   `rb_define_const` and the like with the names as string literals, and
  #   the functions of the methods. A function or a macro that defines the
  #   constant of its argument (a "definer") defines the constants of its
  #   calls, also through a macro of a header that calls its argument for
  #   each item of a list; a call with a comment of its own begins a group of
  #   the constants of the calls from it. A form that is not read is an error.
  # - Everything written is the text of the sources (the parameters of a
  #   `def`, the names of the parameters of a function in C, the definition
  #   of a constant, the comments), not what Prism prints, so the output does
  #   not depend on the version of Prism.
  # - The definitions of a module or a class of both sides are put together by
  #   its name, and the later definition of a method takes the place of the
  #   earlier one (the sources in C are read first).
  #
  # The public ones only are written: not a method whose name begins with `_`
  # (the methods of the extension that the methods in Ruby wrap), not a
  # private or protected one (`initialize` is written as `new`), not a private
  # constant, and not one with `:nodoc:`.
  #
  # The descriptions are the comments in the form that RDoc reads (see
  # `CONVENTIONS`, written in the index). In them, a name of the C API in
  # backticks is linked to its documentation (docs/api/c, by
  # rakelib/generators/api_doc.rb). The functions of the C API that the
  # function of a method calls are listed with it (of a method in Ruby, the
  # ones of the methods in C that it calls: the functions of a module, as
  # `Naraku::C.encoding_fold`, and the `_` methods of its class).
  module RubyApiDoc
    NOTICE = GeneratedFiles.notice(__FILE__)
    ROOT = GeneratedFiles::ROOT
    C_SOURCES = 'ext/naraku/*.c'
    RUBY_SOURCES = 'lib/**/*.rb'
    HEADERS = 'include/**/*.h'
    # The module of the C API: it and the classes in it have no descriptions,
    # and their pages link each item to the item of the C API of its name.
    C_API = 'Naraku::C'

    # How to write the descriptions, written in the index.
    CONVENTIONS = <<~MARKDOWN
      The descriptions are the comments of the sources, in the form that RDoc
      reads, so that the tools of RDoc read the same comments:

      - In Ruby (`lib/`): the comment just before a `def`, an `attr_reader`
        (for all its names), a constant, a `class` or a `module`, with no
        empty line between them.
      - A member of a `Data.define` or of a `Struct.new` (an attribute that
        no `attr_reader` defines) is described in the `class` of it, by a
        comment of its own that begins with the lines `##` and
        `:attr_reader: NAME` (`:attr_accessor: NAME` for a member of a
        `Struct`), with an empty line after the comment.
      - In C (`ext/naraku/`): the `/* ... */` comment just before the function
        of a method (the one given to `rb_define_method` or to
        `rb_define_module_function`), before an `rb_define_const`, and before
        the `rb_define_class_under` or the `rb_define_module_under` of a class
        or a module. A `//` comment is not a description. In the comment of a
        constant, RDoc reads the first line up to a `:` as its value.
      - The signature of a method in C is made of the names of the parameters
        of its function. To write another one (the result, the optional
        arguments), begin the comment with `call-seq:` and the indented
        lines of the signature, up to an empty line. In Ruby, `:call-seq:` does
        the same.
      - A method whose name begins with `_`, a private one, and anything with
        `:nodoc:` (in the comment, or after the `def`, the `class` or the
        constant on its line) are not documented. The lines between `--` and
        `++` of a comment are not written.
      - The constants that a function or a macro of the extension defines for
        its calls are described together, by the `/* ... */` comment before
        it (RDoc does not read these constants). A call with a `/* ... */`
        comment just before it begins a group of its own, described by that
        comment: the constants of the calls from it to the next such call.
      - The constants that a module takes from another one, by
        `MODULE.constants.grep(/\\APREFIX/).each { const_set(...) }` (by their
        names without the prefix) or by
        `MODULE.constants.each { const_set(...) }` (all of them, by their
        names), are described together, by the comment before it (RDoc does
        not read these constants).
      - A name of the C API in backticks (as `` `nk_encoding_fold` ``) becomes
        a link to its documentation.
    MARKDOWN

    # A constant or a method: `kind` (:constant, :class_method,
    # :instance_method), its name, its signature (the lines of a `call-seq`,
    # or the name with the parameters as written), the parameters as
    # `Method#parameters` gives them (of a method in Ruby) or the number of
    # the arguments (`arity`, of a method in C), the definition of a constant
    # as written (`code`, in `language`), its description, its file, the
    # function in C of a method (`function`), how it is defined (`origin`:
    # :def, :initialize, :attr_reader, :attr_writer, :member, :c), the
    # identifiers in the function in C or in the value of the constant
    # (`c_names`), the methods that a method in Ruby calls without a receiver
    # by a name beginning with `_` or on a constant (`calls`: `_name` or
    # `CONSTANT.name`), and the family of a constant of a definer.
    Entry = Struct.new(:kind, :name, :signature, :parameters, :arity, :code, :language, :doc, :file, :function,
                       :origin, :visibility, :nodoc, :c_names, :calls, :family, keyword_init: true) do
      def public? = visibility == :public && !nodoc && !name.start_with?('_')
    end

    # The constants of a definer: its name, the description before it, its
    # file, the calls as written (`uses`, in `language`), and whether the
    # names are written in them (in the calls of a function, not of a macro).
    # A group of the calls of a definer with a description of its own is
    # titled by the prefix of its names (`by_prefix`). The constants taken
    # from another module (`source`, a path) are the ones of the names
    # beginning with `prefix` there (all of them, with an empty `prefix`),
    # without a definer.
    Family = Struct.new(:definer, :doc, :file, :uses, :names_in_uses, :language, :by_prefix, :source, :prefix, keyword_init: true)

    # A module or a class: its path (`Naraku::Encoding`), `kind` (:module or
    # :class), its superclass as a path (nil for Object), its description, its
    # files (the one that defines it first and the ones of its entries), and
    # its definitions (the entries by `[kind, name]`).
    Namespace = Struct.new(:path, :kind, :superclass, :doc, :files, :definitions, :nodoc, :hidden, keyword_init: true) do
      def name = path.split('::').last

      def public_entries(kind) = definitions.values.select { it.kind == kind && it.public? }.sort_by(&:name)

      def constants = public_entries(:constant)

      def class_methods = public_entries(:class_method)

      def instance_methods = public_entries(:instance_method)

      def public_entries_of_all_kinds = [*constants, *class_methods, *instance_methods]
    end

    # A comment: its text (nil when empty), the lines of its `call-seq` (nil
    # without one), and whether it has `:nodoc:`.
    Comment = Struct.new(:text, :call_seq, :nodoc)

    # The methods that are private whatever `private` says.
    PRIVATE_NAMES = %w[initialize initialize_copy initialize_clone initialize_dup respond_to_missing?].freeze

    # The directives that RDoc reads without `:` before them.
    COLON_LESS_DIRECTIVES = %w[call-seq Document-method].freeze

    module_function

    # ---- Comments

    # Reads the lines of a comment (without the marks of the comment) as RDoc
    # does: without the lines between `--` and `++` and the lines of the
    # directives (`:nodoc:`, `call-seq:` with its indented lines).
    def parse_comment(lines)
      lines = lines.map(&:rstrip)
      text = []
      call_seq = nil
      nodoc = false
      hidden = false
      until lines.empty?
        line = lines.shift
        if hidden
          hidden = false if line.match?(/\A\+\+\z/)
        elsif line.match?(/\A-{2,}\z/)
          hidden = true
        elsif (match = /\A(\s*)(:?)([\w-]+):(.*)\z/.match(line)) && directive?(match)
          nodoc = true if match[3] == 'nodoc'
          call_seq = take_call_seq(match[4], lines, match[1].size) if match[3] == 'call-seq'
        else
          text << line
        end
      end
      Comment.new(dedent(text), call_seq, nodoc)
    end

    def directive?(match)
      match[2] == ':' ? !match[4].start_with?(':') : COLON_LESS_DIRECTIVES.include?(match[3])
    end

    # The lines of a `call-seq`: the rest of its line and the lines indented
    # after it (taken out of `lines`), without the indentation of the first of
    # them, so that the lines continuing a signature stay indented under it.
    def take_call_seq(param, lines, base_indent)
      first_indent = lines.first.to_s[/\A */].size
      values = []
      if !lines.first.to_s.empty? && first_indent > base_indent
        values = lines.take_while { it.empty? || it[/\A */].size >= first_indent }
        lines.shift(values.size)
      end
      values = [param.strip, *values.map { it[first_indent..].to_s.rstrip }].reject(&:empty?)
      values.empty? ? nil : values
    end

    # The lines without the empty ones around them and without their common
    # indentation (nil when nothing is left).
    def dedent(lines)
      lines = lines.dup
      lines.shift while lines.first&.strip&.empty?
      lines.pop while lines.last&.strip&.empty?
      return nil if lines.empty?

      indent = lines.reject(&:empty?).map { it[/\A */].size }.min
      lines.map { it[indent..] || '' }.join("\n")
    end

    # The comment just before the line `line` (from 1) of the lines of a
    # source in Ruby, with `:nodoc:` after the code of the line; the directives
    # of RuboCop and the magic comments are not a part of it.
    def ruby_comment(lines, line)
      first = line - 1
      first -= 1 while first.positive? && lines[first - 1].match?(/\A\s*#/)
      found = lines[first...(line - 1)].grep_v(/\A\s*#\s*(rubocop:|frozen_string_literal:|-\*-)|\A#!/)
      comment = parse_comment(found.map { it.chomp.sub(/\A\s*#+/, '') })
      comment.nodoc ||= lines[line - 1].match?(/#\s*:nodoc:/)
      comment
    end

    # The offset of the `/* ... */` comment just before `offset` of a source
    # in C (with only spaces between them), or nil.
    def c_comment_offset(source, offset)
      before = source[0...offset].rstrip
      before.end_with?('*/') ? before.rindex('/*') : nil
    end

    # The `/* ... */` comment just before `offset` of a source in C (with only
    # spaces between them).
    def c_comment(source, offset)
      before = source[0...offset].rstrip
      start = before.end_with?('*/') ? before.rindex('/*') : nil
      return Comment.new(nil, nil, false) unless start

      lines = before[start..].sub(%r{\*+/\z}, '').lines.map do |line|
        # `--` and `++` after the `*` of a line, as at the head of a line.
        line.chomp.sub(/\A\s*\*?(?=(?:-{2,}|\+\+)\z)/, '').sub(%r{\A\s*(/\*+|\*)?}) { ' ' * it.size }
      end
      parse_comment(lines)
    end

    # ---- The model

    # The modules and the classes read from the sources, by their paths.
    class Model
      attr_reader :namespaces, :c_api

      def initialize(c_api = nil)
        @c_api = c_api
        @namespaces = {}
        @private_constants = {}
        @taken = []
      end

      def namespace(path, kind, file, superclass: nil)
        namespace = @namespaces[path] ||= Namespace.new(path:, kind:, files: [file], definitions: {}, nodoc: false, hidden: false)
        namespace.superclass = superclass if superclass
        namespace
      end

      # Adds an entry, in the place of an earlier one of the same name.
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
        constructor.signature = entry.signature&.map { it.sub(/\Ainitialize\b/, 'new') }
        constructor.origin = :initialize
        constructor.visibility = :public
        namespace.definitions[[:class_method, 'new']] = constructor
      end

      def set_visibility(namespace, kind, name, visibility)
        entry = namespace.definitions[[kind, name]]
        entry.visibility = visibility if entry
        @private_constants["#{namespace.path}::#{name}"] = visibility == :private if kind == :constant
      end

      # The constants that `namespace` takes from the module or the class
      # that `source` names in it: the ones of the names beginning with
      # `prefix`, by their names without it (when all the sources are read).
      def take_constants(namespace, source, prefix, doc:, file:, code:)
        @taken << [namespace, source, Family.new(doc:, file:, uses: [code], names_in_uses: false, language: :ruby, prefix:)]
      end

      def add_taken_constants
        @taken.each do |namespace, source, family|
          family.source = resolve(source, namespace.path)
          from = @namespaces[family.source] || raise(NotImplementedError, "#{family.file}: the module `#{source}` is not found")
          from.constants.select { it.name.start_with?(family.prefix) }.each do |constant|
            add(namespace, Entry.new(kind: :constant, name: constant.name.delete_prefix(family.prefix), code: family.uses.first,
                                     language: :ruby, file: family.file, origin: :def, visibility: :public, nodoc: false,
                                     c_names: [], family:))
          end
        end
      end

      # A constant that is a module or a class is not a constant of the
      # documentation (its comment is the description of the class), the
      # superclasses become paths, the files of the entries are added to the
      # file that defines the module or the class first, and the modules and
      # the classes in a hidden one are hidden.
      def finish
        add_taken_constants
        @namespaces.each_value do |namespace|
          namespace.definitions.delete_if do |(kind, name), entry|
            inner = kind == :constant && @namespaces["#{namespace.path}::#{name}"]
            next false unless inner

            inner.doc ||= entry.doc
            inner.nodoc ||= entry.nodoc
            true
          end
          namespace.superclass &&= resolve(namespace.superclass, namespace.path)
          namespace.files = [namespace.files.first, *namespace.definitions.each_value.map(&:file)].uniq
        end
        # After all the constants are seen.
        @namespaces.each_key { |path| @namespaces[path].hidden = hidden?(path) }
        self
      end

      # Whether a module or a class, or one around it, is not public.
      def hidden?(path)
        parts = path.split('::')
        (1..parts.size).any? do |size|
          outer = parts.take(size).join('::')
          @namespaces[outer]&.nodoc || @private_constants[outer] || parts[size - 1].start_with?('_')
        end
      end

      # The path of the module or the class that `name` names in `scope`.
      def resolve(name, scope)
        name = name.delete_prefix('::')
        parts = scope.split('::')
        parts.size.downto(0) do |size|
          path = [*parts.take(size), name].join('::')
          return path if @namespaces.key?(path)
        end
        name
      end

      def public_namespaces = @namespaces.values.reject(&:hidden).sort_by(&:path)

      # Whether `path` is the module of the C API, or a class in it.
      def c_api?(path) = !@c_api.nil? && (path == @c_api || path.start_with?("#{@c_api}::"))
    end

    # ---- The sources in Ruby

    # Reads a source in Ruby into the model.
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
      end

      def read = visit_all(@program.statements, Scope.new(nil, false, :public))

      def visit_all(statements, scope)
        return unless statements.is_a?(Prism::StatementsNode)

        statements.body.each { visit(it, scope) }
      end

      # Reads a statement. Returns the `[kind, name]` of the entries that it defines.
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

      def comment_of(node) = RubyApiDoc.ruby_comment(@lines, node.location.start_line)

      def path_in(scope, name) = [scope.namespace&.path, name.delete_prefix('::')].compact.join('::')

      def visit_namespace(node, scope)
        kind = node.is_a?(Prism::ClassNode) ? :class : :module
        superclass = node.superclass.slice if kind == :class && node.superclass
        namespace = @model.namespace(path_in(scope, node.constant_path.slice), kind, @file, superclass:)
        comment = comment_of(node)
        namespace.doc ||= comment.text
        namespace.nodoc ||= comment.nodoc
        visit_all(node.body, Scope.new(namespace, false, :public))
        visit_attribute_comments(node, namespace)
        []
      end

      # The comments of the attributes that the code of a module or a class
      # does not define by an `attr_reader` (e.g., the members of a
      # `Data.define`), as RDoc reads them: a comment of its own (not the one
      # of a statement, and not in a statement) that begins with the lines
      # `##` and `:attr_reader: NAME` (or `:attr_writer:`, `:attr_accessor:`,
      # `:attr:`), and the description after them.
      def visit_attribute_comments(node, namespace)
        statements = node.body.is_a?(Prism::StatementsNode) ? node.body.body : []
        inside = statements.map { it.location.start_line..it.location.end_line }
        line = node.location.start_line
        while (line += 1) < node.location.end_line
          next unless @lines[line - 1].match?(/\A\s*##\s*\z/) && inside.none? { it.cover?(line) }

          last = line
          last += 1 while @lines[last].to_s.match?(/\A\s*#/)
          # A comment just before a statement is the one of the statement.
          own = statements.none? { it.location.start_line == last + 1 }
          add_attribute_comment(namespace, @lines[line...last].map { it.chomp.sub(/\A\s*#+/, '') }) if own
          line = last
        end
      end

      def add_attribute_comment(namespace, lines)
        directive = lines.filter_map { /\A\s*:(attr|attr_reader|attr_writer|attr_accessor):\s*(\w+[?!]?)\s*\z/.match(it) }.first
        return unless directive

        comment = RubyApiDoc.parse_comment(lines)
        origins = ATTRIBUTES.fetch(directive[1] == 'attr' ? :attr_reader : directive[1].to_sym)
        defined = origins.filter_map { namespace.definitions[[:instance_method, it == :attr_writer ? "#{directive[2]}=" : directive[2]]] }
        # A member keeps how it is defined.
        return add_attribute(namespace, directive[2], origins, comment.text, :public, comment.nodoc) unless defined.any? { it.origin == :member }

        defined.each do |entry|
          entry.doc = comment.text
          entry.nodoc ||= comment.nodoc
        end
      end

      def visit_def(node, scope)
        return [] unless scope.namespace
        return [] if node.receiver && !node.receiver.is_a?(Prism::SelfNode)

        class_method = node.receiver || scope.singleton
        comment = comment_of(node)
        name = node.name.to_s
        entry = Entry.new(
          kind: class_method ? :class_method : :instance_method, name:,
          signature: comment.call_seq || ["#{name}#{"(#{node.parameters.slice})" if node.parameters}"],
          parameters: comment.call_seq ? nil : parameters_of(node.parameters),
          doc: comment.text, file: @file, origin: :def, nodoc: comment.nodoc, calls: calls_in(node.body),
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

      # The methods that the code calls by a name beginning with `_` (`_name`)
      # or on a constant (`CONSTANT.name`): the ones that may be methods in C.
      def calls_in(node)
        return [] unless node

        own = []
        if node.is_a?(Prism::CallNode)
          own << node.name.to_s if node.name.start_with?('_')
          own << "#{node.receiver.slice}.#{node.name}" if constant?(node.receiver)
        end
        (own + node.compact_child_nodes.flat_map { calls_in(it) }).uniq
      end

      def constant?(node) = node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

      def visit_constant(node, scope)
        comment = comment_of(node)
        code = RubyApiDoc.dedent(@lines[(node.location.start_line - 1)..(node.location.end_line - 1)].map(&:chomp))
        if scope.namespace
          entry = Entry.new(kind: :constant, name: node.name.to_s, code:, language: :ruby, doc: comment.text, file: @file,
                            origin: :def, visibility: :public, nodoc: comment.nodoc, c_names: [])
          @model.add(scope.namespace, entry)
        end
        visit_class_value(node, scope)
        scope.namespace ? [[:constant, node.name.to_s]] : []
      end

      # A constant of `Data.define(...)` or `Struct.new(...)` is a class with
      # the members as its attributes.
      def visit_class_value(node, scope)
        value = node.value
        return unless value.is_a?(Prism::CallNode) && value.receiver.is_a?(Prism::ConstantReadNode)

        base = value.receiver.name
        return unless (base == :Data && value.name == :define) || (base == :Struct && value.name == :new)

        namespace = @model.namespace(path_in(scope, node.name.to_s), :class, @file, superclass: base.to_s)
        origins = base == :Data ? %i[member] : %i[member attr_writer]
        symbols_of(value).each do |name|
          # The description of a member is the one of its comment (`:attr_reader: NAME`).
          doc = namespace.definitions[[:instance_method, name]]&.doc
          add_attribute(namespace, name, origins, doc, :public, false)
        end
        return unless value.block.is_a?(Prism::BlockNode)

        visit_all(value.block.body, Scope.new(namespace, false, :public))
        visit_attribute_comments(value.block, namespace)
      end

      def symbols_of(call)
        (call.arguments&.arguments || []).grep(Prism::SymbolNode).map(&:unescaped)
      end

      def add_attribute(namespace, name, origins, doc, visibility, nodoc, singleton: false)
        origins.map do |origin|
          method_name = origin == :attr_writer ? "#{name}=" : name
          kind = singleton ? :class_method : :instance_method
          parameters = origin == :attr_writer ? [[:req]] : []
          signature = [origin == :attr_writer ? "#{name}=(value)" : name]
          @model.add(namespace, Entry.new(kind:, name: method_name, signature:, parameters:, doc:, file: @file, origin:,
                                          visibility:, nodoc:, calls: []))
          [kind, method_name]
        end
      end

      def visit_call(node, scope)
        return [] if takes_constants?(node, scope)
        return [] unless scope.namespace && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode))

        if ATTRIBUTES.key?(node.name)
          comment = comment_of(node)
          names = (node.arguments&.arguments || []).filter_map { it.unescaped if it.respond_to?(:unescaped) }
          names.flat_map do |name|
            add_attribute(scope.namespace, name, ATTRIBUTES[node.name], comment.text, scope.visibility, comment.nodoc,
                          singleton: scope.singleton)
          end
        elsif VISIBILITIES.key?(node.name)
          visit_visibility(node, scope)
        else
          []
        end
      end

      # The constants taken from another module:
      # `MODULE.constants.grep(/\APREFIX/).each { const_set(...) }`, which
      # defines the constants of `MODULE` whose names begin with the prefix, by
      # their names without it, or `MODULE.constants.each { const_set(...) }`,
      # which defines all of them, by their names. Reads the statement if it
      # is one, and returns whether it is.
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

        code = RubyApiDoc.dedent(@lines[(node.location.start_line - 1)..(node.location.end_line - 1)].map(&:chomp))
        @model.take_constants(scope.namespace, constants.receiver.slice, prefix, doc: comment_of(node).text, file: @file, code:)
        true
      end

      # `private` and the like: without arguments, for the definitions after
      # it; with names or definitions, for them.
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

    # Reads the sources in C into the model: `sources` and `headers` are the
    # texts by their paths (the headers are read for the macros of the lists).
    class CReader
      # A function and a macro with parameters: `head` is the range of its
      # name and parameters (of a macro, of all its definition), `body` the
      # one of the body of a function.
      Function = Struct.new(:name, :parameters, :file, :offset, :head, :body, keyword_init: true)
      Macro = Struct.new(:name, :parameters, :file, :offset, :head, keyword_init: true)
      # A call: `variable` is the variable that it is assigned to, and
      # `declared` whether the variable is declared there (`VALUE x = ...`).
      Call = Struct.new(:name, :arguments, :file, :offset, :line_offset, :finish, :variable, :declared, keyword_init: true)

      NAMESPACES = {
        'rb_define_module' => [:module, nil, 0, nil], 'rb_define_module_under' => [:module, 0, 1, nil],
        'rb_define_class' => [:class, nil, 0, 1], 'rb_define_class_under' => [:class, 0, 1, 2]
      }.freeze
      # A function of a module (`rb_define_module_function`) is its public
      # singleton method (and a private method, for the ones that include it).
      METHODS = {
        'rb_define_method' => %i[instance_method public], 'rb_define_private_method' => %i[instance_method private],
        'rb_define_protected_method' => %i[instance_method protected], 'rb_define_singleton_method' => %i[class_method public],
        'rb_define_module_function' => %i[class_method public]
      }.freeze
      # The definitions that add nothing to the documentation.
      IGNORED = %w[rb_define_alloc_func].freeze

      def initialize(model, sources, headers = {})
        @model = model
        @sources = sources
        @code = sources.transform_values { CReader.without_comments(it) }
        @headers = headers
        # The paths of the modules and the classes by the variables: the ones
        # of the files, and the ones declared in a function (by the function).
        @variables = {}
        @locals = Hash.new { |hash, function| hash[function] = {} }
        # The functions by their names (for the functions of the methods), and
        # all of them (a name may be of a static function of each file). The
        # macros are of their files.
        @functions = {}
        @all_functions = []
        @macros = []
      end

      # The source with spaces in the place of its comments (the offsets are kept).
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

      def fail_at(call, message)
        line = @sources.fetch(call.file)[0...call.offset].count("\n") + 1
        raise NotImplementedError, "#{call.file}:#{line}: #{message}"
      end

      # Nothing of the module of the C API has a description: a `/* ... */`
      # comment just before `offset` of `file`, for what is in `path`, is an
      # error.
      def refuse_description(path, file, offset)
        return unless @model.c_api?(path)

        source = @sources.fetch(file)
        comment = RubyApiDoc.c_comment_offset(source, offset)
        return unless comment

        line = source[0...comment].count("\n") + 1
        raise NotImplementedError, "#{file}:#{line}: a description in `#{@model.c_api}` (remove the comment: the page links to the C API)"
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

      # The calls in the code that match `pattern` (a pattern of a name and
      # `(`), each with its arguments, the offset of its line, the offset
      # after it (with its `;`), and the variable that it is assigned to
      # (declared there when a type is before it).
      def calls_of(file, code, pattern)
        calls = []
        code.scan(pattern) do
          match = Regexp.last_match
          arguments, close = CReader.arguments_at(code, match.begin(0) + match[0].index('('))
          line_offset = (code.rindex("\n", match.begin(0)) || -1) + 1
          finish = code.match?(/\G\s*;/, close + 1) ? code.index(';', close) + 1 : close + 1
          before = code[line_offset...match.begin(0)]
          calls << Call.new(name: match[0][/\A\w+/], arguments:, file:, offset: match.begin(0), line_offset:, finish:,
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

      def comment_of(call) = RubyApiDoc.c_comment(@sources.fetch(call.file), call.line_offset)

      # The function around a call.
      def function_around(call) = @all_functions.find { it.file == call.file && it.body.cover?(call.offset) }

      # The path of the module or the class of a variable at a call: the one
      # of the variable declared in the function around the call, or the one of
      # the variable of the files.
      def path_of(variable, call)
        function = function_around(call)
        (function && @locals[function][variable]) || @variables[variable]
      end

      # The path of the class that the variable or the constant of Ruby in C
      # (`rb_cObject`, `rb_eStandardError`) names at a call.
      def class_of(variable, call)
        path_of(variable, call) || variable[/\Arb_[cem]([A-Z]\w*)\z/, 1]
      end

      # The modules and the classes: one in another is defined after it,
      # wherever its definition is.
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
            comment = comment_of(call)
            namespace.doc ||= comment.text
            namespace.nodoc ||= comment.nodoc
            function = call.declared && function_around(call)
            (function ? @locals[function] : @variables)[call.variable] = path if call.variable
          end
        end
      end

      # The module or the class of the variable `variable` at a call.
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
        source = @sources.fetch(function.file)
        refuse_description(namespace_of(call).path, function.file, function.offset)
        comment = RubyApiDoc.c_comment(source, function.offset)
        body = @code.fetch(function.file)[function.body]
        entry = Entry.new(
          kind:, name:, signature: comment.call_seq || [signature_of(call, name, function, arity, body)], arity:,
          doc: comment.text, file: function.file, function: function.name, origin: :c, visibility:, nodoc: comment.nodoc,
          c_names: body.scan(/\b[A-Za-z_]\w*\b/).uniq, calls: []
        )
        @model.add(namespace_of(call), entry)
      end

      # The signature of a method from its function: the names of its
      # parameters after the receiver, or the ones that `rb_scan_args` sets
      # (an optional one is `nil` when not given).
      def signature_of(call, name, function, arity, body)
        if arity >= 0
          parameters = function.parameters.drop(1)
          fail_at(call, "`#{function.name}` does not take #{arity} arguments") unless parameters.size == arity
          return parameters.empty? ? name : "#{name}(#{parameters.join(', ')})"
        end
        scan = arity == -1 && CReader.scan_args(body)
        "#{name}(#{scan || '*args'})"
      end

      def self.scan_args(body)
        open = body =~ /\brb_scan_args\(/
        return nil unless open

        arguments, = arguments_at(body, body.index('(', open))
        format = /\A"(\d)(\d)?(\*)?(\d)?(:)?(&)?"\z/.match(arguments[2])
        names = arguments.drop(3).map { it[/\A&(\w+)\z/, 1] }
        return nil unless format && names.all?

        required = names.shift(format[1].to_i)
        optional = names.shift(format[2].to_i).map { "#{it} = nil" }
        rest = format[3] ? ["*#{names.shift}"] : []
        post = names.shift(format[4].to_i)
        keywords = format[5] ? ["**#{names.shift}"] : []
        block = format[6] ? ["&#{names.shift}"] : []
        [*required, *optional, *rest, *post, *keywords, *block].join(', ')
      end

      def statement_of(call)
        RubyApiDoc.dedent(@sources.fetch(call.file)[call.line_offset...call.finish].lines.map(&:chomp))
      end

      def define_constant(call)
        name = string_of(call.arguments[1])
        return define_family(call) unless name

        refuse_description(namespace_of(call).path, call.file, call.line_offset)
        comment = comment_of(call)
        entry = Entry.new(kind: :constant, name:, code: statement_of(call), language: :c, doc: comment.text, file: call.file,
                          origin: :c, visibility: :public, nodoc: comment.nodoc,
                          c_names: call.arguments[2].scan(/\b[A-Za-z_]\w*\b/).uniq)
        @model.add(namespace_of(call), entry)
      end

      # The constants of a definer: the function or the macro around the
      # `rb_define_const` whose name is a parameter of it (in a macro, `#name`
      # or `&(#name)[sizeof("PREFIX") - 1]`, the name without the prefix). The
      # variable of the module of a macro is the one where the macro is called.
      # A call with a comment of its own begins a group of the constants of
      # the calls from it, described by that comment.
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
        doc = RubyApiDoc.c_comment(@sources.fetch(definer.file), definer.offset).text
        uses.group_by { |_, _, use| namespace_at(call.arguments[0], macro ? use : call) }.each do |namespace, group|
          refuse_description(namespace.path, definer.file, definer.offset)
          family = nil
          last = nil
          group.each do |constant, code, use|
            refuse_description(namespace.path, use.file, use.line_offset)
            # The items of a list are of one call.
            own = use.equal?(last) ? nil : comment_of(use).text
            last = use
            if own || family.nil?
              family = Family.new(definer: definer.name, file: definer.file, uses: [], doc: own || doc, names_in_uses: !macro,
                                  language: :c, by_prefix: !own.nil?)
            end
            family.uses << code unless family.uses.include?(code)
            @model.add(namespace, Entry.new(kind: :constant, name: constant.delete_prefix(prefix), code:, language: :c,
                                            file: definer.file, origin: :c, visibility: :public, nodoc: false, c_names: [], family:))
          end
        end
      end

      # The names that the calls of a definer give as its argument `index`,
      # each with its call as written and the call: the string literals of the calls of a
      # function (`literal`), or the identifiers of the calls of a macro (in
      # its file), also of the ones that a macro of a list makes
      # (`LIST(DEFINER)`, where `LIST(X)` calls `X` for each item).
      def uses_of(definer, index, literal)
        @code.flat_map do |file, code|
          next [] unless literal || file == definer.file

          direct = calls_of(file, code, /\b#{definer.name}\(/).reject { file == definer.file && definer.head.cover?(it.offset) }
          lists = calls_of(file, code, /\b\w+\(\s*#{definer.name}\s*\)/)
          (direct + lists).sort_by(&:offset).flat_map do |use|
            statement = statement_of(use)
            next list_items(use.name, index).map { [it, statement, use] } unless use.name == definer.name

            name = use.arguments[index]
            name = string_of(name) || fail_at(use, 'the name of the constant is not a string literal') if literal
            [[name, statement, use]]
          end
        end
      end

      # The arguments `index` of the calls that the macro `name(X)` of a
      # header (or of a source) makes of `X`.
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

    # The model of the sources: `c_sources`, `ruby_sources` and `headers` are
    # the texts by their paths (by default, the ones of the repository), and
    # `c_api` the path of the module of the C API (nil for none).
    def read(c_sources: files(C_SOURCES), ruby_sources: files(RUBY_SOURCES), headers: files(HEADERS), c_api: C_API)
      model = Model.new(c_api)
      CReader.new(model, c_sources, headers).read
      ruby_sources.each { |file, source| RubyReader.new(model, file, source).read }
      model.finish
    end

    def model = @model ||= read

    # The inputs of the documentation, for the rules of the generated files.
    def inputs
      [C_SOURCES, RUBY_SOURCES, HEADERS].flat_map { Dir[File.join(ROOT, it)] }.map { GeneratedFiles.source_path(it) }.sort +
        [GeneratedFiles.source_path(File.join(__dir__, 'api_doc.rb'))]
    end

    # The paths of the documented modules and classes.
    def namespace_paths = model.public_namespaces.map(&:path)

    # ---- The C API

    # Where a name of the C API is documented: its page (from docs/api), its
    # anchor, and whether it is called as a function.
    Target = Struct.new(:page, :anchor, :callable, keyword_init: true) do
      def to_s = anchor ? "#{page}##{anchor}" : page
    end

    # The names of the public C API (the declarations, the enumerators and
    # the headers as `include/NAME`), each with its place in its documentation.
    def c_index
      @c_index ||= begin
        names = ApiDoc.header_names('public')
        tree, macros = ApiDoc.parse(names)
        names.each_with_object({}) do |header, index|
          page = "c/#{header.delete_suffix('.h')}.md"
          index["include/#{header}"] = Target.new(page:, callable: false)
          seen = Hash.new(0)
          ApiDoc.groups(ApiDoc.entries_of(header, tree, macros).sort_by(&:offset)).each do |item|
            entries = item.is_a?(Array) ? item : [item]
            anchor = ApiDoc.anchor(item.is_a?(Array) ? "#{ApiDoc.prefix_of(item.map(&:name))}*" : item.name)
            # As GitHub numbers the anchors of the same headings.
            seen[anchor] += 1
            anchor = "#{anchor}-#{seen[anchor] - 1}" if seen[anchor] > 1
            entries.each do |entry|
              callable = entry.kind == :function || entry.code.match?(/\A#\s*define\s+\w+\(/)
              index[entry.name] ||= Target.new(page:, anchor:, callable:)
              entry.fields.each { |member, value, _| index[member] ||= Target.new(page:, anchor:, callable: false) if value }
            end
          end
        end
      end
    end

    # ---- Writing

    # The page of a module or a class, from docs/api.
    def page_path(path) = "ruby/#{path.gsub('::', '/')}.md"

    def relative(from, to) = Pathname(to.to_s).relative_path_from(Pathname(from).dirname).to_s

    # Writes the pages of a model with the places of the names of the C API
    # (`c_index`).
    class Writer
      def initialize(model, c_index)
        @model = model
        @c_index = c_index
        @pages = model.public_namespaces.to_h { [it.path, RubyApiDoc.page_path(it.path)] }
      end

      def generated_line = "<!-- #{NOTICE} -->"

      def link(from, name)
        target = @c_index[name] || @pages[name]
        target && target != from ? "[`#{name}`](#{RubyApiDoc.relative(from, target)})" : "`#{name}`"
      end

      # The text with links at the names in backticks of the C API and of the
      # documented modules and classes (out of the blocks of code).
      def linked(from, text)
        text.split(/(^```.*?^```$)/m).each_slice(2).map do |prose, code|
          "#{prose.gsub(/(?<!\[)`([^`\n]+)`/) { link(from, Regexp.last_match(1)) }}#{code}"
        end.join
      end

      # The method in C that a method in Ruby of `namespace` calls as `name`
      # (`_name`, a method of its class, or `CONSTANT.name`, a function of a
      # module), with its name as written in the page `from`.
      def callee(from, namespace, entry, name)
        constant, function = name.split('.', 2)
        unless function
          kinds = entry.kind == :class_method ? %i[class_method instance_method] : %i[instance_method class_method]
          found = kinds.filter_map { namespace.definitions[[it, name]] }.find { it.origin == :c }
          return found && [found, "`#{name}`"]
        end
        target = @model.namespaces[@model.resolve(constant, namespace.path)]
        found = target&.definitions&.[]([:class_method, function])
        return nil unless found&.origin == :c

        page = @pages[target.path]
        label = "`#{target.path}.#{function}`"
        [found, page ? "[#{label}](#{RubyApiDoc.relative(from, page)}##{ApiDoc.anchor(function)})" : label]
      end

      # The functions of the C API that the function of a method calls; of a
      # method in Ruby, the ones of the methods in C that it calls (and these
      # methods as written).
      def c_calls(from, namespace, entry)
        return [entry.c_names.select { @c_index[it]&.callable }, []] if entry.origin == :c

        through = (entry.calls || []).filter_map { callee(from, namespace, entry, it) }
        [through.flat_map { |found, _| found.c_names.select { @c_index[it]&.callable } }.uniq, through.map(&:last)]
      end

      # Where an entry is defined, and the C API that it is made of.
      def source_line(from, namespace, entry)
        how = { attr_reader: 'An attribute, defined', attr_writer: 'An attribute, defined', member: 'A member, defined' }
        line = "#{how.fetch(entry.origin, 'Defined')} in `#{entry.file}`"
        line += " (`#{entry.function}`)" if entry.function
        line += ' (`initialize`)' if entry.origin == :initialize
        if entry.kind == :constant
          names = entry.c_names.select { @c_index.key?(it) }
          return names.empty? ? "#{line}." : "#{line}, from #{names.map { link(from, it) }.join(', ')}."
        end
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

      # The constants: the ones of a definer together, and the runs without a
      # description that share a prefix together (as the declarations of the
      # C API).
      def constant_items(namespace)
        families, singles = namespace.constants.partition(&:family)
        ApiDoc.groups(singles) + families.group_by(&:family).values
      end

      def self.title_of(item)
        return "`#{item.name}`" unless item.is_a?(Array)

        family = item.first.family
        return "`#{ApiDoc.prefix_of(item.map(&:name))}*` (#{item.size} constants)" unless family
        return "The constants #{Writer.taken(family)}`#{family.source}` (#{item.size} constants)" if family.source
        return "The constants of `#{family.definer}` (#{item.size} constants)" unless family.by_prefix

        item.size == 1 ? "`#{item.first.name}`" : "`#{ApiDoc.prefix_of(item.map(&:name))}*` (#{item.size} constants)"
      end

      # The constants of a family that are taken from its source, up to the
      # name of the source: the ones of a prefix, or all of them.
      def self.taken(family) = family.prefix.empty? ? 'of ' : "`#{family.prefix}*` of "

      def write_constant(out, from, namespace, item)
        out.puts "### #{Writer.title_of(item)}"
        out.puts
        if !item.is_a?(Array)
          write_code(out, item.language, item.code)
          write_description(out, from, item.doc)
          out.puts source_line(from, namespace, item)
        elsif (family = item.first.family)
          write_code(out, family.language || :c, family.uses.join("\n"))
          write_description(out, from, family.doc)
          unless family.names_in_uses
            out.puts item.map { "`#{it.name}`" }.join(",\n")
            out.puts
          end
          if family.source
            out.puts "Defined in `#{family.file}`, from the constants #{Writer.taken(family)}#{link(from, family.source)}."
          else
            out.puts "Defined in `#{family.file}` (`#{family.definer}`)."
          end
        else
          item.chunk_while { |a, b| a.language == b.language }.each { |run| write_code(out, run.first.language, run.map(&:code).join("\n")) }
          out.puts "#{item.size} constants without a description."
          out.puts
          names = item.flat_map(&:c_names).uniq.select { @c_index.key?(it) }
          files = item.map { "`#{it.file}`" }.uniq.join(', ')
          out.puts names.empty? ? "Defined in #{files}." : "Defined in #{files}, from #{names.map { link(from, it) }.join(', ')}."
        end
        out.puts
      end

      def write_method(out, from, namespace, entry)
        out.puts "### `#{entry.kind == :class_method ? '.' : '#'}#{entry.name}`"
        out.puts
        write_code(out, 'ruby', entry.signature.join("\n"))
        write_description(out, from, entry.doc)
        out.puts source_line(from, namespace, entry)
        out.puts
      end

      # ---- The module of the C API: its items by the items of the C API

      def snake_case(name) = name.gsub(/([a-z0-9])([A-Z])/, '\1_\2').downcase

      # The type of the C API that a class in the module of the C API holds:
      # `nk_NAME_t` (e.g., `nk_head_cache_t` for `HeadCache`).
      def c_type_of(namespace) = "nk_#{snake_case(namespace.name)}_t"

      # The name of the C API that an entry of the module of the C API, or of
      # a class in it, is of: `nk_NAME` for the function `NAME` (a function, or
      # a type for the function that reads its fields) and `NK_NAME` for the
      # constant `NAME` of the module; the variable `nk_CLASS_NAME` for the
      # constant `NAME` of a class (e.g., `nk_encoding_utf_8`).
      def c_name_of(namespace, entry)
        if namespace.path == @model.c_api
          entry.kind == :constant ? "NK_#{entry.name}" : "nk_#{entry.name}"
        elsif entry.kind == :constant
          "#{c_type_of(namespace).delete_suffix('_t')}_#{entry.name.downcase}"
        else
          raise NotImplementedError, "#{entry.file}: no item of the C API for the method `#{entry.name}` of `#{namespace.path}`"
        end
      end

      # The link to the name `name` of the C API, which is an error when the
      # C API has no such name.
      def c_link(from, name, of)
        target = @c_index[name] || raise(NotImplementedError, "the C API has no `#{name}`, for `#{of}`")
        "[`#{name}`](#{RubyApiDoc.relative(from, target)})"
      end

      def write_c_api_constants(out, from, namespace)
        return if namespace.constants.empty?

        out.puts '## Constants'
        out.puts
        name = ->(entry) { c_name_of(namespace, entry) }
        line = ->(entry) { "- `#{entry.name}`: #{c_link(from, name.call(entry), "#{namespace.path}::#{entry.name}")}" }
        # The constants of one place of the C API (e.g., the values of an
        # enumeration) are together, in the runs of their names that share a
        # prefix (as the declarations of the C API without a description).
        entries = namespace.constants.map { it.dup.tap { |entry| entry.doc = nil } }
        places = entries.group_by { @c_index[name.call(it)].to_s }.values
        singles, groups = places.flat_map { ApiDoc.groups(it) }.partition { !it.is_a?(Array) }
        singles.each { out.puts line.call(it) }
        out.puts unless singles.empty?
        groups.each do |group|
          out.puts "### `#{ApiDoc.prefix_of(group.map(&:name))}*` (#{group.size} constants)"
          out.puts
          group.each { out.puts line.call(it) }
          out.puts
        end
      end

      # The page of the module of the C API, or of a class in it: no
      # descriptions, and each item with the link to the item of the C API.
      def write_c_api_page(out, from, namespace)
        if namespace.path != @model.c_api
          out.puts c_link(from, c_type_of(namespace), namespace.path)
          out.puts
        end
        write_inner(out, from, namespace.path)
        write_c_api_constants(out, from, namespace)
        [['Class methods', namespace.class_methods, '.'], ['Instance methods', namespace.instance_methods, '#']].each do |title, entries, mark|
          next if entries.empty?

          out.puts "## #{title}"
          out.puts
          entries.each do |entry|
            out.puts "### `#{mark}#{entry.name}`"
            out.puts
            write_code(out, 'ruby', entry.signature.join("\n"))
            out.puts c_link(from, c_name_of(namespace, entry), "#{namespace.path}#{mark}#{entry.name}")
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

      def self.undocumented(namespace, constant_items)
        items = namespace.doc ? [] : ["the #{namespace.kind} itself"]
        items += constant_items.filter_map do |item|
          documented = item.is_a?(Array) ? item.first.family&.doc : item.doc
          title_of(item).sub(/\AThe constants/, 'the constants') unless documented
        end
        items + [[namespace.class_methods, '.'], [namespace.instance_methods, '#']].flat_map do |entries, mark|
          entries.reject(&:doc).map { "`#{mark}#{it.name}`" }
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
        return write_c_api_page(out, from, namespace) if @model.c_api?(path)

        write_description(out, from, namespace.doc)
        write_inner(out, from, path)
        constants = constant_items(namespace)
        unless constants.empty?
          out.puts '## Constants'
          out.puts
          constants.each { write_constant(out, from, namespace, it) }
        end
        [['Class methods', namespace.class_methods], ['Instance methods', namespace.instance_methods]].each do |title, entries|
          next if entries.empty?

          out.puts "## #{title}"
          out.puts
          entries.each { write_method(out, from, namespace, it) }
        end
        undocumented = Writer.undocumented(namespace, constants)
        return if undocumented.empty?

        out.puts '## Without a description'
        out.puts
        undocumented.each { out.puts "- #{it}" }
        out.puts
      end

      def write_index(out)
        from = 'ruby/README.md'
        namespaces = @model.public_namespaces
        out.puts generated_line
        out.puts
        out.puts '# The API of the Ruby extension of Naraku'
        out.puts
        out.puts 'The documentation of the modules and the classes of the Ruby extension, made'
        out.puts 'from the definitions and the comments of its sources in C (`ext/naraku/`)'
        out.puts "and in Ruby (`lib/`) (`rake doc`, `#{GeneratedFiles.source_path(__FILE__)}`)."
        out.puts 'The public constants and methods only: not the methods whose names begin'
        out.puts 'with `_`, the private ones, and the ones with `:nodoc:`.'
        out.puts
        if @pages.key?('Naraku::C')
          out.puts "#{link(from, 'Naraku::C')} is the C API as it is, function by function, defined in C. The other"
          out.puts 'modules and classes are the API of the extension for its users, defined in'
          out.puts 'Ruby by the functions of `Naraku::C`.'
          out.puts
        end
        out.puts '| Module or class | Constants | Class methods | Instance methods | Without a description |'
        out.puts '|---|--:|--:|--:|--:|'
        namespaces.each do |namespace|
          entries = namespace.public_entries_of_all_kinds
          missing = entries.count { (it.family ? it.family.doc : it.doc).nil? } + (namespace.doc ? 0 : 1)
          # The module of the C API and the classes in it have no descriptions.
          missing = 0 if @model.c_api?(namespace.path)
          out.puts "| [#{namespace.path}](#{RubyApiDoc.relative(from, @pages.fetch(namespace.path))}) | " \
                   "#{namespace.constants.size} | #{namespace.class_methods.size} | #{namespace.instance_methods.size} | #{missing} |"
        end
        out.puts
        out.puts '## Without a description'
        out.puts
        namespaces.each do |namespace|
          next if @model.c_api?(namespace.path)

          items = Writer.undocumented(namespace, constant_items(namespace))
          next if items.empty?

          out.puts "- [#{namespace.path}](#{RubyApiDoc.relative(from, @pages.fetch(namespace.path))}): #{items.join(', ')}"
        end
        out.puts
        out.puts '## Writing the descriptions'
        out.puts
        out.puts CONVENTIONS
      end
    end

    # The page of the module or the class `path` (docs/api/ruby/PATH.md, with
    # `/` for `::`).
    def page(out, path) = Writer.new(model, c_index).write_page(out, path)

    # The index of the modules and the classes (docs/api/ruby/README.md).
    def index(out) = Writer.new(model, {}).write_index(out)
  end
end
