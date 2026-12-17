# frozen_string_literal: true

require 'prism'
require_relative 'dynamic/control_flow'
require_relative 'dynamic/calls'
require_relative 'dynamic/scopes'

module Kikyo
  class CRuby
    # Compile Ruby-facing code to CRuby API calls. Values stay boxed, including
    # captured locals. This backend is separate from the typed arena runtime.
    class Dynamic
      include ControlFlow
      include Calls
      include Scopes

      def initialize
        @files = {}
        @functions = []
        @serial = 0
      end

      def add(name, source, constants: {}, file_calls: {}, lookups: {}, &select)
        result = Prism.parse(source, filepath: name)
        raise ArgumentError, result.errors.map(&:message).join("\n") unless result.success?

        @constants = constants
        @file_calls = file_calls
        @lookups = lookups
        @select = select
        @file = name
        @path = []
        @files[name] = function('void') do
          line 'RB_UNUSED_VAR(VALUE self) = rb_cObject;'
          scope(result.value) { emit(result.value.statements) }
          line 'return Qtrue;'
        end
      end

      def write(out, entry:)
        out.puts 'static VALUE ky_load(VALUE path);', @functions
        out.puts 'static VALUE ky_load(VALUE path) {', '  const char *name = StringValueCStr(path);'
        @files.each do |name, fn|
          out.puts "  if (!strcmp(name, #{name.dump})) {",
                   '    static bool loaded;', '    if (loaded) return Qfalse;',
                   "    #{fn}();", '    loaded = true;', '    return Qtrue;', '  }'
        end
        out.puts '  rb_raise(rb_eLoadError, "unknown compiled feature %s", name);', '}',
                 'static void ky_init(void) {'
        entry.each { |key| out.puts "  #{@files.fetch(key)}();" }
        out.puts '}'
      end

      private

      def function(params)
        prev = @lines
        @lines = []
        name = fresh
        line "static VALUE #{name}(#{params}) {"
        yield
        line '}'
        @functions << @lines
        @lines = prev
        name
      end

      def fresh
        "ky_#{@serial += 1}"
      end

      def line(code)
        @lines << code
      end

      def value(code)
        name = fresh
        line "RB_UNUSED_VAR(VALUE #{name}) = #{code};"
        name
      end

      def id(name)
        "rb_intern(#{name.to_s.dump})"
      end

      def string(str)
        bytes = str.b.bytes.map { |b| b.between?(32, 126) && ![34, 92, 63].include?(b) ? b.chr : format('\\%03o', b) }.join
        "rb_utf8_str_new(\"#{bytes}\", #{str.bytesize})"
      end

      def unsupported(node)
        raise ArgumentError, "#{@file}:#{node.location.start_line}: unsupported #{node.type}: #{node.slice.lines.first}"
      end

      def constant(name)
        return data(@constants.fetch(name)) if @constants.key?(name)

        key = id(name)
        lookup = "rb_const_get(#{@path.empty? ? 'rb_cObject' : "rb_path2class(#{@path.join('::').dump})"}, #{key})"
        @path.each_index do |i|
          mod = "rb_path2class(#{@path[0..i].join('::').dump})"
          lookup = "(rb_const_defined_at(#{mod}, #{key}) ? rb_const_get_at(#{mod}, #{key}) : #{lookup})"
        end
        value(lookup)
      end

      def namespace(node)
        unsupported(node) unless node.constant_path.is_a?(Prism::ConstantReadNode)

        name = node.constant_path.name
        mod = if node.is_a?(Prism::ClassNode)
                parent = node.superclass ? emit(node.superclass) : 'rb_cObject'
                value("rb_define_class_under(self, #{name.to_s.dump}, #{parent})")
              else
                value("rb_define_module_under(self, #{name.to_s.dump})")
              end
        @path << name
        body = function('VALUE self') do
          scope(node) { line "return #{emit(node.body)};" }
        end
        @path.pop
        value("#{body}(#{mod})")
      end

      def rescue_body(node)
        clause = node.rescue_clause
        unsupported(node) if node.ensure_clause || node.else_clause
        return emit(node.statements) unless clause

        unsupported(node) if clause.subsequent

        body = function('VALUE env') do
          line 'RB_UNUSED_VAR(VALUE self) = rb_ary_entry(env, 0);'
          line "return #{emit(node.statements)};"
        end
        handler = function('VALUE env, VALUE error') do
          line 'RB_UNUSED_VAR(VALUE self) = rb_ary_entry(env, 0);'
          assign(clause.reference, 'error') if clause.reference
          line "return #{emit(clause.statements)};"
        end
        classes = clause.exceptions.map { emit(it) }
        classes << 'rb_eStandardError' if classes.empty?
        value("rb_rescue2(#{body}, env, #{handler}, env, #{classes.join(', ')}, (VALUE)0)")
      end

      def assign(node, rhs)
        if node.type.to_s.start_with?('local_variable')
          line "rb_ary_store(#{slot(node.name, node.depth)}, #{rhs});"
        else
          line "rb_ivar_set(self, #{id(node.name)}, #{rhs});"
        end
        rhs
      end

      def read(node)
        if node.type.to_s.start_with?('local_variable')
          value("rb_ary_entry(#{slot(node.name, node.depth)})")
        else
          value("rb_ivar_get(self, #{id(node.name)})")
        end
      end

      def literal(node)
        case node.type
        when :integer_node then value("LL2NUM(#{node.value}LL)")
        when :float_node then value("DBL2NUM(#{node.value})")
        when :true_node then 'Qtrue'
        when :false_node then 'Qfalse'
        when :nil_node then 'Qnil'
        when :string_node then value(string(node.unescaped))
        when :symbol_node then value("ID2SYM(#{id(node.unescaped)})")
        when :interpolated_string_node, :interpolated_symbol_node, :interpolated_regular_expression_node
          str = value(string(''))
          node.parts.each { |n| line "rb_str_append(#{str}, rb_obj_as_string(#{emit(n)}));" }
          return value("rb_reg_new_str(#{str}, #{node.options})") if node.is_a?(Prism::InterpolatedRegularExpressionNode)

          node.type == :interpolated_symbol_node ? value("rb_str_intern(#{str})") : str
        when :embedded_statements_node, :else_node then emit(node.statements)
        when :array_node then args(node.elements)
        when :hash_node, :keyword_hash_node
          hash = value('rb_hash_new()')
          node.elements.each do |pair|
            if pair.is_a?(Prism::AssocSplatNode)
              line "rb_funcall(#{hash}, #{id(:update)}, 1, #{emit(pair.value)});"
            else
              line "rb_hash_aset(#{hash}, #{emit(pair.key)}, #{emit(pair.value)});"
            end
          end
          hash
        when :range_node then value("rb_range_new(#{emit(node.left)}, #{emit(node.right)}, #{node.exclude_end? ? 1 : 0})")
        when :regular_expression_node then value("rb_reg_new_str(#{string(node.unescaped)}, #{node.options})")
        when :numbered_reference_read_node then value("rb_reg_nth_match(#{node.number}, rb_backref_get())")
        when :back_reference_read_node
          unsupported(node) unless node.name == :$&

          value('rb_reg_nth_match(0, rb_backref_get())')
        when :global_variable_read_node then value("rb_gv_get(#{node.name.to_s.dump})")
        end
      end

      def emit(node)
        return 'Qnil' unless node

        case node.type
        when :statements_node
          result = 'Qnil'
          node.body.each do |child|
            next if @select && !@select.call(@path, child)

            result = emit(child)
          end
          result
        when :module_node, :class_node then namespace(node)
        when :def_node then emit_method(node)
        when :call_node then call(node)
        when :parentheses_node then emit(node.body)
        when :self_node then 'self'
        when :integer_node, :float_node, :true_node, :false_node, :nil_node, :string_node, :symbol_node,
             :interpolated_string_node, :interpolated_symbol_node, :interpolated_regular_expression_node, :embedded_statements_node, :else_node,
             :array_node, :hash_node, :keyword_hash_node, :range_node, :regular_expression_node,
             :numbered_reference_read_node, :back_reference_read_node, :global_variable_read_node
          literal(node)
        when :constant_read_node then constant(node.name)
        when :constant_path_node then value("rb_const_get(#{emit(node.parent)}, #{id(node.name)})")
        when :constant_write_node
          rhs = emit(node.value)
          line "rb_const_set(self, #{id(node.name)}, #{rhs});"
          rhs
        when :local_variable_read_node, :instance_variable_read_node then read(node)
        when :local_variable_write_node, :instance_variable_write_node then assign(node, emit(node.value))
        when :multi_write_node
          unsupported(node) if node.rights.any? || (node.rest && !node.rest.is_a?(Prism::ImplicitRestNode))

          ary = value("rb_ary_to_ary(#{emit(node.value)})")
          node.lefts.each_with_index { |target, i| assign(target, value("rb_ary_entry(#{ary}, #{i})")) }
          ary
        when :local_variable_operator_write_node, :instance_variable_operator_write_node
          assign(node, value("rb_funcall(#{read(node)}, #{id(node.binary_operator)}, 1, #{emit(node.value)})"))
        else control_flow(node)
        end
      end
    end
  end
end
