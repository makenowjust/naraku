# frozen_string_literal: true

require_relative '../generated_files'
require_relative '../../tools/lib/compat_rules'
require_relative '../../tools/lib/unicode/case_map'

module Generators
  # The codes that begin a constant name in a non-Unicode charset, as Ruby's
  # `rb_sym_constant_char_p` does: an uppercase code, or a code neither
  # uppercase nor lowercase that the case folding changes.
  module ConstantStart
    module_function

    # Adjacent ranges are merged too.
    def normalize(ranges)
      ranges.sort.each_with_object([]) do |(a, b), merged|
        if merged.last && merged.last[1] + 1 >= a
          merged.last[1] = [merged.last[1], b].max
        else
          merged << [a, b]
        end
      end
    end

    # `ranges` must be normalized.
    def include?(ranges, code)
      i = ranges.bsearch_index { |_, b| b >= code }
      !i.nil? && ranges[i][0] <= code
    end

    def changed_by_folding(folds)
      folds.group_by(&:code).filter_map do |code, entries|
        folding = entries.find(&:full_only) || entries.find { !it.full_only }
        code if folding && folding.to != [code]
      end
    end

    def set(upper:, folded:, lower:)
      normalize(upper + folded.reject { lower.call(it) }.map { [it, it] })
    end

    def write(out, prefix, symbol, ranges, static:)
      bytes = [0, 0, 0, 0]
      wide = []
      ranges.each do |a, b|
        (a..[b, 0xFF].min).each { bytes[it / 64] |= 1 << (it % 64) } if a <= 0xFF
        wide << [[a, 0x100].max, b] if b > 0xFF
      end
      unless wide.empty?
        out.puts "static const uint32_t #{prefix}_CONSTANT_START_RANGES[] = {"
        wide.each_slice(4) { |slice| out.puts "  #{slice.map { |a, b| format('0x%X, 0x%X,', a, b) }.join(' ')}" }
        out.puts '};'
        out.puts
      end
      out.puts "#{'static ' if static}const ink_constant_start_set_t #{symbol} = {"
      out.puts "  .bytes = {#{bytes.map { format('0x%XULL', it) }.join(', ')}},"
      out.puts "  .range_count = #{wide.size},"
      out.puts "  .ranges = #{wide.empty? ? 'NULL' : "#{prefix}_CONSTANT_START_RANGES"},"
      out.puts '};'
    end
  end

  # The encodings for prism take a copy of the set of the codes that begin a
  # constant name, so that the charset points only to the data of its source.
  module Charsets
    NOTICE = GeneratedFiles.notice(__FILE__)

    module_function

    def compat_charset(out, version, name, symbol, scheme) = CompatTables.new(version, name, symbol, scheme).write_charset(out)

    def compat_case_maps(out, version, name, symbol, scheme) = CompatTables.new(version, name, symbol, scheme).write_case_maps(out)

    def prism_constant_start(out, version, name, symbol, scheme)
      CompatTables.new(version, name, symbol, scheme).write_prism_constant_start(out)
    end

    def hex(code) = format('0x%X', code)

    def to_initializer(to) = "{#{(to + ([0] * (3 - to.size))).map { hex(it) }.join(', ')}}"

    def write_folds(out, prefix, folds, unfolds)
      out.puts "static const ink_charset_fold_t #{prefix}_FOLDS[] = {"
      folds.each do |fold|
        flags = fold.full_only ? 'INK_CHARSET_FOLD_FULL_ONLY' : '0'
        out.puts "  {#{hex(fold.code)}, #{flags}, #{fold.to.size}, #{to_initializer(fold.to)}},"
      end
      out.puts '  {0, 0, 0, {0, 0, 0}},' if folds.empty?
      out.puts '};'
      out.puts

      out.puts "static const ink_charset_unfold_t #{prefix}_UNFOLDS[] = {"
      unfolds.each do |fold|
        flags = fold.full_only ? 'INK_CHARSET_FOLD_FULL_ONLY' : '0'
        out.puts "  {#{to_initializer(fold.to)}, #{flags}, #{fold.to.size}, #{hex(fold.code)}},"
      end
      out.puts '  {{0, 0, 0}, 0, 0, 0},' if unfolds.empty?
      out.puts '};'
      out.puts
    end

    class CompatTables
      # The indices are the bits in the tables of bytes.
      CTYPE_CONSTANTS = %w[NEWLINE ALPHA BLANK CNTRL DIGIT GRAPH LOWER PRINT XPOSIXPUNCT SPACE UPPER XDIGIT WORD ALNUM
                           ASCII PUNCT].freeze

      def initialize(version, name, symbol, scheme)
        @version = version
        @symbol = symbol
        @scheme = scheme
        @table, case_map_table = CompatRules.build(name, version)
        @quirks = CompatRules.quirks_for(name)

        @folds = @table.folds.sort_by { |fold| [fold.code, fold.full_only ? 1 : 0] }
        dup = @folds.group_by { [it.code, it.full_only] }.select { |_, list| list.size > 1 }
        raise "a code has several foldings: #{dup.keys.map { format('%X', it[0]) }}" unless dup.empty?
        raise 'too long folding' if @folds.any? { it.to.size > 3 }

        @unfolds = @folds.sort_by { |fold| [fold.to.size, *fold.to, fold.code] }

        @case_maps = case_map_table.maps.sort_by do |m|
          [m.code, CompatRules::CASE_MAP_OPS.index(m.op), CompatRules::CASE_MAP_OPTIONS.index(m.option)]
        end
        raise 'too long case mapping' if @case_maps.any? { it.to.size > 3 }

        @prefix = symbol.delete_prefix('ink_').upcase

        build_byte_tables
        build_constant_start
      end

      def hex(code) = Charsets.hex(code)

      def to_initializer(to) = Charsets.to_initializer(to)

      # Looked up directly, as fast as Onigmo's tables of bytes.
      def build_byte_tables
        single_byte_props = @table.props.all? { |prop| prop.ranges.all? { |_, b| b < 0x100 } }
        @single_byte = single_byte_props && @case_maps.all? { it.code < 0x100 }

        # When every ctype has none of the codes above 0xFF or the same one
        # interval of them (Onigmo classifies the multibyte characters of the CJK
        # charsets by the length of the code only), the codes above 0xFF are
        # looked up by these bits and the interval.
        @wide_ctypes = nil
        @wide_span = nil
        unless single_byte_props
          wide_parts = @table.props.filter_map do |prop|
            bit = CTYPE_CONSTANTS.index(prop.constant_name) or next
            [bit, prop.ranges.select { |_, b| b > 0xFF }.map { |a, b| [[a, 0x100].max, b] }]
          end
          spans = wide_parts.map(&:last).reject(&:empty?).uniq
          if spans.size == 1 && spans.first.size == 1
            @wide_span = spans.first.first
            @wide_ctypes = wide_parts.sum { |bit, part| part.empty? ? 0 : 1 << bit }
          end
        end
        @byte_ctypes = single_byte_props || @wide_ctypes

        @byte_case_maps = (build_byte_case_maps if @single_byte)
      end

      # A mapping to two bytes is `(second << 8) | first`.
      def build_byte_case_maps
        by_key = @case_maps.to_h { [[it.op, it.option, it.code], it.to] }
        CompatRules::CASE_MAP_OPS.map do |op|
          CompatRules::CASE_MAP_OPTIONS.map do |option|
            (0..0xFF).map do |byte|
              to = by_key.fetch([op, option, byte], [byte])
              raise "a mapping to more than 2 bytes: #{byte}" if to.size > 2 || to.any? { it > 0xFF }

              to.size == 2 ? (to[1] << 8) | to[0] : to[0]
            end
          end
        end
      end

      def build_constant_start
        prop_ranges = ->(constant_name) { @table.props.find { it.constant_name == constant_name }&.ranges || [] }
        lower_ranges = ConstantStart.normalize(prop_ranges.call('LOWER'))
        @constant_start = ConstantStart.set(
          upper: prop_ranges.call('UPPER'),
          folded: ConstantStart.changed_by_folding(@folds),
          lower: ->(code) { ConstantStart.include?(lower_ranges, code) }
        )
      end

      def write_header(out, what)
        out.puts "// #{NOTICE}"
        out.puts "// The #{what}compat charset for #{@table.encoding}: the correct data (Unicode #{@version} and"
        out.puts '// data/mappings) with the quirks of Onigmo kept for compatibility'
        out.puts "// (tools/lib/compat_rules.rb): #{@quirks.empty? ? 'none' : @quirks.map(&:id).join(', ')}."
        out.puts
        out.puts '#include <naraku/internal/charset.h>'
        out.puts
      end

      def write_charset(out)
        write_header(out, '')
        write_props(out)
        Charsets.write_folds(out, @prefix, @folds, @unfolds)
        write_byte_ctypes(out) if @byte_ctypes

        ConstantStart.write(out, @prefix, "#{@prefix}_CONSTANT_START", @constant_start, static: true)
        out.puts
        out.puts "const ink_charset_t #{@symbol} = {"
        out.puts '  .format_version = INK_CHARSET_FORMAT_VERSION,'
        out.puts '  .kind = INK_CHARSET_KIND_TABLE,'
        out.puts '  .unicode_codes = false,'
        out.puts "  .scheme = #{@scheme},"
        out.puts "  .prop_count = #{@table.props.size},"
        out.puts "  .props = #{@prefix}_PROPS,"
        out.puts "  .fold_count = #{@folds.size},"
        out.puts "  .folds = #{@prefix}_FOLDS,"
        out.puts "  .unfold_count = #{@unfolds.size},"
        out.puts "  .unfolds = #{@prefix}_UNFOLDS,"
        out.puts "  .constant_start = &#{@prefix}_CONSTANT_START,"
        out.puts "  .byte_ctypes = #{@byte_ctypes ? "#{@prefix}_BYTE_CTYPES" : 'NULL'},"
        if @byte_ctypes
          out.puts "  .wide_ctypes = #{hex(@wide_ctypes || 0)},"
          out.puts "  .wide_first = #{hex(@wide_span ? @wide_span[0] : 0)},"
          out.puts "  .wide_last = #{hex(@wide_span ? @wide_span[1] : 0)},"
        end
        out.puts '};'
      end

      def write_props(out)
        @table.props.each do |prop|
          out.puts "static const nk_code_range_t #{@prefix}_#{prop.constant_name}[] = {"
          prop.ranges.each_slice(4) do |slice|
            out.puts "  #{slice.map { |a, b| "{#{hex(a)}, #{hex(b)}}," }.join(' ')}"
          end
          out.puts '  {0, 0},' if prop.ranges.empty?
          out.puts '};'
          out.puts
        end

        out.puts "static const ink_charset_prop_t #{@prefix}_PROPS[] = {"
        @table.props.each do |prop|
          out.puts "  {NK_CHAR_PROP_#{prop.constant_name}, {#{prop.ranges.size}, #{@prefix}_#{prop.constant_name}, 0}},"
        end
        out.puts '};'
        out.puts
      end

      def write_byte_ctypes(out)
        ctypes = Array.new(256, 0)
        @table.props.each do |prop|
          bit = CTYPE_CONSTANTS.index(prop.constant_name) or next
          prop.ranges.each { |a, b| (a..[b, 0xFF].min).each { ctypes[it] |= 1 << bit } }
        end
        out.puts "// The bits of the char_props 0..#{CTYPE_CONSTANTS.size - 1} (#{CTYPE_CONSTANTS.join(', ')}) of each byte."
        out.puts "static const uint16_t #{@prefix}_BYTE_CTYPES[256] = {"
        ctypes.each_slice(16) { |slice| out.puts "  #{slice.map { hex(it) }.join(', ')}," }
        out.puts '};'
        out.puts
      end

      def write_case_maps(out)
        write_header(out, 'case mapping of strings of the ')
        out.puts "static const ink_charset_case_map_t #{@prefix}_CASE_MAPS[] = {"
        @case_maps.each do |m|
          op = "NK_CASE_MAP_#{m.op.upcase}"
          option = "INK_CHARSET_CASE_MAP_OPTION_#{m.option.upcase}"
          out.puts "  {#{hex(m.code)}, #{op}, #{option}, #{m.to.size}, #{to_initializer(m.to)}},"
        end
        out.puts '  {0, 0, 0, 0, {0, 0, 0}},' if @case_maps.empty?
        out.puts '};'
        out.puts

        if @byte_case_maps
          out.puts "static const uint16_t #{@prefix}_BYTE_CASE_MAPS[#{CompatRules::CASE_MAP_OPS.size}][#{CompatRules::CASE_MAP_OPTIONS.size}][256] = {"
          @byte_case_maps.each do |by_option|
            out.puts '  {'
            by_option.each do |entries|
              out.puts '    {'
              entries.each_slice(16) { |slice| out.puts "      #{slice.map { hex(it) }.join(', ')}," }
              out.puts '    },'
            end
            out.puts '  },'
          end
          out.puts '};'
          out.puts

        end

        out.puts "const ink_case_map_table_t #{@symbol}_case_maps = {"
        out.puts '  .format_version = INK_CHARSET_FORMAT_VERSION,'
        out.puts "  .count = #{@case_maps.size},"
        out.puts "  .entries = #{@prefix}_CASE_MAPS,"
        out.puts "  .bytes = #{@single_byte ? "#{@prefix}_BYTE_CASE_MAPS" : 'NULL'},"
        out.puts '};'
      end

      def write_prism_constant_start(out)
        write_header(out, 'copy for Prism of the set of the codes that begin a constant name in the ')
        ConstantStart.write(out, "PRISM_#{@prefix}", "#{@symbol.sub('ink_charset_', 'ink_prism_')}_constant_start",
                            @constant_start, static: false)
      end
    end

    # -------------------------------------------------------------------------
    # NK_MAX_UNFOLD_LEN and NK_MAX_UNFOLD_PREFIXES
    # -------------------------------------------------------------------------
    #
    # The unfold prefixes of the codes F[0..len) are the codes, other than F[0]
    # itself, that fold to F[0..k) (k = 1..len), and the unfolding is those of
    # k = len.

    def unfold_count(codes_of, folded)
      codes = codes_of.fetch(folded, [])
      folded.size == 1 ? (codes - [folded.first]).size : codes.size
    end

    def unfold_limits(codes_of)
      prefixes = codes_of.keys.map { |folded| (1..folded.size).sum { unfold_count(codes_of, folded.first(it)) } }
      { len: codes_of.keys.map { unfold_count(codes_of, it) }.max || 0, prefixes: prefixes.max || 0 }
    end

    def charset_label(prefix)
      m = /\ACHARSET_(\w+?)(?:_(COMPAT|CONSISTENT))?\z/.match(prefix) or raise "unknown charset: #{prefix}"
      m[2] ? "the #{m[2].downcase} charset of #{m[1].downcase}" : "the charset #{m[1].downcase}"
    end

    UNFOLD_ENTRY = /\A\s*\{\{(0x\h+), (0x\h+), (0x\h+)\}, (\w+), (\d+), (0x\h+)\},\z/

    # Without the locales. A mapped charset of the code points as themselves has
    # them besides its tables.
    def unicode_unfold_limits(version, limits)
      case_map = Unicode::CaseMap.new(version)
      turkic_codes = [0x49, 0x130]
      candidates = case_map.fold_items.keys | turkic_codes
      unicode_codes_of = {}
      [%i[simple], %i[full], %i[simple turkic], %i[full turkic]].each do |mode, language|
        codes_of = Hash.new { |h, k| h[k] = [] }
        candidates.each do |code|
          folded = case_map.fold([code], mode:, language:)
          codes_of[folded] << code unless folded == [code]
        end
        name = "the Unicode charset (#{[mode, language].compact.join(', ')})"
        limits[name] = unfold_limits(codes_of)
        unicode_codes_of[mode] = codes_of if language.nil?
      end
      unicode_codes_of
    end

    def unfold_limit(out, version, *headers)
      raise 'no generated file of a charset' if headers.empty?

      limits = {}
      unicode_codes_of = unicode_unfold_limits(version, limits)
      headers.each do |path|
        text = File.read(path)
        text.scan(/static const ink_charset_unfold_t (\w+)_UNFOLDS\[\] = \{\n(.*?)\n\};/m) do |prefix, body|
          entries = body.lines.filter_map do |line|
            m = UNFOLD_ENTRY.match(line.chomp)
            next unless m

            len = m[5].to_i
            next if len.zero?

            { to: m[1..3].map { it.to_i(16) }.first(len), full_only: m[4] != '0', code: m[6].to_i(16) }
          end
          with_full = entries.select { it[:full_only] }.to_set { it[:code] }
          # A charset of the code points as themselves folds the codes of its linear
          # ranges as Unicode, and its tables have only the other codes.
          unicode_form = text.include?('.linear_form = INK_CHARSET_LINEAR_UNICODE,')
          { 'default' => [:simple, entries.reject { it[:full_only] }],
            'full' => [:full, entries.select { it[:full_only] || !with_full.include?(it[:code]) }] }.each do |flags, (mode, applied)|
            codes_of = applied.group_by { it[:to] }.transform_values { |list| list.map { it[:code] } }
            codes_of = unicode_codes_of[mode].merge(codes_of) { |_, a, b| a + b } if unicode_form
            limits["#{charset_label(prefix)} (#{flags})"] = unfold_limits(codes_of)
          end
        end
      end

      max_len, len_largest = unfold_limit_largest(limits, :len)
      max_prefixes, prefixes_largest = unfold_limit_largest(limits, :prefixes)

      out.puts "// #{NOTICE}"
      out.puts
      out.puts '/**', ' * @file naraku/unfold_limit.h', ' * @group case.fold', ' */'
      out.puts
      out.puts '#ifndef NARAKU_UNFOLD_LIMIT_H'
      out.puts '#define NARAKU_UNFOLD_LIMIT_H'
      out.puts
      write_doc_comment(out, 'The maximum length of the result of `nk_encoding_unfold` for any charset ' \
                             "(Unicode #{version}): the largest one is of #{len_largest}.")
      out.puts "#define NK_MAX_UNFOLD_LEN #{max_len}"
      out.puts
      write_doc_comment(out, 'The maximum number of the prefixes of `nk_encoding_unfold_prefixes` for any ' \
                             "charset (Unicode #{version}): the largest one is of #{prefixes_largest}.")
      out.puts "#define NK_MAX_UNFOLD_PREFIXES #{max_prefixes}"
      out.puts
      out.puts '#endif  // NARAKU_UNFOLD_LIMIT_H'
    end

    def write_doc_comment(out, text)
      out.puts '/**'
      text.scan(/\S.{0,76}(?=\s|\z)/).each { out.puts " * #{it}" }
      out.puts ' */'
    end

    def unfold_limit_largest(limits, key)
      max = limits.values.map { it[key] }.max
      largest = limits.select { |_, limit| limit[key] == max }.keys.sort
      [max, "#{largest.first}#{' and others' if largest.size > 1}"]
    end
  end
end
