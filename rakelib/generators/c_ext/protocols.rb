# frozen_string_literal: true

module Generators
  module CExt
    # Calls sharing a conversion across several arguments. Keep callback
    # handling in C and take argument order and record fields from the header.
    class Protocols
      def binding_for(fn)
        params = fn.params.map(&:name)
        types = fn.params.map { it.type.name }
        if params.include?('out_matched')
          [method(:search), params - (params.include?('starts') ? %w[len out_matched] : %w[len match out_matched])]
        elsif types.last&.end_with?('_callbacks_t')
          [method(:parse), params - [params.fetch(1)]]
        elsif types.intersect?(%w[nk_head_cache_t nk_grapheme_cache_t])
          if params.last == 'bits_cap'
            [method(:cache_init), params - ['bits']]
          else
            [method(:boundary), (params - ['n']).map { it == 'p' ? 'bytes' : it }]
          end
        elsif fn.name == 'nk_pattern_group_number'
          [method(:group_number), params - ['name_len']]
        elsif fn.name == 'nk_parse'
          [method(:parse_result), params - %w[pattern_bytes_len out_error out_result]]
        elsif fn.name == 'nk_parse_result_free'
          [method(:release_result), params]
        end
      end

      def initialize(headers)
        @headers = headers
      end

      MATCH = ->(types, tried_at) { "{ captures: Array[#{types.record('nk_span_t')}?], tried_at: Integer#{tried_at} }" }

      # The types in RBS of the bindings of each protocol: the arguments whose
      # Ruby values are not of their C types, and the result.
      TYPES = {
        search: [{ 'match' => 'bool', 'settings' => ->(types) { "#{types.record('nk_match_settings_t')}?" },
                   'encoding_cache' => 'Naraku::C::EncodingCache?' },
                 ->(types, _) { "[#{MATCH.call(types, '?')}?, bool]" }],
        parse: [{}, ->(types, fn) { types.record("nk_parse_#{fn.params.first.name == 'fragments' ? 'fragments' : 'light'}_result_t") }],
        parse_result: [{}, ->(types, _) { "[#{types.record('nk_parser_error_t')}, Naraku::C::ParseResult]" }],
        release_result: [{}, ->(_, _) { 'nil' }],
        cache_init: [{}, ->(_, _) { 'nil' }],
        boundary: [{ 'cache' => ->(types, fn) { "#{types.type_of(fn.params.last.type)}?" } }, ->(types, fn) { types.type_of(fn.return_type) }],
        group_number: [{ 'match' => ->(types) { "#{MATCH.call(types, '')}?" } }, ->(_, _) { 'Integer' }],
      }.freeze

      def self.types_of(protocol) = TYPES.fetch(protocol.name)

      def parse_result(fn, lines)
        lines.line('StringValue(pattern_bytes);')
        lines.line('const nk_encoding_t* encoding = naraku_encoding_get(enc);')
        lines.line('nk_parser_options_t opts = naraku_c_parser_options_get(options);')
        lines.line('naraku_c_parse_result_data_t* data;')
        lines.line('VALUE obj = naraku_c_parse_result_new(pattern_bytes, &data);')
        lines.line('nk_parser_error_t error;')
        call(lines, fn, 'err', {
          'pattern_bytes' => 'data->pattern', 'pattern_bytes_len' => 'data->pattern_len', 'enc' => 'encoding',
          'options' => 'opts', 'out_error' => '&error', 'out_result' => '&data->result'
        })
        lines.line('naraku_c_parse_result_finish(data, err);')
        lines.line('return rb_obj_freeze(rb_assoc_new(naraku_c_parser_error_new(&error), obj));')
      end

      def release_result(fn, lines)
        lines.line('naraku_c_parse_result_data_t* data = naraku_c_parse_result_data(result);')
        lines.line("#{fn.name}(data->result);")
        lines.line('naraku_c_forget_parse_result(data);')
        lines.line('return Qnil;')
      end

      def group_number(fn, lines)
        lines.line('StringValue(name);')
        lines.line('size_t n = naraku_c_pattern_capture_slots(naraku_c_pattern_get(pattern));')
        lines.line('if (n == 0) {')
        lines.indented { lines.line('return UINT2NUM(0);') }
        lines.line('}')
        lines.line('VALUE buf;')
        lines.line('nk_match_t m = {.captures = ALLOCV_N(nk_span_t, buf, n), .tried_at = 0};')
        lines.line('if (!NIL_P(match)) {')
        lines.indented { lines.line('m.tried_at = naraku_c_match_get(match, n, m.captures);') }
        lines.line('}')
        lines.line('const nk_pattern_t* pat = naraku_c_pattern_get(pattern);')
        call(lines, fn, 'num', {
          'pattern' => 'pat', 'name' => 'NARAKU_BYTES_PTR(name)', 'name_len' => 'NARAKU_BYTES_LEN(name)',
          'match' => 'NIL_P(match) ? NULL : &m'
        })
        lines.line('ALLOCV_END(buf);')
        lines.line('RB_GC_GUARD(pattern);')
        lines.line('RB_GC_GUARD(name);')
        lines.line('return UINT2NUM(num);')
      end

      def cache_init(fn, lines)
        type = fn.params.first.type.name
        prefix = type.delete_prefix('nk_').delete_suffix('_t')
        lines.line('long words = NUM2LONG(bits_cap);')
        lines.line('if (words < 0) {')
        lines.indented { lines.line('rb_raise(rb_eArgError, "negative capacity");') }
        lines.line('}')
        lines.line("#{type}* data = naraku_c_#{prefix}_reset(cache, (size_t)words);")
        lines.line("#{fn.name}(data, data->bits, (size_t)words);")
        lines.line('return Qnil;')
      end

      def boundary(fn, lines)
        head = fn.params.last.type.name == 'nk_head_cache_t'
        if head
          lines.line('nk_scheme_t scheme = naraku_c_scheme(s);')
        else
          lines.line('const nk_encoding_t* encoding = naraku_encoding_get(enc);')
          lines.line('nk_charset_mode_t mode = naraku_c_charset_mode(m);')
        end
        lines.line('StringValue(bytes);')
        pos = fn.name.end_with?('_next_boundary') ? 'NUM2SIZET(pos)' : 'naraku_c_position(bytes, pos)'
        lines.line("size_t offset = #{pos};")
        lines.line('VALUE text;')
        if head
          lines.line('nk_head_cache_t* data = naraku_c_head_cache_for(cache, scheme, bytes, &text);')
        else
          lines.line('nk_grapheme_cache_t* data = naraku_c_grapheme_cache_for(cache, encoding, mode, bytes, &text);')
        end
        call(lines, fn, 'boundary', {
          's' => 'scheme', 'enc' => 'encoding', 'm' => 'mode', 'p' => 'NARAKU_BYTES_PTR(text)',
          'n' => 'NARAKU_BYTES_LEN(text)', 'pos' => 'offset', 'cache' => 'data'
        })
        lines.line('RB_GC_GUARD(text);')
        lines.line('RB_GC_GUARD(cache);')
        lines.line(fn.return_type.name == 'size_t' ? 'return SIZET2NUM(boundary);' : 'return NK_RBOOL(boundary);')
      end

      # The owner of a matching (its first argument): the settings, the number of the groups and the lines that get
      # the owner, which raise for an owner that is released.
      MATCHING_OWNERS = {
        'program' => ['&settings_data', 'naraku_c_match_capture_count(program)', ['const nk_program_t* prog = naraku_c_program_get(program);']],
        'state' => ['naraku_internal_match_state_settings(state)', 'naraku_internal_match_state_capture_count(state)',
                    ['ink_match_state_t* st = naraku_internal_match_state_get(state);']],
        'iter' => ['naraku_c_match_iter_retained_settings(iter)', 'naraku_c_match_capture_count(naraku_c_match_iter_retained_program(iter))',
                   ['nk_match_iter_t* it = naraku_c_match_iter_get(iter);',
                    'naraku_c_encoding_cache_or_null(naraku_c_match_iter_retained_encoding_cache(iter));']],
      }.freeze

      def search(fn, lines)
        params = fn.params.map(&:name)
        owner = params.first
        settings, count, gets = MATCHING_OWNERS.fetch(owner)
        lines.line('StringValue(str);') if params.include?('str')
        args = { owner => gets.first[/\w+(?= =)/], 'str' => 'm.str', 'len' => 'm.len', 'match' => '&m.match', 'out_matched' => '&m.matched' }
        if params.include?('starts')
          lines.line('nk_span_t span = naraku_c_span_get(starts);')
          args.merge!('starts' => 'span', 'whole_match_only' => 'RTEST(whole_match_only)', 'match' => 'm.n == 0 ? NULL : &m.match')
          count = "RTEST(match) ? #{count} : 0"
        end
        if params.include?('start')
          lines.line('size_t offset = naraku_c_position(str, start);')
          lines.line('size_t begin = NUM2SIZET(end_of_previous_match);')
          args.merge!('start' => 'offset', 'end_of_previous_match' => 'begin')
        end
        if owner == 'program'
          lines.line('settings_data_t settings_data = {0};')
          lines.line('const nk_match_settings_t* bound = naraku_c_settings_bind(settings, &settings_data);')
          args['settings'] = 'bound'
        end
        args['encoding_cache'] = 'm.cache'
        lines.line('naraku_c_encoding_cache_get(encoding_cache);') if fn.name == 'ink_search_again'
        gets.each { lines.line(it) }
        lines.line("size_t n = #{count};")
        lines.line('naraku_c_matching_t m;')
        cache = params.include?('encoding_cache') ? 'encoding_cache' : 'Qnil'
        str = params.include?('str') ? 'str' : 'Qnil'
        lines.line("naraku_c_matching_begin(&m, #{settings}, #{cache}, #{str}, n);")
        call(lines, fn, 'err', args)
        (params & %w[program settings state iter encoding_cache str starts]).each { lines.line("RB_GC_GUARD(#{it});") }
        result = 'naraku_c_matching_end(&m, err)'
        result = "naraku_c_freeze_value(#{result})" unless fn.name.start_with?('ink_')
        lines.line("return #{result};")
      end

      def parse(fn, lines)
        source = fn.params.first.name
        kind = source == 'fragments' ? 'fragments' : 'light'
        helper = "naraku_c_#{kind}_parse"
        enc = fn.params.fetch(2).type.name
        get = enc == 'nk_encoding_t' ? 'naraku_encoding_get' : 'naraku_c_prism_encoding_get'
        lines.line("const #{enc}* encoding = #{get}(enc);")
        lines.line("#{helper}_t parse;")
        lines.line("#{helper}_begin(&parse, #{source}, options, callbacks);")
        callbacks = fn.params.last.type.name
        ruby_result = "nk_parse_#{kind}_result_t"
        bridge = fn.return_type.name != ruby_result
        copy_fields(lines, callbacks, 'callbacks_c', 'parse.callbacks') if bridge
        call(lines, fn, 'result', {
          source => "parse.#{source}", "#{source}_len" => "parse.#{source}_len", 'enc' => 'encoding',
          'options' => 'parse.options', 'fixed_encoding' => 'RTEST(fixed_encoding)', 'no_encoding' => 'RTEST(no_encoding)',
          'callbacks' => bridge ? '&callbacks_c' : '&parse.callbacks'
        })
        copy_fields(lines, ruby_result, 'converted', 'result') if bridge
        lines.line("return naraku_c_freeze_value(#{helper}_end(&parse, &#{bridge ? 'converted' : 'result'}));")
      end

      private

      def call(lines, fn, variable, args)
        values = fn.params.map { Kikyo::CCode::Text.new(args.fetch(it.name), Kikyo::CCode::PRIMARY) }
        lines.statement("#{fn.return_type.name == '_Bool' ? 'bool' : fn.return_type.name} #{variable} = ", Kikyo::CCode::Call.new(fn.name, values), ';')
      end

      def copy_fields(lines, type, name, source)
        lines.line("const #{type} #{name} = {")
        lines.indented do
          @headers.structs.fetch(type).fields.each { lines.line(".#{it.name} = #{source}.#{it.name},") }
        end
        lines.line('};')
      end
    end
  end
end
