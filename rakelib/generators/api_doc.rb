# frozen_string_literal: true

require 'json'
require 'open3'

require_relative '../generated_files'

module Generators
  # The generator of the documentation of the C API in Markdown from the headers
  # (include/*.h and include/naraku/*.h, and include/naraku/internal/*.h with
  # the headers `'internal'`), as the compiler reads them: the declarations are found in the
  # syntax tree that clang dumps (`-Xclang -ast-dump=json`) and written as the
  # text of the header in their ranges (without comments), with the documentation comments
  # (`/** ... */`) that clang attaches to them (of an enumerator, only the one
  # written for it) and the values of the
  # enumerators; the macros are the ones that the preprocessor keeps (`-E -dM`),
  # written as their definitions in the header, with the comments before them.
  # Nothing is written as clang prints it, so the output does not depend on the
  # version of clang.
  #
  # A header is named by its path in include/ (e.g. naraku/scheme.h, or
  # naraku/internal/charset.h). The public headers are the headers of include/
  # and include/naraku/, read without the internal ones; `'internal'` takes the
  # internal ones of include/naraku/internal too. The index lists the headers
  # and the public declarations without a documentation comment. CLANG is the
  # command of clang (`clang` by default).
  module ApiDoc
    NOTICE = GeneratedFiles.notice(__FILE__)
    INCLUDE_DIR = File.join(GeneratedFiles::ROOT, 'include')
    CLANG = ENV.fetch('CLANG', 'clang')

    module_function

    # A declaration of a header: `kind` (:macro, :function, :type, :variable),
    # its name, the declaration as written in the header, its documentation (nil
    # without one), its fields and enumerators (`fields`, as `[name, value, text]`:
    # the value of an enumerator, and the documentation), and its offset in the
    # header.
    Entry = Struct.new(:kind, :name, :code, :doc, :fields, :offset, keyword_init: true)

    # The headers, in the order of the translation unit: the ones of include/
    # first (naraku/prism_encodings.h is a part of naraku_prism.h, which declares
    # the type that it uses).
    def header_names(headers)
      raise ArgumentError, "unknown headers: #{headers}" unless %w[public internal].include?(headers)

      patterns = headers == 'internal' ? ['*.h', 'naraku/*.h', 'naraku/internal/*.h'] : ['*.h', 'naraku/*.h']
      patterns.flat_map { Dir[File.join(INCLUDE_DIR, it)] }.map { it.delete_prefix("#{INCLUDE_DIR}/") }
    end

    # The translation unit that includes the headers.
    def unit(names) = names.map { "#include <#{it}>\n" }.join

    def clang(args, input)
      out, err, status = Open3.capture3(CLANG, '-x', 'c', '-std=c99', "-I#{INCLUDE_DIR}", *args, '-', stdin_data: input)
      raise "clang failed: #{err}" unless status.success?

      out
    end

    # The text of a documentation comment `/** ... */` (or `///` lines) without
    # its marks and the leading `*` of its lines.
    def comment_text(raw)
      lines = raw.sub(%r{\A/\*\*<?}, '').sub(%r{\*/\z}, '').lines.map(&:rstrip)
      lines = lines.map { it.sub(%r{\A\s*///\s?}, '').sub(/\A\s*\*( |\z)/, '').sub(/\A\s+\z/, '') }
      lines.shift while lines.first&.strip&.empty?
      lines.pop while lines.last&.strip&.empty?
      lines[0] = lines[0].lstrip unless lines.empty?
      lines.join("\n").force_encoding(Encoding::UTF_8)
    end

    # The range of the documentation comment around `offset` of `source` (an
    # offset in the comment, as clang gives it).
    def comment_range_at(source, offset)
      start = source.rindex('/**', offset) || source.rindex('///', offset)
      return nil unless start

      finish = source.index('*/', start)
      return nil unless finish

      start...(finish + 2)
    end

    # The documentation comment around `offset` of `source`.
    def comment_at(source, offset)
      range = comment_range_at(source, offset)
      range && comment_text(source[range])
    end

    # The location of a node in the file it is expanded in.
    def location(node)
      loc = node['loc'] || {}
      loc = loc['expansionLoc'] || loc
      [loc['file'], loc['offset'], node.dig('range', 'begin', 'expansionLoc', 'file') || node.dig('range', 'begin', 'file')]
    end

    def comment_offset(node)
      full = (node['inner'] || []).find { it['kind'] == 'FullComment' }
      full && (full.dig('loc', 'offset') || full.dig('range', 'begin', 'offset'))
    end

    def comment_of(node, source)
      offset = comment_offset(node)
      offset && comment_at(source, offset)
    end

    # The documentation comment of an enumerator: the one just before it (with
    # only spaces between them), or the one after it on its line (`/**< ... */`).
    # clang also gives an enumerator the comment of an enumerator before it, as
    # only `,` is between them.
    def enumerator_comment(member, source)
      offset = comment_offset(member)
      range = offset && comment_range_at(source, offset)
      return nil unless range

      member_offset = offset_of(member.dig('range', 'begin'))
      own = if range.begin < member_offset
              !source[range].start_with?('/**<') && source[range.end...member_offset].strip.empty?
            else
              !source[member_offset...range.begin].include?("\n")
            end
      own ? comment_text(source[range]) : nil
    end

    # The offset of a location in the file it is expanded in, and the offset of
    # the end of its token.
    def offset_of(loc) = (loc['expansionLoc'] || loc)['offset']

    def token_end_of(loc)
      loc = loc['expansionLoc'] || loc
      loc['offset'] + loc['tokLen']
    end

    # The text of `source[from...to]` without comments, its lines without the
    # spaces at their ends and without the empty ones.
    def code_text(source, from, to)
      text = source[from...to].gsub(%r{/\*.*?\*/}m, '').gsub(%r{//[^\n]*}, '')
      text.lines.map(&:rstrip).reject(&:empty?).join("\n").force_encoding(Encoding::UTF_8)
    end

    # The declaration of a node as written in the header: its range (a function
    # without its body), with `;`.
    def declaration_text(node, source)
      from = offset_of(node.dig('range', 'begin'))
      body = (node['inner'] || []).find { it['kind'] == 'CompoundStmt' }
      to = body ? offset_of(body.dig('range', 'begin')) : token_end_of(node.dig('range', 'end'))
      "#{code_text(source, from, to)};"
    end

    # Whether the range of `inner` is in the range of `outer`.
    def within?(inner, outer)
      offset_of(outer.dig('range', 'begin')) <= offset_of(inner.dig('range', 'begin')) &&
        token_end_of(inner.dig('range', 'end')) <= token_end_of(outer.dig('range', 'end'))
    end

    # The value of the first constant expression in a node (the value of an
    # enumerator written in the source).
    def constant_value(node)
      return Integer(node['value']) if node['kind'] == 'ConstantExpr'

      (node['inner'] || []).each do |child|
        value = constant_value(child)
        return value if value
      end
      nil
    end

    # The fields of a struct or union with their documentation, and the
    # enumerators of an enum with their values (the ones not written are the
    # previous value plus one) and their documentation.
    def tag_fields(node, source)
      next_value = 0
      (node['inner'] || []).filter_map do |member|
        case member['kind']
        when 'FieldDecl'
          doc = comment_of(member, source)
          [member['name'], nil, doc] if doc
        when 'EnumConstantDecl'
          value = constant_value(member) || next_value
          next_value = value + 1
          [member['name'], value, enumerator_comment(member, source)]
        end
      end
    end

    # The entries of the header `name` (in the order of the header).
    def entries_of(name, tree, macros)
      path = File.join(INCLUDE_DIR, name)
      # The offsets of clang are of bytes.
      source = File.binread(path)
      entries = []
      current = nil
      pending_tag = nil
      tree['inner'].each do |node|
        file, offset, = location(node)
        current = file if file
        next unless current && File.expand_path(current) == path
        next if node['isImplicit'] || node['name'].to_s.start_with?('__')

        case node['kind']
        when 'RecordDecl', 'EnumDecl'
          if node['name']
            next unless node['completeDefinition'] || node['inner']

            keyword = node['kind'] == 'EnumDecl' ? 'enum' : node['tagUsed']
            entries << Entry.new(kind: :type, name: "#{keyword} #{node['name']}", code: declaration_text(node, source),
                                 doc: comment_of(node, source), fields: tag_fields(node, source), offset:)
          else
            pending_tag = node
          end
        when 'TypedefDecl'
          # The struct, union or enum without a name that the typedef defines (in its range).
          tag = pending_tag if pending_tag && within?(pending_tag, node)
          doc = comment_of(node, source) || (tag && comment_of(tag, source))
          entries << Entry.new(kind: :type, name: node['name'], code: declaration_text(node, source), doc:,
                               fields: tag ? tag_fields(tag, source) : [], offset:)
          pending_tag = nil
        when 'FunctionDecl'
          entries << Entry.new(kind: :function, name: node['name'], code: declaration_text(node, source),
                               doc: comment_of(node, source), fields: [], offset:)
        when 'VarDecl'
          entries << Entry.new(kind: :variable, name: node['name'], code: declaration_text(node, source),
                               doc: comment_of(node, source), fields: [], offset:)
        end
      end
      entries + macro_entries(source, macros)
    end

    # The definition of a macro at `offset` of `source`: its lines (with the ones
    # continued by `\`).
    def macro_text(source, offset)
      finish = offset
      finish = source.index("\n", finish) + 1 while source[finish..].start_with?(/[^\n]*\\\n/)
      line_end = source.index("\n", finish) || source.size
      code_text(source, offset, line_end)
    end

    def words(text) = text.gsub("\\\n", ' ').split

    # The macros defined in the header `source` (but its include guard) that the
    # preprocessor keeps (`macros`: name => the words of its definition), as
    # written in the header: of a macro defined in several places (in branches of
    # `#if`), the definition that the preprocessor keeps.
    def macro_entries(source, macros)
      guard = source[/^#ifndef\s+(\w+)\s*\n#define\s+\1\b/, 1]
      found = Hash.new { |h, k| h[k] = [] }
      source.to_enum(:scan, /^[ \t]*#[ \t]*define[ \t]+(\w+)/).each do
        name = Regexp.last_match(1)
        found[name] << Regexp.last_match.begin(0) if name != guard && macros.key?(name)
      end
      found.map do |name, offsets|
        offset = offsets.find { words(macro_text(source, it).sub(/\A\s*#\s*define/, '#define')) == macros[name] } ||
                 offsets.first
        before = source[0...offset].rstrip
        start = before.end_with?('*/') ? before.rindex('/**') : nil
        doc = start && !before[start..].include?("*/\n") ? comment_text(before[start..]) : nil
        Entry.new(kind: :macro, name:, code: macro_text(source, offset), doc:, fields: [], offset:)
      end
    end

    def parse(names)
      @parsed ||= {}
      @parsed[names] ||= parse_uncached(names)
    end

    def parse_uncached(names)
      tree = JSON.parse(clang(['-Xclang', '-ast-dump=json', '-fsyntax-only'], unit(names)))
      macros = clang(['-E', '-dM'], unit(names)).lines.to_h { [it[/\A#define (\w+)/, 1], words(it)] }
      [tree, macros]
    end

    # The description of the header: its `@file` comment, without the `@file` line.
    def header_doc(name)
      source = File.read(File.join(INCLUDE_DIR, name))
      raw = source[%r{/\*\*(?:(?!\*/).)*?@file(?:(?!\*/).)*\*/}m]
      return nil unless raw

      text = comment_text(raw).lines.reject { it.include?('@file') }.join.strip
      text.empty? ? nil : text
    end

    # Runs of at least RUN entries of a kind without documentation whose names
    # share a prefix longer than `nk_` (e.g. the macros of the generated names of
    # the properties) are shown together.
    RUN = 5

    def prefix_of(names)
      first, last = names.minmax
      common = first.each_char.zip(last.each_char).take_while { |a, b| a == b }.map(&:first).join
      common[/\A.*_/] || common
    end

    def groups(entries)
      result = []
      entries.each do |entry|
        last = result.last
        if last.is_a?(Array) && entry.doc.nil? && last.first.kind == entry.kind &&
           prefix_of([*last.map(&:name), entry.name]).size > 3
          last << entry
        elsif entry.doc.nil?
          result << [entry]
        else
          result << entry
        end
      end
      result.flat_map { |group| group.is_a?(Array) && group.size < RUN ? group.map { [it] } : [group] }
            .map { it.is_a?(Array) && it.size == 1 ? it.first : it }
    end

    def anchor(name) = name.downcase.gsub(/[^a-z0-9_ -]/, '').tr(' ', '-')

    def generated_line = "<!-- #{NOTICE} -->"

    def write_header_page(out, name, entries)
      out.puts generated_line
      out.puts
      out.puts "# #{name}"
      out.puts
      if (doc = header_doc(name))
        out.puts doc
        out.puts
      end
      undocumented = []
      groups(entries).each do |item|
        if item.is_a?(Array)
          title = "#{prefix_of(item.map(&:name))}*"
          undocumented << "`#{title}` (#{item.size} #{item.first.kind}s)"
          out.puts "## `#{title}`"
          out.puts
          out.puts "#{item.size} #{item.first.kind}s without a description."
          out.puts
          out.puts '```c'
          item.each { out.puts it.code }
          out.puts '```'
        else
          undocumented << "`#{item.name}`" unless item.doc
          out.puts "## `#{item.name}`"
          out.puts
          out.puts '```c'
          out.puts item.code
          out.puts '```'
          out.puts
          out.puts item.doc || '(No description.)'
          unless item.fields.empty?
            out.puts
            item.fields.each do |member, value, text|
              head = value.nil? ? "`#{member}`" : "`#{member}` = #{value}"
              out.puts text ? "- #{head}: #{text.gsub("\n", "\n  ")}" : "- #{head}"
            end
          end
        end
        out.puts
      end
      return if undocumented.empty?

      out.puts '## Declarations without a description'
      out.puts
      undocumented.each { out.puts "- #{it}" }
      out.puts
    end

    def write_index(out, names, entries_by_header)
      out.puts generated_line
      out.puts
      out.puts '# The C API of Naraku'
      out.puts
      out.puts 'The documentation of the headers of `include/`, made from the declarations'
      out.puts 'as the compiler reads them and their documentation comments'
      out.puts "(`rake doc`, `#{GeneratedFiles.source_path(__FILE__)}`)."
      out.puts
      out.puts '| Header | Declarations | Without a description |'
      out.puts '|---|--:|--:|'
      names.each do |name|
        entries = entries_by_header.fetch(name)
        out.puts "| [#{name}](#{name.sub(/\.h\z/, '.md')}) | #{entries.size} | #{entries.count { it.doc.nil? }} |"
      end
      out.puts
      out.puts '## Declarations without a description'
      out.puts
      names.each do |name|
        items = groups(entries_by_header.fetch(name)).filter_map do |item|
          if item.is_a?(Array)
            "`#{prefix_of(item.map(&:name))}*` (#{item.size} #{item.first.kind}s)"
          elsif item.doc.nil?
            "`#{item.name}`"
          end
        end
        next if items.empty?

        out.puts "- [#{name}](#{name.sub(/\.h\z/, '.md')}): #{items.join(', ')}"
      end
      out.puts
    end

    # The page of the header `name` (docs/api/c/NAME.md) among the public headers
    # (`headers` 'public'), or among all the headers with the internal ones
    # ('internal').
    def page(out, name, headers = 'public')
      names = header_names(headers)
      raise ArgumentError, "not a header of include/: #{name}" unless names.include?(name)

      tree, macros = parse(names)
      write_header_page(out, name, entries_of(name, tree, macros).sort_by(&:offset))
    end

    # The index of the headers (docs/api/c/README.md), as `page`.
    def index(out, headers = 'public')
      names = header_names(headers)
      tree, macros = parse(names)
      write_index(out, names, names.to_h { [it, entries_of(it, tree, macros).sort_by(&:offset)] })
    end
  end
end
