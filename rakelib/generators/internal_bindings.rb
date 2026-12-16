# frozen_string_literal: true

require_relative 'cruby'
require_relative 'internal_bindings/programs'
require_relative 'compiler_c'
require_relative '../translated_files'

module Generators
  # Runtime is called by translated Ruby. Compiler and Engine are the
  # entry points used by the rest of the library and the comparison tests.
  module InternalBindings
    module_function

    RUNTIME_ENUMS = {
      'compiler' => %w[ink_flat_node_flag_t ink_flat_class_expr_flag_t],
      'engine' => %w[ink_nfa_op_t ink_prefilter_kind_t ink_prefilter_flag_t ink_absence_flag_t],
    }.freeze

    COMPILER_CALLS = {
      'class_set_init' => %w[class_set_body nodes keys fold_classes ignore_case],
      'case_folds_init' => %w[case_folds_body enc encoding_cache keys queries],
      'nullable_nullable' => %w[nullable_body result],
      'tree_rewrites_init' => %w[tree_rewrites_body enc encoding_cache result],
      'class_set_reader_init' => %w[class_set_reader_body enc encoding_cache result i],
      'ir_init' => %w[ir_body calls],
      'alphabet_of' => %w[alphabet_body sets strs states builtin_sets enc encoding_cache],
      'first_bytes_init' => %w[first_bytes_body calls enc encoding_cache units],
      'lengths_init' => %w[lengths_body calls enc],
      'automaton_init' => %w[automaton_body calls contents enc encoding_cache max_states],
      'memo_locations_init' => %w[memo_locations_body calls],
      'prefilter_of' => %w[prefilter_body calls enc encoding_cache],
    }.freeze

    def mapping
      @mapping ||= begin
        project = CompilerTranslation::PROJECT
        names = Dir.glob('naraku/internal/**/*.h', base: project.include_dirs.first)
        modules = [Kikyo::CApi.new(%w[Naraku Compiler Runtime], nil, 'ink', names), Kikyo::CApi.new(%w[Naraku C], nil, 'nk', names)]
        Kikyo::CApi::Mapping.new(project.headers(names, %w[ink nk]), modules, project:)
      end
    end

    def headers = mapping.headers

    def emitter
      @emitter ||= Kikyo::CRuby.new(
        mapping,
        inputs: {
          'bool' => 'RTEST', '_Bool' => 'RTEST',
          %w[size_t op] => 'opcode_of', 'ink_opcode_t' => 'opcode_from_symbol',
          'const nk_encoding_t *' => 'naraku_encoding_get', 'nk_encoding_cache_t *' => 'naraku_c_encoding_cache_get',
          'nk_charset_mode_t' => 'naraku_c_charset_mode', 'nk_case_fold_t' => 'naraku_c_case_fold_get',
          'const nk_parse_result_t *' => 'naraku_c_parse_result_get',
          'const nk_match_state_t *' => 'naraku_c_match_state_get', 'nk_match_state_t *' => 'naraku_c_match_state_get',
          'const nk_program_t *' => 'naraku_c_program_get', 'const ink_program_body_t *' => 'program_body_get',
          'ink_memo_mode_t' => 'memo_mode_get', 'ink_engine_t' => 'engine_get'
        },
        results: {
          'bool' => 'NK_RBOOL', 'nk_case_fold_t' => 'naraku_c_case_fold_new',
          'uint8_t' => 'INT2FIX'
        },
        arrays: { 'uint32_t' => 'naraku_c_codes_new' }, buffers: { 'uint64_t' => 'bits_words' },
        helpers: { check_error: 'naraku_c_check_error' }
      ).tap { it.array_input('uint32_t') }
    end

    def emit(out, group)
      out.puts "// #{GeneratedFiles.notice(__FILE__)}", ''
      runtime = {}
      compiler_methods = {}
      engine = {}
      shared = {}
      case group
      when 'compiler'
        direct(out, compiler_methods, %w[parse_result_flat_nodes parse_result_flat_class_exprs])
        Programs.new(emitter, headers).compiler(out, compiler_methods)
        compiler(out, compiler_methods)
      when 'engine'
        direct(out, runtime, %w[insn_code insn_num_operands insn_units insn_operand_slot])
        direct(out, engine, %w[insn_count program_has_nfa program_has_dfa match_state_set_memo_mode match_state_set_engine
                               match_state_memo_visits match_state_absence_reads match_state_engines_used program_upgrade search_again])
        instruction_names(out, engine)
        Programs.new(emitter, headers).engine(out, engine, compiler_methods)
      when 'internal'
        direct(out, shared, %w[unicode_is_upper_or_titlecase])
        direct(out, runtime, %w[encoding_fold_members_cached encoding_cached_alphabet encoding_cache_alphabet peek_table])
      else
        raise ArgumentError, "unknown binding group #{group}"
      end
      out.puts "static void register_#{group}_bindings(void) {", '  VALUE mNaraku = rb_define_module("Naraku");',
               '  /* :nodoc: */', '  VALUE mInternal = rb_define_module_under(mNaraku, "Internal");'
      register(out, 'mInternal', shared)
      out.puts '  VALUE cCompiler = rb_define_class_under(mNaraku, "Compiler", rb_cObject);'
      register_under(out, 'cCompiler', 'Runtime', runtime, RUNTIME_ENUMS[group])
      register_under(out, 'mInternal', 'Compiler', compiler_methods) unless compiler_methods.empty?
      register_under(out, 'mInternal', 'Engine', engine, %w[ink_memo_mode_t ink_engine_t]) unless engine.empty?
      out.puts '}'
    end

    def register_under(out, parent, name, methods, enums = nil)
      mod = "m#{name}"
      out.puts '', '  /* :nodoc: */', %(  VALUE #{mod} = rb_define_module_under(#{parent}, "#{name}");), ''
      if enums
        emitter.enum_constants(out, mod, prefix: 'INK_', only: enums)
        out.puts unless methods.empty?
      end
      register(out, mod, methods)
    end

    def register(out, mod, methods)
      methods.sort.each do |method, arity|
        out.puts Kikyo::CRuby.registration(mod, method, "c_internal_#{method}", arity)
      end
    end

    def direct(out, methods, names)
      protocols = CRuby::Protocols.new(headers)
      names.each do |name|
        fn = headers.functions.fetch("ink_#{name}")
        protocol, arguments = protocols.binding_for(fn)
        methods[name] = emitter.function(out, fn.name, wrapper: "c_internal_#{name}", arguments:, &protocol)
        out.puts
      end
    end

    def instruction_names(out, methods)
      %w[insn_name insn_operand_kind].each do |name|
        fn = headers.functions.fetch("ink_#{name}")
        arguments = fn.params.map(&:name)
        methods[name] = emitter.function(out, fn.name, wrapper: "c_internal_#{name}", arguments:) do |_, lines|
          lines.line('size_t opcode = opcode_of(op);')
          args = ['opcode']
          if arguments.include?('i')
            lines.line('size_t index = NUM2SIZET(i);')
            lines.line('if (index >= ink_insn_num_operands(opcode)) {')
            lines.indented { lines.line('rb_raise(rb_eArgError, "invalid operand");') }
            lines.line('}')
            args << 'index'
          end
          lines.line("const char* name = #{fn.name}(#{args.join(', ')});")
          lines.line('return name != NULL ? rb_str_new_cstr(name) : Qnil;')
        end
        out.puts
      end
    end

    def compiler(out, methods)
      translation = CompilerC.translate(CompilerTranslation::FILES)
      exported = translation.cext_bindings(
        out,
        prefix: 'c_internal', runner: 'run_export',
        inputs: {
          'uint32_t' => 'code_from_ruby', 'size_t' => 'size_from_ruby', 'size_t?' => 'optional_size_from_ruby',
          'nk_charset_mode_t' => 'charset_mode_from_ruby', 'const nk_encoding_t*' => 'naraku_encoding_get',
          'nk_encoding_cache_t*' => 'naraku_c_encoding_cache_get'
        },
        arena_inputs: {
          'ink_range_array_t*' => 'ranges_from_ruby', 'ink_u8_array_t*' => 'bytes_from_ruby',
          'ink_memo_locations_dep_array_t*' => 'memo_deps_from_ruby', 'ink_ir_repetition_array_t*' => 'repeats_from_ruby'
        },
        arguments: {
          'ink_pipeline_check' => [:enc, :encoding_cache, { reader: 'flat_inputs', into: %i[nodes exprs] }, :warnings],
          'ink_pipeline_build' => [{ reader: 'build_inputs', into: %i[nodes exprs num_captures] }, :enc, :encoding_cache, :optimize],
        },
        arena_results: { 'ink_ir_t*' => 'build_to_ruby' },
        receivers: {
          'ink_names_t' => { reader: 'names_from_ruby', arity: 1, unpack: 'check_name_query' },
          'ink_char_sets_t' => { reader: 'char_sets_from_ruby', arity: 3, unpack: 'check_char_set_args' },
          'ink_inlined_calls_t' => { reader: 'inlined_calls_from_ruby', arity: 1 },
          'ink_recursion_at_same_position_t' => { reader: 'recursion_from_ruby', arity: 1 },
        },
        results: {
          'ink_range_array_t*' => 'ranges_to_ruby', 'bool' => 'NK_RBOOL', 'size_t?' => 'optional_size_to_ruby',
          'ink_names_prop_name_t' => 'prop_name_to_ruby', 'ink_names_char_name_t' => 'char_name_to_ruby',
          'ink_u32_array_array_t*' => 'code_lists_to_ruby', 'ink_char_sets_char_set_t' => 'char_set_to_ruby',
          'ink_bool_array_t*' => 'bools_to_ruby', 'ink_pattern_checks_warning_array_t*' => 'warnings_to_ruby'
        }
      )
      methods.merge!(exported) { |name| raise "duplicate binding #{name}" }
      COMPILER_CALLS.each do |name, (body, *args)|
        headers.functions.fetch("ink_#{name}")
        fields = []
        fields << '.encoding_cache = naraku_c_encoding_cache_get(encoding_cache)' if args.include?('encoding_cache')
        fields << ".args = {#{(args - ['encoding_cache']).join(', ')}}"
        init = "call_t call = {#{fields.join(', ')}};"
        init = ['call_t call = {', *fields.map { "  #{it}," }, '};'] if init.size > 118
        wrapper(out, methods, name, args, *init, "return with_compiler(#{body}, &call);")
      end
    end

    def wrapper(out, methods, name, args, *body)
      raise "duplicate binding #{name}" if methods.key?(name)

      methods[name] = args.size
      out.puts CRuby.wrapper_head("c_internal_#{name}", args)
      body.each { out.puts "  #{it}" }
      out.puts '}', ''
    end
  end
end
