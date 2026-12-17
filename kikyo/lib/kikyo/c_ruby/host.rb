# frozen_string_literal: true

require 'rbs'
require_relative '../error'
require_relative '../types'

module Kikyo
  class CRuby
    # Bridge borrowed Ruby objects into an ordinary Kikyo C module. Direct
    # field access and Ruby dispatch are separate operations in the signature.
    class Host
      Function = Data.define(:signature, :body, :operation)
      VALUE = 'value_t'

      attr_reader :prefix, :receivers

      def initialize(path, prefix:, expressions: {}, source: File.read(path))
        @path = path
        @prefix = Names.identifier(prefix)
        integers = Types::INTS.transform_values(&:c).select { |_, c| INTEGERS.key?(c) }
        @types = integers.transform_keys(&:to_s).merge('bool' => 'bool', 'void' => 'void', VALUE => "#{prefix}_value_t")
        @expressions = expressions.transform_keys(&:to_s)
        @functions = {}
        @receivers = {}
        buffer = RBS::Buffer.new(name: path.to_s, content: source)
        declarations = RBS::Parser.parse_signature(buffer).last
        raise Error.new(path, 1, 'expected a single host module') unless declarations.one? && declarations.first.is_a?(RBS::AST::Declarations::Module)

        aliases, members = declarations.first.members.partition { it.is_a?(RBS::AST::Members::Alias) }
        members.each { register(it) }
        aliases.each do |member|
          @member = member
          invalid('expected an instance alias') unless member.kind == :instance && member.annotations.empty?
          bind(member.new_name, @receivers.fetch(member.old_name) { invalid("unknown host method #{member.old_name}") })
        end
        @receivers.freeze
        raise Error.new(path, 1, "unused host expressions: #{@expressions.keys.join(', ')}") unless @expressions.empty?
      end

      def function_names = @functions.keys.map { "#{@prefix}_#{it}" }

      def write(directory, include_header: nil)
        File.open(File.join(directory, "#{@prefix}.h"), 'w') do |out|
          out.puts '#pragma once', '#include <stdint.h>', '#include <stddef.h>', '#include <stdbool.h>'
          out.puts "typedef struct { size_t bits; } #{@prefix}_value_t;"
          @functions.each_value { |fn| out.puts "#{fn.signature};" }
        end
        File.open(File.join(directory, "#{@prefix}.c"), 'w') do |out|
          out.puts '#include <ruby.h>', %(#include "#{@prefix}.h")
          out.puts %(#include "#{include_header}") if include_header
          out.puts '_Static_assert(sizeof(VALUE) == sizeof(size_t), "host handle must hold a Ruby VALUE");'
          if @functions.values.any? { it.operation == :array }
            out.puts <<~C
              static inline VALUE checked_#{@prefix}_array(VALUE value) {
                if (!RB_TYPE_P(value, T_ARRAY)) Check_Type(value, T_ARRAY);
                return value;
              }
            C
          end
          if block_given?
            yield out, @functions
          else
            @functions.each_value { |fn| out.puts "#{fn.signature} { #{fn.body}; }" }
          end
        end
      end

      private

      def invalid(message) = raise Error.at(@path, @member, message)

      def register(member)
        @member = member
        case member
        when RBS::AST::Members::AttrReader, RBS::AST::Members::AttrWriter, RBS::AST::Members::AttrAccessor
          field(member)
        when RBS::AST::Members::MethodDefinition then method_binding(member)
        else invalid('expected a host attribute or method')
        end
      end

      def type(node, result: false)
        name = node.to_s
        invalid("unsupported host type #{name}") unless @types.key?(name) && (result || name != 'void')
        name
      end

      def define(name, inputs, result, expression, operation)
        invalid("invalid host name #{name}") unless /\A[a-zA-Z_]\w*\z/.match?(name)
        invalid("duplicate host function #{name}") if @functions.key?(name)

        args = inputs.each_with_index.map { |t, i| "#{@types.fetch(t)} x#{i}" }
        signature = "#{@types.fetch(result)} #{@prefix}_#{name}(#{args.empty? ? 'void' : args.join(', ')})"
        body = result == 'void' ? expression : "return #{expression}"
        @functions[name] = Function.new(signature, body, operation)
      end

      def from_ruby(t, expr)
        case t
        when 'void' then expr
        when VALUE then "(#{@prefix}_value_t){#{expr}}"
        when 'bool' then "RTEST(#{expr})"
        else "#{INTEGERS.fetch(@types.fetch(t)).first}(#{expr})"
        end
      end

      def to_ruby(t, i)
        case t
        when VALUE then "(VALUE)x#{i}.bits"
        when 'bool' then "(x#{i} ? Qtrue : Qfalse)"
        else "#{INTEGERS.fetch(@types.fetch(t)).last}(x#{i})"
        end
      end

      def bind(method, function)
        invalid("duplicate host method #{method}") if @receivers.key?(method)

        @receivers[method] = function
      end

      def field(member)
        invalid('expected an instance attribute backed by an ivar') unless member.kind == :instance && member.ivar_name != false && member.annotations.empty?
        name = member.name.to_s
        t = type(member.type)
        args = %(#{to_ruby(VALUE, 0)}, rb_intern("#{member.ivar_name || "@#{name}"}"))
        unless member.is_a?(RBS::AST::Members::AttrWriter)
          define(name, [VALUE], t, from_ruby(t, "rb_ivar_get(#{args})"), :field)
          bind(member.name, name)
        end
        return if member.is_a?(RBS::AST::Members::AttrReader)

        define("set_#{name}", [VALUE, t], 'void', "rb_ivar_set(#{args}, #{to_ruby(t, 1)})", :field)
        bind(:"#{name}=", "set_#{name}")
      end

      def method_binding(member)
        invalid('expected one host signature and operation') unless member.overloads.one? && member.annotations.one? && !member.overloading?
        method = member.overloads.first.method_type
        fn = method.type
        unless fn.is_a?(RBS::Types::Function) && method.type_params.empty? && !method.block && !fn.has_keyword? &&
               fn.optional_positionals.empty? && !fn.rest_positionals && fn.trailing_positionals.empty?
          invalid('host methods require fixed positional arguments')
        end
        inputs = fn.required_positionals.map { type(it.type) }
        result = type(fn.return_type, result: true)
        name = member.name.to_s
        op, target = member.annotations.first.string.split(' ', 2)
        invalid('expected a host instance or singleton method') unless %i[instance singleton].include?(member.kind)
        if member.kind == :instance
          inputs.unshift(VALUE)
          bind(member.name, name)
        end
        if op == 'kikyo:call'
          receiver, message = call_target(member, target || name)
          args = inputs.each_with_index.map { |t, i| to_ruby(t, i) }
          args.shift if member.kind == :instance
          params = [receiver, %(rb_intern("#{message}")), args.size, *args]
          define(name, inputs, result, from_ruby(result, "rb_funcall(#{params.join(', ')})"), :call)
        elsif op == 'kikyo:array'
          expr = array_operation(target, inputs, result)
          define(name, inputs, result, from_ruby(result, expr), :array)
        elsif op == 'kikyo:convert' && !target
          define(name, inputs, result, conversion(inputs, result), :convert)
        elsif op == 'kikyo:custom' && !target
          define(name, inputs, result, @expressions.delete(name) || invalid("missing expression for #{name}"), :custom)
        else
          invalid("unsupported host operation #{op}")
        end
      end

      def call_target(member, target)
        owner, _, message = target.rpartition('.')
        invalid("invalid Ruby method #{target}") unless /\A[a-zA-Z_]\w*[!?=]?\z/.match?(message)
        if member.kind == :instance && owner.empty?
          [to_ruby(VALUE, 0), message]
        elsif member.kind == :singleton && /\A[A-Z]\w*(?:::[A-Z]\w*)*\z/.match?(owner)
          [%(rb_path2class("#{owner}")), message]
        else
          invalid("invalid receiver for #{target}")
        end
      end

      def conversion(inputs, result)
        case [inputs, result]
        in [[], VALUE] then from_ruby(VALUE, 'Qnil')
        in [[t], VALUE] if t != VALUE then from_ruby(VALUE, to_ruby(t, 0))
        in [[VALUE], t] if t != VALUE && t != 'void' then from_ruby(t, to_ruby(VALUE, 0))
        else invalid('expected a conversion between a scalar and value_t')
        end
      end

      def array_operation(op, inputs, result)
        array = "checked_#{@prefix}_array(#{to_ruby(VALUE, 0)})"
        case [op, inputs, result]
        in ['check', [VALUE], 'bool'] then "(RB_TYPE_P(#{to_ruby(VALUE, 0)}, T_ARRAY) ? Qtrue : Qfalse)"
        in ['new', [], VALUE] then 'rb_ary_new()'
        in ['get', [VALUE, 'u32'], r] if r != 'void' then "rb_ary_entry(#{array}, x1)"
        in ['set', [VALUE, 'u32', t], 'void'] then "rb_ary_store(#{array}, x1, #{to_ruby(t, 2)})"
        in ['push', [VALUE, t], 'void'] then "rb_ary_push(#{array}, #{to_ruby(t, 1)})"
        in ['clear', [VALUE], 'void'] then "rb_ary_clear(#{array})"
        in ['concat', [VALUE, VALUE], 'void'] then "rb_ary_concat(#{array}, checked_#{@prefix}_array(#{to_ruby(VALUE, 1)}))"
        in ['length', [VALUE], 'u32'] then "LONG2NUM(RARRAY_LEN(#{array}))"
        else invalid("invalid signature or operation for array #{op}")
        end
      end
    end
  end
end
