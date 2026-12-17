# frozen_string_literal: true

require_relative 'runtime'
require_relative 'c_api/bindings'
require_relative 'checker'
require_relative 'evaluator/initialization'
require_relative 'translation'

module Kikyo
  # All translation settings belong to a project. Two projects can use the same Ruby sources.
  class Project
    attr_reader :hosts, :root, :prefix, :import_headers, :include_dirs, :runtime, :bindings, :description, :guard, :clang, :signatures, :overlays,
                :only_signatures, :allow_recursion, :generated_methods, :method_sets, :arenas

    def initialize(prefix:, root: nil, include_dirs: [], runtime: Runtime.standard(prefix:), bindings: CApi::Bindings.new, # rubocop:disable Metrics/ParameterLists
                   hosts: [], signatures: [], overlays: [], only_signatures: false, allow_recursion: false,
                   description: nil, guard: nil, import_headers: true, clang: ENV.fetch('CLANG', 'clang'))
      @arenas = {}
      @hosts = hosts
      @signatures = signatures
      @overlays = overlays
      @only_signatures = only_signatures
      @allow_recursion = allow_recursion
      @prefix = Names.identifier(prefix)
      @root = root.to_s.split('::').freeze
      @include_dirs = include_dirs.map { File.expand_path(it) }.freeze
      @runtime = runtime
      @bindings = bindings
      @description = description
      @import_headers = import_headers
      @guard = guard && Names.identifier(guard)
      @clang = clang
      @headers = {}
      @generated_methods = {}
      @method_sets = {}
    end

    # An Array used alongside Methods via receiver[index]. A host may
    # store only a contiguous window of the original Ruby array.
    class ArrayBinding
      attr_reader :receiver, :target

      def initialize(receiver, element, offset, writer:)
        @receiver = receiver
        @target = Types::ArrayTarget.new(Types::Array.new(Types::INTS.fetch(element)), offset, writer)
      end
    end

    class ArrayWriter < ArrayBinding
      def initialize(method, element:)
        raise ArgumentError, 'expected a bound Array#[]=' unless method.is_a?(Method) && method.owner == Array && method.name == :[]=
        raise ArgumentError, 'cannot write to a frozen array' if method.receiver.frozen?

        super(method.receiver, element, 0, writer: true)
      end
    end

    class ArrayReader < ArrayBinding
      def initialize(receiver, element:, offset: 0)
        raise ArgumentError, 'expected an array' unless receiver.is_a?(Array)
        raise ArgumentError, 'invalid array offset' unless offset.is_a?(Integer) && offset.between?(0, receiver.size)

        super(receiver, element, offset, writer: false)
      end
    end

    # Bind a closed set of methods to an RBS alias. The generated value
    # stores a target tag and a pointer to the actual receiver.
    def bind_methods(name, methods)
      raise ArgumentError, "duplicate method set #{name}" if method_sets.key?(name)
      raise ArgumentError, "empty method set #{name}" if methods.empty?

      method_sets[name] = methods.map { it.is_a?(ArrayBinding) ? it.target : Types::MethodTarget.key(it) }.uniq
    end

    MethodSources = Data.define(:from, :call, :argument, :offsets, :extra)

    def infer_methods(name, from:, call:, argument:, offsets: {}, extra: [])
      raise ArgumentError, "duplicate method set #{name}" if method_sets.key?(name)
      raise ArgumentError, 'expected a positional argument' unless argument.is_a?(Integer) && argument >= 0
      raise ArgumentError, 'expected nonnegative array offsets' unless offsets.values.all? { it.is_a?(Integer) && it >= 0 }

      method_sets[name] = MethodSources.new(from, call, argument, offsets, extra)
    end

    # Without a host selector the context owns a resettable arena.
    def bind_arena(method, selector = nil)
      raise ArgumentError, 'a managed arena requires a managed context' unless selector || runtime.managed_context

      raise ArgumentError, "duplicate arena for #{method}" if @arenas.key?(method)

      @arenas[method] = selector ? Names.identifier(selector) : @arenas.values.grep(Integer).size
    end

    # Run a trusted generator once. Its output is parsed, never evaluated.
    # A generator intended for instance_eval may emit def self.name.
    def add_instance_methods(owner)
      source = yield
      raise ArgumentError, 'expected generated Ruby source as a String' unless source.is_a?(String)

      file = Program::SourceFile.new("(generated for #{owner})", source)
      definitions = file.prism.value.statements&.body || []
      raise ArgumentError, "no generated methods for #{owner}" if definitions.empty?

      methods = generated_methods.fetch(owner, {}).dup
      definitions.each do |node|
        unless node.is_a?(Prism::DefNode) && (!node.receiver || node.receiver.is_a?(Prism::SelfNode))
          raise Error.at(file.path, node, 'expected def name or def self.name')
        end
        raise Error.at(file.path, node, "duplicate generated method #{owner}##{node.name}") if methods.key?(node.name)

        node = node.copy(receiver: nil, operator_loc: nil) if node.receiver
        methods[node.name] = [file, node]
      end
      generated_methods[owner] = methods
    end

    def only_signatures?(path)
      only_signatures.is_a?(Array) ? only_signatures.include?(path) : only_signatures
    end

    def local_name(name) = name.to_s == runtime.parameter ? "#{name}_" : Names.local_name(name)

    def translate(paths, sources: {})
      program = Program.new(paths, sources:, project: self)
      [program, Checker.new(program).check_all]
    end

    def compile(paths, sources: {}) = Translation.new(*translate(paths, sources:))

    # A standalone consumer of C declarations needs no Ruby source or IR.
    def api(header:, prefix:, namespace:)
      mod = CApi.new(namespace.split('::'), nil, prefix, header)
      CApi::Mapping.new(headers(Array(header), [prefix]), [mod], project: self)
    end

    def headers(headers, prefixes)
      @headers[[headers, prefixes]] ||= CApi::Headers.new(headers, prefixes, include_dirs:, clang:)
    end
  end
end
