# frozen_string_literal: true

require 'json'
require 'open3'

module Kikyo
  # The declarations of the C API that the translated methods call, read
  # from the headers by clang. The value of a macro is evaluated by clang
  # when it is asked for, as an enumerator of its own.
  class Headers
    # An error of clang, or of a macro that is not an integer constant.
    class Error < StandardError; end

    CLANG = ENV.fetch('CLANG', 'clang')

    INCLUDE_DIR = File.expand_path('../../../include', __dir__)

    UNIT = "#include <naraku/internal/compiler_runtime.h>\n"

    NAME = /\A(?:nk|ink|NK|INK)_\w+\z/

    # A type of C as clang writes it. `name` is nil for a type out of the
    # forms of `TYPE`, as a pointer to a function.
    Type = Data.define(:text, :name, :const, :pointers, :length) do
      def to_s = text
      def pointer? = pointers.positive?
      def array? = !length.nil?

      # The type pointed to by a pointer, or the element of a fixed array.
      def target = with(text: [('const ' if const), name].compact.join, pointers: [pointers - 1, 0].max, length: nil)
    end

    # The form of the types of C.
    TYPE = /\A(?<const>const[ ])?(?<name>(?:(?:struct|enum|union)[ ])?[A-Za-z_]\w*(?:[ ][A-Za-z_]\w*)*?)
            (?:\s*(?<pointers>\*+)(?:const)?)?(?:\[(?<length>\d+)\])?\z/x

    def self.type(text)
      text = text.strip
      match = TYPE.match(text)
      return Type.new(text:, name: nil, const: false, pointers: 0, length: nil) unless match

      Type.new(text:, name: match[:name], const: !match[:const].nil?, pointers: match[:pointers].to_s.size,
               length: match[:length]&.to_i)
    end

    # A parameter of a function, whose name is nil if the header gives none.
    Param = Data.define(:name, :type)

    Function = Data.define(:name, :return_type, :params)

    Field = Data.define(:name, :type)

    # A struct of a typedef: its fields, or nil if the headers do not define
    # it.
    Struct = Data.define(:name, :fields) do
      def complete? = !fields.nil?
      def field(name) = fields&.find { it.name == name.to_s }
    end

    # An enum of a typedef: its enumerators and their values, in their order.
    Enum = Data.define(:name, :enumerators)

    # The headers of the include directory of the repository, read once.
    def self.default = (@default ||= {})[[INCLUDE_DIR, CLANG]] ||= new

    attr_reader :functions, :structs, :enums, :typedefs

    def initialize(include_dir = INCLUDE_DIR, clang: CLANG)
      @include_dir = include_dir
      @clang = clang
      @functions = {}
      @structs = {}
      @enums = {}
      @typedefs = {}
      # The enumerators of all the enums: their names to `[enum, value]`,
      # the enum nil for an enum without a typedef.
      @enumerators = {}
      # The enumerators of each enum, by the id of its declaration.
      @enum_lists = {}
      read_tree(JSON.parse(run(%w[-Xclang -ast-dump=json -fsyntax-only], UNIT)))
      @macros = run(%w[-E -dM], UNIT).lines.filter_map { it[/\A#define (\w+)(?=[ \n])/, 1] }.grep(NAME).to_h { [it, true] }
      @macro_values = {}
    end

    def function(name) = @functions[name]
    def struct(name) = @structs[name]
    def enum(name) = @enums[name]

    # The type that a typedef of another type (an integer) names.
    def typedef(name) = @typedefs[name]

    # The enum of an enumerator and its value, or nil. The enum is nil for an
    # enum without a typedef.
    def enumerator(name) = @enumerators[name]

    # Whether `name` is an object-like macro of the headers.
    def macro?(name) = @macros.key?(name)

    def macros = @macros.keys

    # The values of the macros `names`, evaluated by clang in one run for
    # those not evaluated before; a macro that is not an integer constant has
    # nil.
    def macro_values(names)
      missing = names.uniq.select { macro?(it) && !@macro_values.key?(it) }
      evaluate(missing) unless missing.empty?
      names.to_h { [it, @macro_values[it]] }
    end

    def macro_value(name) = macro_values([name])[name]

    private

    def run(args, input)
      out, err, status = Open3.capture3(@clang, '-x', 'c', '-std=c99', "-I#{@include_dir}", *args, '-', stdin_data: input)
      raise Error, "clang failed: #{err}" unless status.success?

      out
    end

    def read_tree(tree)
      decls = tree.fetch('inner', [])
      by_id = decls.to_h { [it['id'], it] }
      # The complete definitions of the structs by their tags, as a typedef may
      # name the struct before its definition.
      complete = decls.select { it['kind'] == 'RecordDecl' && it['completeDefinition'] && it['name'] }.to_h { [it['name'], it] }
      decls.each do |decl|
        case decl['kind']
        when 'EnumDecl' then read_enumerators(decl)
        when 'FunctionDecl' then read_function(decl)
        end
      end
      # The typedefs, after the enumerators of the enums that they name.
      decls.select { it['kind'] == 'TypedefDecl' && it['name'].match?(NAME) }.each { read_typedef(it, by_id, complete) }
    end

    def read_enumerators(decl)
      value = -1
      list = []
      decl.fetch('inner', []).each do |constant|
        next unless constant['kind'] == 'EnumConstantDecl'

        explicit = constant_value(constant)
        value = explicit.nil? ? value + 1 : explicit
        list << [constant['name'], value]
      end
      @enum_lists[decl['id']] = list
      list.each { |name, v| @enumerators[name] = [nil, v] }
    end

    # The value of the first `ConstantExpr` in `node`, or nil.
    def constant_value(node)
      return Integer(node['value']) if node['kind'] == 'ConstantExpr' && node['value']

      node.fetch('inner', []).each do |child|
        found = constant_value(child)
        return found unless found.nil?
      end
      nil
    end

    def read_function(decl)
      name = decl['name']
      return unless name.match?(NAME)

      return_type = Headers.type(decl.dig('type', 'qualType').to_s[/\A[^(]*/])
      params = decl.fetch('inner', []).select { it['kind'] == 'ParmVarDecl' }.map do |param|
        Param.new(name: param['name'], type: Headers.type(param.dig('type', 'qualType')))
      end
      known = @functions[name]
      @functions[name] = Function.new(name:, return_type:, params:) if known.nil? || known.params.any? { it.name.nil? }
    end

    def read_typedef(decl, by_id, complete)
      name = decl['name']
      tag = tag_type(decl)
      case tag && tag['kind']
      when 'EnumType'
        list = @enum_lists.fetch(tag.dig('decl', 'id'), [])
        enum = Enum.new(name:, enumerators: list.to_h)
        @enums[name] = enum
        list.each { |constant, value| @enumerators[constant] = [enum, value] }
      when 'RecordType'
        record = by_id[tag.dig('decl', 'id')]
        record = complete.fetch(record['name'], record) if record&.[]('name') && !record['completeDefinition']
        fields =
          if record&.[]('completeDefinition')
            record.fetch('inner', []).select { it['kind'] == 'FieldDecl' }.map do |field|
              Field.new(name: field['name'], type: Headers.type(field.dig('type', 'qualType')))
            end
          end
        @structs[name] = Struct.new(name:, fields:)
      else
        @typedefs[name] = Headers.type(decl.dig('type', 'qualType'))
      end
    end

    # The type of an enum or a struct that a typedef names, or nil.
    def tag_type(node)
      return node if %w[EnumType RecordType].include?(node['kind'])

      node.fetch('inner', []).each do |child|
        next if child['kind'].to_s.end_with?('Comment')

        found = tag_type(child)
        return found if found
      end
      nil
    end

    # Evaluates the macros `names`, each the value of an enumerator of its
    # own. If clang fails, a macro that is not an integer constant fails it:
    # each is evaluated alone, and those that fail have nil.
    def evaluate(names)
      source = UNIT + names.each_with_index.map { |name, i| "enum { kikyo_value_#{i} = (#{name}) };\n" }.join
      begin
        out = run(%w[-w -Xclang -ast-dump=json -Xclang -ast-dump-filter=kikyo_value_ -fsyntax-only], source)
      rescue Error
        raise if names.size == 1

        names.each do |name|
          evaluate([name])
        rescue Error
          @macro_values[name] = nil
        end
        return
      end
      values = out.split(/^(?=\{)/).to_h do |part|
        node = JSON.parse(part)
        [node['name'], constant_value(node)]
      end
      names.each_with_index { |name, i| @macro_values[name] = values.fetch("kikyo_value_#{i}") }
    end
  end
end
