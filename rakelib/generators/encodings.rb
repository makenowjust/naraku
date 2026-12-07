# frozen_string_literal: true

require_relative '../generated_files'
require_relative '../../tools/lib/encodings'

module Generators
  # The generators of the sources of the encodings from the tables of
  # tools/lib/encodings.rb, of the lists of the sources by the encodings
  # (sources.mk), and of the encodings for prism and the lists of the sources
  # that prism compiles (prism_sources.mk).
  module Encodings
    NOTICE = GeneratedFiles.notice(__FILE__)

    # The sources of the parser (naraku/syntax.h, and the messages of the errors of
    # naraku/error.h) and of the API for prism (naraku_prism.h).
    SYNTAX_SOURCE_GLOBS = %w[src/arena.c src/error.c src/syntax/**/*.c].freeze
    PRISM_SOURCE_GLOBS = %w[src/prism/**/*.c].freeze
    # The sources of the matching (naraku/internal/engine.h).
    ENGINE_SOURCE_GLOBS = %w[src/engine/**/*.c].freeze
    # The sources of the compiler (naraku/internal/compiler.h).
    COMPILER_SOURCE_GLOBS = %w[src/compiler/**/*.c].freeze

    module_function

    # The definition of `nk_encoding_NAME`, a source of its own
    # (`encoding_NAME.c`).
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

    # The function that passes the imported pointers `imported` of the source
    # `source`, under NARAKU_SHARED_DATA_IMPORTED.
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

    # The encodings with imported pointers (`imported_pointers` of their
    # definitions; the other sources have none).
    def init_encodings = ENCODINGS.keys.reject { imported_pointers(encoding_source(it)).empty? }

    # The declarations of the charsets and their case mapping of strings, and of
    # the functions that pass the imported pointers (`imported_pointers`;
    # include/naraku/internal/charsets.h).
    def declarations(out)
      compat = COMPAT_CHARSETS.values.map(&:first)
      out.puts "// #{NOTICE}"
      out.puts '// The charsets of the encodings (tools/lib/encodings.rb), each defined in a'
      out.puts '// source of its own (src/encoding/charset/generated/), with NARAKU_SHARED_DATA'
      out.puts '// (naraku/internal/charset.h): a host may build the sources of an encoding'
      out.puts '// apart from the common sources (sources.mk).'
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
      out.puts '// The functions that pass the pointers of the encodings'
      out.puts '// `NARAKU_INIT_ENCODINGS` (sources.mk) to the data of the common sources'
      out.puts '// (naraku/internal/charset.h), and `INK_ENCODING_NAME_INIT()` for each, the'
      out.puts '// call with the addresses of the symbols.'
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

    # Writes `NAME = \` and the values, one per line.
    def make_variable(out, name, values)
      out.puts "#{name} =#{' \\' unless values.empty?}"
      values.each_with_index { |value, i| out.puts "\t#{value}#{' \\' if i < values.size - 1}" }
    end

    # The sources of Naraku by the encodings, the parser and the API for prism,
    # as a fragment of a Makefile (sources.mk; the sources of src/ as they are
    # when it runs).
    def sources(out)
      of_encoding = ENCODINGS.keys.to_h { [it, encoding_sources(it)] }
      syntax = Dir.glob(SYNTAX_SOURCE_GLOBS)
      prism = Dir.glob(PRISM_SOURCE_GLOBS)
      engine = Dir.glob(ENGINE_SOURCE_GLOBS)
      compiler = Dir.glob(COMPILER_SOURCE_GLOBS)
      common = Dir.glob('src/**/*.c') - encodings_by_source.keys - syntax - prism - engine - compiler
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
        encodings apart (e.g. each in a library loaded on demand), the common
        sources, and the sources of the parser and of the API for prism. The paths
        are relative to the root of Naraku.

        - NARAKU_COMMON_SOURCES: the sources that every encoding needs: the
          operations of the schemes and the encodings (naraku/encoding.h), the
          Unicode charset and its tables, and the compat charset of ASCII.
        - NARAKU_ENCODINGS: the encodings (`nk_encoding_NAME`, naraku/encoding.h).
        - NARAKU_ENCODING_NAME_SOURCES: the sources of the encoding NAME besides the
          common ones: its definition, its charsets (with their sets of the codes
          that begin a constant name), and its case mapping of strings.
        - NARAKU_ENCODING_NAME_SHARED_SOURCES: those of them that other encodings
          also need: the compat charset of an encoding that Ruby replicates and its
          case mapping of strings.
        - NARAKU_ENCODING_NAME_BASE: the encoding whose library has the encoding
          NAME: for a replica in Ruby that shares the compat charset of another
          encoding (e.g. MacJapanese of Shift_JIS), that encoding; NAME itself for
          the others.
        - NARAKU_SYNTAX_SOURCES: the parser (naraku/syntax.h) and the messages of the
          errors (naraku/error.h), on the common sources (and the encodings that the
          host parses with).
        - NARAKU_PRISM_SOURCES: the encodings for prism and the parse of the regexp
          literals (naraku_prism.h), on the common sources and the sources of the
          parser, with copies of the sets of the codes that begin a constant name
          of the compat charsets (no source of an encoding).
        - NARAKU_ENGINE_SOURCES: the matching (naraku/internal/engine.h), on the
          common sources.
        - NARAKU_COMPILER_SOURCES: the compiler (naraku/internal/compiler.h), on
          the common sources and the sources of the parser.
        - NARAKU_INIT_ENCODINGS: the encodings that point to the data of the common
          sources (the Unicode charsets, and the compat charset of ASCII and its
          case mapping of strings), which may be in another library: under
          NARAKU_SHARED_DATA_IMPORTED, the source of the encoding NAME defines
          `ink_encoding_NAME_init`, which takes those addresses
          (naraku/internal/charset.h).

        A static link of the common sources and of the sources of some encodings
        takes no other encoding. When the sources go into several libraries (e.g.
        the common ones and some encodings into one, and each other encoding into
        one of its own), a source must be in one library only, and the symbols of
        the charsets and their case mapping of strings (declared with
        NARAKU_SHARED_DATA in naraku/internal/charset.h) visible to the others.
        The common sources go into one library, with the sources of the parser and
        for prism if the host has them; the sources of an encoding go into the
        library of its base (NARAKU_ENCODING_NAME_BASE), which is one library with
        the sources of the encodings of the base, and may be the library of the
        common sources. So only the data of the common sources may be in another
        library than an encoding that points to them. Where the address of the
        data of another library is not a constant (the data imported from a DLL
        with MSVC), the host compiles the sources with NARAKU_SHARED_DATA_IMPORTED,
        and calls `ink_encoding_NAME_init` of NARAKU_INIT_ENCODINGS when it loads
        a library of encodings.
      COMMENT
      out.puts
      make_variable(out, 'NARAKU_COMMON_SOURCES', common)
      out.puts
      make_variable(out, 'NARAKU_SYNTAX_SOURCES', syntax)
      out.puts
      make_variable(out, 'NARAKU_PRISM_SOURCES', prism)
      out.puts
      make_variable(out, 'NARAKU_ENGINE_SOURCES', engine)
      out.puts
      make_variable(out, 'NARAKU_COMPILER_SOURCES', compiler)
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
      end
    end

    # -------------------------------------------------------------------------
    # The encodings for prism
    # -------------------------------------------------------------------------
    #
    # The encodings for prism (`nk_prism_encoding_t`): the declarations and the
    # lists of their names (include/naraku/prism_encodings.h), and their
    # definitions, which point to the copies of the sets of the codes that begin
    # a constant name of their compat charsets
    # (src/prism/generated/constant_start_*.c): those of prism's minimal
    # build (compiled by src/prism/prism.c) and the others (compiled by
    # src/prism/others.c), and the lists of the sources that prism compiles.

    # The declarations and the lists of the names (include/naraku/prism_encodings.h).
    def prism_header(out)
      out.puts "// #{NOTICE}"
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

    # The definitions of the encodings for prism of prism's minimal build
    # (`minimal`) or of the others (`others`).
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
      # The copies of the sets (src/prism/generated/constant_start_*.c).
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

    # The sources of Naraku that prism compiles (`prism_sources`), as a fragment
    # of a Makefile (prism_sources.mk), so that a build of prism takes them
    # without Ruby.
    def prism_build_sources(out)
      out.puts "# #{NOTICE}"
      out.puts <<~COMMENT.gsub(/^(?=.)/, '# ').gsub(/^$/, '#')
        The sources of Naraku that prism compiles (include/naraku_prism.h), for
        the builds of prism. The paths are relative to the root of Naraku.

        - NARAKU_PRISM_BUILD_SOURCES: the sources with all the encodings for
          prism.
        - NARAKU_PRISM_MINIMAL_BUILD_SOURCES: the sources with only the encodings
          of prism's minimal build (`NK_PRISM_MINIMAL_ENCODING_NAMES`).

        Each list builds alone, without the other sources of Naraku: the reading
        of a character of the schemes, the sets of the codes that begin a constant
        name, the definitions of the encodings for prism, and the parse of the
        regexp literals (`nk_prism_parse_regexp`); not the charsets, nor
        `nk_encoding_t` (test/builds/prism_sources).
      COMMENT
      out.puts
      make_variable(out, 'NARAKU_PRISM_BUILD_SOURCES', prism_sources(PRISM_ENCODINGS.keys))
      out.puts
      make_variable(out, 'NARAKU_PRISM_MINIMAL_BUILD_SOURCES', prism_sources(PRISM_ENCODINGS.keys & PRISM_MINIMAL_ENCODINGS))
    end
  end
end
