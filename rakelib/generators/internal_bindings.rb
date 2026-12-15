# frozen_string_literal: true

require_relative 'cruby'

module Generators
  # Naraku::Internal exposes only the operations used by the Ruby compiler
  # and tests. Some take batches of queries rather than the raw C arguments.
  module InternalBindings
    module_function

    COMPILER_CALLS = {
      'code_ranges_include' => %w[include_body a code],
      'class_set_init' => %w[class_set_body nodes keys fold_classes ignore_case],
      'case_folds_init' => %w[case_folds_body enc encoding_cache keys queries],
      'nullable_nullable' => %w[nullable_body result],
      'recursion_at_same_position_find' => %w[recursion_body result],
      'inlined_calls_find' => %w[inlined_calls_body result],
      'tree_rewrites_init' => %w[tree_rewrites_body enc encoding_cache result],
      'class_set_reader_init' => %w[class_set_reader_body enc encoding_cache result i],
      'pipeline_check' => %w[check_body enc encoding_cache result warnings],
      'ir_init' => %w[ir_body calls],
      'alphabet_of' => %w[alphabet_body sets strs states builtin_sets enc encoding_cache],
      'first_bytes_init' => %w[first_bytes_body calls enc encoding_cache units],
      'lengths_init' => %w[lengths_body calls enc],
      'automaton_init' => %w[automaton_body calls contents enc encoding_cache max_states],
      'memo_locations_init' => %w[memo_locations_body calls],
      'memo_locations_keys' => %w[memo_keys_body deps look repeats],
      'prefilter_of' => %w[prefilter_body calls enc encoding_cache],
    }.freeze

    # Handwritten conversions for the compiler's intermediate representations
    # and mutable objects. The compiler checks each callback's Ruby arity.
    CUSTOM = {
      'compiler' => {
        'parse_result_flat_nodes' => 1, 'parse_result_flat_class_exprs' => 1, 'pipeline_build' => 4,
        'program_of' => 5, 'onepass_program' => 6, 'program_of_lowering' => 6, 'program_of_tree_lowering' => 5
      },
      'engine' => {
        'pattern_new' => 4, 'program_new' => 3, 'program_has_nfa' => 1, 'program_has_dfa' => 1, 'program_t' => 1,
        'program_upgrade' => 2, 'insn_name' => 1, 'insn_operand_kind' => 2, 'insn_code' => 1, 'nfa_op_name' => 1,
        'match_state_set_memo_mode' => 2, 'match_state_set_engine' => 2, 'search_again' => 7
      },
      'internal' => {
        'encoding_fold_members_cached' => 4, 'encoding_cached_alphabet' => 3,
        'encoding_cache_alphabet' => 4, 'peek_table' => 2
      },
    }.freeze

    def headers
      @headers ||= begin
        names = Dir.glob('naraku/internal/*.h', base: CompilerTranslation::PROJECT.include_dirs.first)
        CompilerTranslation::PROJECT.headers(names, %w[ink nk])
      end
    end

    def emit(out, group)
      out.puts "// #{GeneratedFiles.notice(__FILE__)}", ''
      methods = CUSTOM.fetch(group).dup
      case group
      when 'compiler' then compiler(out, methods)
      when 'engine'
        scalar(out, methods, %w[insn_count insn_num_operands insn_units insn_operand_slot
                                match_state_memo_visits match_state_absence_reads match_state_engines_used])
      when 'internal' then scalar(out, methods, %w[unicode_is_upper_or_titlecase])
      end
      out.puts "static void register_#{group}_bindings(void) {", '  VALUE mNaraku = rb_define_module("Naraku");',
               '  /* :nodoc: */', '  VALUE mInternal = rb_define_module_under(mNaraku, "Internal");', ''
      methods.sort.each do |name, arity|
        headers.functions.fetch("ink_#{name}") unless name == 'program_t'
        out.puts CRuby.registration('mInternal', name, "c_internal_#{name}", arity)
      end
      out.puts '}'
    end

    def scalar(out, methods, names)
      names.each do |name|
        fn = headers.functions.fetch("ink_#{name}")
        args = fn.params.map do |param|
          case param.type.text
          when 'size_t' then param.name == 'op' ? 'opcode_of(op)' : "NUM2SIZET(#{param.name})"
          when 'uint32_t' then "NUM2UINT(#{param.name})"
          when 'const nk_match_state_t *' then "naraku_c_match_state_get(#{param.name})"
          else raise "unknown input of #{fn.name}: #{param.type}"
          end
        end
        convert = { 'size_t' => 'SIZET2NUM', 'uint32_t' => 'UINT2NUM', '_Bool' => 'NK_RBOOL', 'bool' => 'NK_RBOOL' }.fetch(fn.return_type.text)
        wrapper(out, methods, name, fn.params.map(&:name), "return #{convert}(#{fn.name}(#{args.join(', ')}));")
      end
    end

    def compiler(out, methods)
      %w[normalize union complement intersection difference].each do |op|
        name = "code_ranges_#{op}"
        args = headers.functions.fetch("ink_#{name}").params.drop(2).map(&:name)
        helper = { 1 => 'unary', 2 => 'binary' }.fetch(args.size)
        wrapper(out, methods, name, args, "return #{helper}(ink_#{name}, #{args.join(', ')});")
      end
      %w[prop char_name range_end].each do |op|
        wrapper(out, methods, "names_#{op}", %w[enc query], %(return names(enc, ID2SYM(rb_intern("#{op}")), query);))
      end
      %w[of_node strings check_names ignore_case range named word prop].each do |op|
        wrapper(out, methods, "char_sets_#{op}", %w[enc encoding_cache result args],
                %(return char_sets(enc, encoding_cache, result, ID2SYM(rb_intern("#{op}")), args);))
      end
      COMPILER_CALLS.each do |name, (body, *args)|
        fields = []
        fields << '.encoding_cache = naraku_c_encoding_cache_get(encoding_cache)' if args.include?('encoding_cache')
        fields << ".args = {#{(args - ['encoding_cache']).join(', ')}}"
        init = "call_t call = {#{fields.join(', ')}};"
        init = ['call_t call = {', *fields.map { "  #{it}," }, '};'] if init.size > 118
        wrapper(out, methods, name, args, *init, "return with_compiler(#{body}, &call);")
      end
    end

    def wrapper(out, methods, name, args, *body)
      methods[name] = args.size
      out.puts CRuby.wrapper_head("c_internal_#{name}", args)
      body.each { out.puts "  #{it}" }
      out.puts '}', ''
    end
  end
end
