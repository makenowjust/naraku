# frozen_string_literal: true

require_relative '../generated_files'
require_relative '../translated_files'
require_relative '../../tools/lib/encodings'

module Generators
  module Encodings
    NOTICE = GeneratedFiles.notice(__FILE__)

    SYNTAX_SOURCE_GLOBS = %w[src/arena.c src/error.c src/syntax/**/*.c].freeze
    PRISM_SOURCE_GLOBS = %w[src/prism/**/*.c].freeze
    ENGINE_SOURCE_GLOBS = %w[src/engine/**/*.c].freeze
    COMPILER_SOURCE_GLOBS = %w[src/compiler/**/*.c].freeze
    ONIGMO_SOURCE_GLOBS = %w[src/onigmo/*.c].freeze

    module_function

    def encoding(out, name)
      ruby_name, scheme, = ENCODINGS.fetch(name)
      source = encoding_source(name)
      imported = imported_pointers(source)
      out.puts "// #{NOTICE}"
      out.puts "// The encoding #{ruby_name} (tools/lib/encodings.rb)."
      out.puts
      out.puts '#include <naraku/internal/charset.h>'
      out.puts
      out.puts "#{object_qualifier("nk_encoding_#{name}", imported)} nk_encoding_t nk_encoding_#{name} = {"
      out.puts "  .scheme = #{scheme},"
      data_pointers(source).each { out.puts "  .#{it.field} = #{pointer_initializer(it, imported)}," }
      out.puts '};'
      write_init_function(out, source, imported)
    end

    def onigmo_structure(out, name)
      enc = onigmo_encoding(name)
      out.puts "// #{NOTICE}"
      out.puts "// The encoding #{enc.name} of the API of Onigmo (tools/lib/encodings.rb)."
      out.puts
      out.puts '#include <naraku/encoding.h>'
      out.puts '#include <naraku/internal/onigmo_encoding.h>'
      out.puts '#include <naraku/internal/onigmo_encodings.h>'
      out.puts
      out.puts "const OnigEncodingType OnigEncoding#{enc.symbol} = INK_ONIGMO_ENCODING("
      out.puts "  \"#{enc.name}\", #{enc.max_len}, #{enc.min_len}, #{enc.case_map}, #{enc.flags}, nk_encoding_#{name}"
      out.puts ');'
    end

    def onigmo_declarations(out)
      out.puts "// #{NOTICE}"
      out.puts '// The encodings of the API of Onigmo that naraku_onigmo.h does not declare.'
      out.puts
      out.puts '#ifndef NARAKU_INTERNAL_ONIGMO_ENCODINGS_H'
      out.puts '#define NARAKU_INTERNAL_ONIGMO_ENCODINGS_H'
      out.puts
      out.puts '#include <naraku_onigmo.h>'
      out.puts
      (ENCODINGS.keys - ONIGMO_DECLARED_ENCODINGS.keys).each do |name|
        out.puts "ONIG_EXTERN const OnigEncodingType OnigEncoding#{onigmo_encoding(name).symbol};"
      end
      out.puts
      out.puts '/** The encodings of the API of Onigmo, as `X(SYMBOL, NAME)` with `nk_encoding_NAME` each. */'
      items = ENCODINGS.keys.map { "  X(#{onigmo_encoding(it).symbol}, #{it})" }
      head = '#define INK_ONIGMO_ENCODINGS(X)'
      width = [head, *items[0..-2]].map(&:size).max
      out.puts "#{head.ljust(width)} \\"
      items[0..-2].each { out.puts "#{it.ljust(width)} \\" }
      out.puts items.last
      out.puts
      out.puts '#endif  // NARAKU_INTERNAL_ONIGMO_ENCODINGS_H'
    end

    def write_init_function(out, source, imported)
      return if imported.empty?

      parameters = init_parameters(imported).map { |type, name, _| "const #{type}* #{name}" }
      out.puts
      out.puts '#if defined(NARAKU_SHARED_DATA_IMPORTED)'
      out.puts '// The pointers to the data of the common sources, which may be in another'
      out.puts '// library (naraku/internal/charset.h).'
      out.puts "void #{init_function(source)}(#{parameters.join(', ')}) {"
      imported.each { out.puts "  #{it.object}.#{it.field} = #{it.target.delete_prefix('ink_charset_')};" }
      out.puts '}'
      out.puts '#endif'
    end

    def init_encodings = ENCODINGS.keys.reject { imported_pointers(encoding_source(it)).empty? }

    def declarations(out)
      compat = COMPAT_CHARSETS.values.map(&:first)
      out.puts "// #{NOTICE}"
      out.puts '// The charsets of the encodings, each in a source of its own, with'
      out.puts '// NARAKU_SHARED_DATA: a host may build the sources of an encoding apart from the'
      out.puts '// common sources.'
      out.puts
      out.puts '#ifndef NARAKU_INTERNAL_CHARSETS_H'
      out.puts '#define NARAKU_INTERNAL_CHARSETS_H'
      out.puts
      out.puts "// The compat charsets (`#{File.basename(charset_source('NAME'))}`)."
      compat.each { out.puts "NARAKU_SHARED_DATA const ink_charset_t #{it};" }
      out.puts
      out.puts "// The case mapping of strings of the compat charsets (`#{File.basename(case_maps_source('NAME'))}`)."
      compat.each { out.puts "NARAKU_SHARED_DATA const ink_case_map_table_t #{it}_case_maps;" }
      out.puts
      out.puts "// The consistent charsets (`#{File.basename(charset_source('NAME_consistent'))}`)."
      CONSISTENT_CHARSETS.each_value { |symbol, _| out.puts "NARAKU_SHARED_DATA const ink_charset_t #{symbol};" }
      out.puts
      out.puts '#if defined(NARAKU_SHARED_DATA_IMPORTED)'
      out.puts '// The functions that set the pointers of the encodings of NARAKU_INIT_ENCODINGS'
      out.puts '// to the data of the common sources, and `INK_ENCODING_NAME_INIT()`, the call of'
      out.puts '// each with the addresses of the symbols.'
      init_encodings.each do |name|
        source = encoding_source(name)
        function = init_function(source)
        parameters = init_parameters(imported_pointers(source))
        declared = parameters.map { |type, name, _| "const #{type}* #{name}" }
        # As clang-format writes them (the header is formatted with the others).
        prototype = "void #{function}(#{declared.join(', ')});"
        out.puts prototype.size <= 120 ? prototype : "void #{function}(\n#{declared.map { "  #{it}" }.join(",\n")}\n);"
        call = "#{function}(#{parameters.map { |_, _, symbol| "&#{symbol}" }.join(', ')})"
        macro = "#define #{function.upcase}() #{call}"
        out.puts macro.size <= 120 ? macro : "#define #{function.upcase}() \\\n  #{call}"
      end
      out.puts '#endif'
      out.puts
      out.puts '#endif  // NARAKU_INTERNAL_CHARSETS_H'
    end

    def make_variable(out, name, values)
      out.puts "#{name} =#{' \\' unless values.empty?}"
      values.each_with_index { |value, i| out.puts "\t#{value}#{' \\' if i < values.size - 1}" }
    end

    def sources(out)
      of_encoding = ENCODINGS.keys.to_h { [it, encoding_sources(it)] }
      light_parser = [*LIGHT_PARSER_SOURCES, 'src/error.c'].sort
      syntax = Dir.glob(SYNTAX_SOURCE_GLOBS) - light_parser
      prism = Dir.glob(PRISM_SOURCE_GLOBS)
      engine = Dir.glob(ENGINE_SOURCE_GLOBS)
      compiler = Dir.glob(COMPILER_SOURCE_GLOBS) - CompilerTranslation::PARTS
      onigmo = Dir.glob(ONIGMO_SOURCE_GLOBS)
      onigmo_encodings = ENCODINGS.keys.flat_map { onigmo_encoding_sources(it) }
      common = Dir.glob('src/**/*.c') - encodings_by_source.keys - light_parser - syntax - prism - engine - compiler -
               CompilerTranslation::PARTS - onigmo - onigmo_encodings
      missing = encodings_by_source.keys.reject { File.exist?(it) }
      raise "missing sources: #{missing.join(' ')}" unless missing.empty?

      # The encodings that share a source are of one base, so that the library of
      # the base has the source.
      mixed = encodings_by_source.select { |_, users| users.map { base_encoding(it) }.uniq.size > 1 }.keys
      raise "sources of encodings of several bases: #{mixed.join(' ')}" unless mixed.empty?

      imported = encodings_by_source.keys.reject { imported_pointers(it).empty? } - of_encoding.keys.map { encoding_source(it) }
      raise "imported pointers out of the definitions of the encodings: #{imported.join(' ')}" unless imported.empty?

      out.puts "# #{NOTICE}"
      out.puts <<~COMMENT.gsub(/^(?=.)/, '# ').gsub(/^$/, '#')
        The sources of Naraku by the encodings, for a host that builds the
        encodings apart. The paths are relative to the root of Naraku.

        - NARAKU_COMMON_SOURCES: the sources that every encoding needs.
        - NARAKU_ENCODINGS: the encodings (`nk_encoding_NAME`).
        - NARAKU_ENCODING_NAME_SOURCES: the sources of the encoding NAME besides the
          common ones.
        - NARAKU_ENCODING_NAME_SHARED_SOURCES: those of them that other encodings
          also need.
        - NARAKU_ENCODING_NAME_BASE: the encoding whose library has the encoding
          NAME: for a replica in Ruby that shares the compat charset of another
          encoding, that encoding; NAME itself for the others.
        - NARAKU_ENCODING_NAME_ONIGMO_SOURCES: the encoding NAME of the API of
          Onigmo, on its sources and NARAKU_ONIGMO_SOURCES.
        - NARAKU_LIGHT_PARSER_SOURCES: the light parser (`nk_parse_light`), the
          check of the fragments (`nk_parse_fragments`) and the messages of the
          errors, on the common sources.
        - NARAKU_SYNTAX_SOURCES: the parser, on the common sources and the sources
          of the light parser.
        - NARAKU_PRISM_SOURCES: the encodings for prism and the parse of the regexp
          literals, on the common sources and the sources of the light parser.
        - NARAKU_ENGINE_SOURCES: the matching, on the common sources.
        - NARAKU_COMPILER_SOURCES: the compiler, on the common sources and the
          sources of the light parser, the parser, us_ascii and utf_8.
          #{CompilerTranslation::UNITY} includes the generated sources of the
          compiler and its runtime, which are not compiled alone.
        - NARAKU_ONIGMO_SOURCES: the API of Onigmo, on the common sources, the
          sources of the light parser, the parser, the matching and the compiler,
          and the sources of ascii_8bit with its encoding of the API of Onigmo
          (the default).
        - NARAKU_INIT_ENCODINGS: the encodings that point to the data of the common
          sources, which may be in another library.

        A source must be in one library only. The common sources go into one
        library, with the sources of the parsers and for prism if the host has
        them; the sources of an encoding go into the library of its base, which
        may be the library of the common sources. Where the address of the data of
        another library is not a constant (the data imported from a DLL with
        MSVC), the host compiles the sources with NARAKU_SHARED_DATA_IMPORTED, and
        calls `ink_encoding_NAME_init` of NARAKU_INIT_ENCODINGS when it loads a
        library of encodings.
      COMMENT
      out.puts
      make_variable(out, 'NARAKU_COMMON_SOURCES', common)
      out.puts
      make_variable(out, 'NARAKU_LIGHT_PARSER_SOURCES', light_parser)
      out.puts
      make_variable(out, 'NARAKU_SYNTAX_SOURCES', syntax)
      out.puts
      make_variable(out, 'NARAKU_PRISM_SOURCES', prism)
      out.puts
      make_variable(out, 'NARAKU_ENGINE_SOURCES', engine)
      out.puts
      make_variable(out, 'NARAKU_COMPILER_SOURCES', compiler)
      out.puts
      make_variable(out, 'NARAKU_ONIGMO_SOURCES', onigmo)
      out.puts
      make_variable(out, 'NARAKU_INIT_ENCODINGS', init_encodings)
      out.puts
      make_variable(out, 'NARAKU_ENCODINGS', of_encoding.keys)
      of_encoding.each do |name, sources|
        out.puts
        out.puts "# #{ENCODINGS.fetch(name).first}"
        make_variable(out, "NARAKU_ENCODING_#{name}_SOURCES", sources)
        make_variable(out, "NARAKU_ENCODING_#{name}_SHARED_SOURCES", sources.select { shared_source?(it) })
        out.puts "NARAKU_ENCODING_#{name}_BASE = #{base_encoding(name)}"
        make_variable(out, "NARAKU_ENCODING_#{name}_ONIGMO_SOURCES", onigmo_encoding_sources(name))
      end
    end

    def prism_header(out)
      out.puts "// #{NOTICE}"
      out.puts
      out.puts '/**', ' * @file naraku/prism_encodings.h', ' * @group prism.encodings', ' */'
      out.puts
      out.puts '#ifndef NARAKU_PRISM_ENCODINGS_H'
      out.puts '#define NARAKU_PRISM_ENCODINGS_H'
      out.puts
      out.puts '#ifdef __cplusplus'
      out.puts 'extern "C" {'
      out.puts '#endif'
      out.puts
      PRISM_ENCODINGS.each_key { out.puts "NARAKU_EXPORTED_DATA const nk_prism_encoding_t nk_prism_encoding_#{it};" }
      out.puts
      # The backslashes aligned as clang-format does.
      name_list = lambda do |head, names|
        items = names.map { "  X(#{it})" }
        width = [head, *items[0..-2]].map(&:size).max
        out.puts "#{head.ljust(width)} \\"
        items[0..-2].each { out.puts "#{it.ljust(width)} \\" }
        out.puts items.last
      end
      out.puts '/** The NAMEs of the encodings above, as `X(NAME)` each. */'
      name_list.call('#define NK_PRISM_ENCODING_NAMES(X)', PRISM_ENCODINGS.keys)
      out.puts
      out.puts "/** The NAMEs of the encodings of prism's minimal build. */"
      name_list.call('#define NK_PRISM_MINIMAL_ENCODING_NAMES(X)', PRISM_MINIMAL_ENCODINGS)
      out.puts
      out.puts '#ifdef __cplusplus'
      out.puts '}'
      out.puts '#endif'
      out.puts
      out.puts '#endif  // NARAKU_PRISM_ENCODINGS_H'
    end

    def prism_encodings(out, group)
      unknown = PRISM_MINIMAL_ENCODINGS - PRISM_ENCODINGS.keys
      raise "unknown encodings: #{unknown.join(', ')}" unless unknown.empty?

      names =
        case group
        when 'minimal' then PRISM_ENCODINGS.keys & PRISM_MINIMAL_ENCODINGS
        when 'others' then PRISM_ENCODINGS.keys - PRISM_MINIMAL_ENCODINGS
        else raise ArgumentError, "unknown group of the encodings for prism: #{group}"
        end

      out.puts "// #{NOTICE}"
      charsets = names.map { PRISM_ENCODINGS[it][1] }.uniq - ['ink_charset_unicode']
      out.puts
      charsets.each { out.puts "extern const ink_constant_start_set_t #{prism_constant_start(it)};" }
      names.each do |name|
        scheme, charset = PRISM_ENCODINGS[name]
        out.puts
        out.puts "const nk_prism_encoding_t nk_prism_encoding_#{name} = {"
        out.puts "  .scheme = #{scheme},"
        if charset == 'ink_charset_unicode'
          out.puts '  .constant_start = NULL,'
        else
          out.puts "  .constant_start = &#{prism_constant_start(charset)},"
        end
        out.puts '};'
      end
    end

    def prism_build_sources(out)
      out.puts "# #{NOTICE}"
      out.puts <<~COMMENT.gsub(/^(?=.)/, '# ').gsub(/^$/, '#')
        The sources of Naraku that prism compiles, for the builds of prism. The
        paths are relative to the root of Naraku.

        - NARAKU_PRISM_BUILD_SOURCES: with all the encodings for prism.
        - NARAKU_PRISM_MINIMAL_BUILD_SOURCES: with only the encodings of prism's
          minimal build.

        Each list builds alone, without the other sources of Naraku.
      COMMENT
      out.puts
      make_variable(out, 'NARAKU_PRISM_BUILD_SOURCES', prism_sources(PRISM_ENCODINGS.keys))
      out.puts
      make_variable(out, 'NARAKU_PRISM_MINIMAL_BUILD_SOURCES', prism_sources(PRISM_ENCODINGS.keys & PRISM_MINIMAL_ENCODINGS))
    end
  end
end
