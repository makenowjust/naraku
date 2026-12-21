# frozen_string_literal: true

require 'json'
require 'open3'

require_relative '../generated_files'

module Generators
  # The documentation of the C API from the headers, as the compiler reads them.
  # Nothing is written as clang prints it, so that the output does not depend on
  # the version of clang.
  module ApiDoc
    NOTICE = GeneratedFiles.notice(__FILE__)
    INCLUDE_DIR = File.join(GeneratedFiles::ROOT, 'include')
    CLANG = ENV.fetch('CLANG', 'clang')

    CONVENTIONS = <<~MARKDOWN
      The descriptions are the documentation comments (`/** ... */`) of the
      headers. In a comment:

      - `@defgroup ID TITLE`, in a comment of a top-level header of its own,
        not before a declaration, declares a group; the lines after it are the
        introduction of the group. A group is a page, in the order of the
        top-level headers and in a header in the order of their comments.
        `@defgroup ID.SUB TITLE` declares a section of the page of `ID`.
      - `@group ID` (or `ID.SUB`) puts the declaration of the comment in the
        group. In the `@file` comment of a header, it puts there the
        declarations of the header that are not put in another group, and so
        does `@addtogroup ID @{` for the declarations up to `@}`, each in a
        comment of its own.
      - A type has the functions of its group that take a pointer to it first
        or that make one, and the enumerations that only it uses and the
        macros and the constants named after it. `@memberof TYPE` puts the
        declaration of the comment with `TYPE` of the same page.
      - A name of the API in backticks becomes a link to its declaration.
      - `@kikyo ...` is for the bindings of the Ruby extension, and is not
        written.

      A declaration that is not in a group, a group that is not declared, and
      `@memberof` of a type of another page are errors. A declaration is shown
      with the top-level headers that declare it, in the order of the headers
      as the top-level headers include them.
    MARKDOWN

    module_function

    # `fields` are `[name, value, text]`; `headers` are the top-level headers
    # that declare it.
    # `params` and `returns` are the types of a function as clang writes them.
    Entry = Struct.new(:kind, :name, :code, :doc, :fields, :offset, :file, :group, :headers, :params, :returns, :memberof,
                       keyword_init: true)

    # `subgroups` are the groups `ID.SUB` of the group `ID`; `entries` of a
    # group are also those of its subgroups.
    Group = Data.define(:id, :title, :intro, :header, :entries, :subgroups)

    def include_dir = @include_dir || INCLUDE_DIR

    def read_headers_of(dir)
      @include_dir = dir
      @sources = @parsed = @groups = @targets = @pages = @regions = @typedef_names = @type_names = @users_of = nil
    end

    def top_level_headers = Dir[File.join(include_dir, '*.h')].map { File.basename(it) }.sort

    def internal_headers
      Dir[File.join(include_dir, 'naraku/internal/**/*.h')].map { it.delete_prefix("#{include_dir}/") }.sort
    end

    def public_headers
      [*top_level_headers, *Dir[File.join(include_dir, 'naraku/*.h')].map { it.delete_prefix("#{include_dir}/") }.sort]
    end

    def unit(names) = names.map { "#include <#{it}>\n" }.join

    def clang(args, input)
      out, err, status = Open3.capture3(CLANG, '-x', 'c', '-std=c99', "-I#{include_dir}", *args, '-', stdin_data: input)
      raise "clang failed: #{err}" unless status.success?

      [out, err]
    end

    # ---- Comments

    TAG = /\A\s*@(group|defgroup|memberof|kikyo|file)\b\s*(.*)\z/

    def comment_lines(raw)
      lines = raw.sub(%r{\A/\*\*<?}, '').sub(%r{\*/\z}, '').lines.map(&:rstrip)
      lines.map { it.sub(%r{\A\s*///\s?}, '').sub(/\A\s*\*( |\z)/, '').sub(/\A\s+\z/, '') }
    end

    def text_of(lines)
      lines = lines.dup
      lines.shift while lines.first&.strip&.empty?
      lines.pop while lines.last&.strip&.empty?
      lines[0] = lines[0].lstrip unless lines.empty?
      text = lines.join("\n").force_encoding(Encoding::UTF_8)
      text.empty? ? nil : text
    end

    # Returns `[text, group, memberof]`; the text is `nil` without a
    # description.
    def parse_comment(raw)
      # clang gives the declaration after it a comment of `@addtogroup` or `@}`.
      return [nil, nil, nil] if raw.match?(%r{\A/\*\*\s*(?:@addtogroup\b|@\}\s*\*/\z)})

      group = memberof = nil
      lines = comment_lines(raw).reject do |line|
        tag, value = TAG.match(line)&.captures
        next false unless tag
        raise "a @#{tag} before a declaration: #{raw}" if tag == 'defgroup'

        group = value.strip if tag == 'group'
        memberof = value.strip if tag == 'memberof'
        true
      end
      [text_of(lines), group, memberof]
    end

    # `offset` is in the comment, as clang gives it.
    def comment_range_at(source, offset)
      start = source.rindex('/**', offset) || source.rindex('///', offset)
      return nil unless start

      finish = source.index('*/', start)
      return nil unless finish

      start...(finish + 2)
    end

    def location(node)
      loc = node['loc'] || {}
      loc = loc['expansionLoc'] || loc
      [loc['file'], loc['offset']]
    end

    def comment_offset(node)
      full = (node['inner'] || []).find { it['kind'] == 'FullComment' }
      full && (full.dig('loc', 'offset') || full.dig('range', 'begin', 'offset'))
    end

    def raw_comment_of(node, source)
      offset = comment_offset(node)
      range = offset && comment_range_at(source, offset)
      range && source[range]
    end

    # The one just before the enumerator, or the one after it on its line. clang
    # also gives an enumerator the comment of an enumerator before it, as only
    # `,` is between them.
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
      own ? parse_comment(source[range]).first : nil
    end

    def offset_of(loc) = (loc['expansionLoc'] || loc)['offset']

    def token_end_of(loc)
      loc = loc['expansionLoc'] || loc
      loc['offset'] + loc['tokLen']
    end

    def code_text(source, from, to)
      text = source[from...to].gsub(%r{/\*.*?\*/}m, '').gsub(%r{//[^\n]*}, '')
      text.lines.map(&:rstrip).reject(&:empty?).join("\n").force_encoding(Encoding::UTF_8)
    end

    def declaration_text(node, source)
      from = offset_of(node.dig('range', 'begin'))
      body = (node['inner'] || []).find { it['kind'] == 'CompoundStmt' }
      to = body ? offset_of(body.dig('range', 'begin')) : token_end_of(node.dig('range', 'end'))
      "#{code_text(source, from, to)};"
    end

    def within?(inner, outer)
      offset_of(outer.dig('range', 'begin')) <= offset_of(inner.dig('range', 'begin')) &&
        token_end_of(inner.dig('range', 'end')) <= token_end_of(outer.dig('range', 'end'))
    end

    # `nil` when the enumerator has no value written.
    def constant_value(node)
      return Integer(node['value']) if node['kind'] == 'ConstantExpr'

      (node['inner'] || []).each do |child|
        value = constant_value(child)
        return value if value
      end
      nil
    end

    def tag_fields(node, source)
      next_value = 0
      (node['inner'] || []).filter_map do |member|
        case member['kind']
        when 'FieldDecl'
          raw = raw_comment_of(member, source)
          doc = raw && parse_comment(raw).first
          [member['name'], nil, doc] if doc
        when 'EnumConstantDecl'
          value = constant_value(member) || next_value
          next_value = value + 1
          [member['name'], value, enumerator_comment(member, source)]
        end
      end
    end

    def path_of(name) = File.join(include_dir, name)

    # The offsets of clang are of bytes.
    def source_of(name)
      @sources ||= {}
      @sources[name] ||= File.binread(path_of(name))
    end

    def entry(kind:, name:, code:, raw:, fields:, offset:, file:, params: nil, returns: nil)
      doc, group, memberof = raw ? parse_comment(raw) : [nil, nil, nil]
      Entry.new(kind:, name:, code:, doc:, fields:, offset:, file:, group:, headers: [], params:, returns:, memberof:)
    end

    # The entries of `files` (relative to include/) in a translation unit.
    def entries_of(files, tree, macros)
      by_path = files.to_h { [path_of(it), it] }
      entries = []
      current = nil
      pending_tag = nil
      tree['inner'].each do |node|
        path, offset = location(node)
        current = path if path
        file = current && by_path[File.expand_path(current)]
        next unless file
        next if node['isImplicit'] || node['name'].to_s.start_with?('__')

        source = source_of(file)
        case node['kind']
        when 'RecordDecl', 'EnumDecl'
          if node['name']
            next unless node['completeDefinition'] || node['inner']

            keyword = node['kind'] == 'EnumDecl' ? 'enum' : node['tagUsed']
            entries << entry(kind: :type, name: "#{keyword} #{node['name']}", code: declaration_text(node, source),
                             raw: raw_comment_of(node, source), fields: tag_fields(node, source), offset:, file:)
          else
            pending_tag = node
          end
        when 'TypedefDecl'
          # The struct, union or enum without a name that the typedef defines (in its range).
          tag = pending_tag if pending_tag && within?(pending_tag, node)
          raw = raw_comment_of(node, source) || (tag && raw_comment_of(tag, source))
          entries << entry(kind: :type, name: node['name'], code: declaration_text(node, source), raw:,
                           fields: tag ? tag_fields(tag, source) : [], offset:, file:)
          pending_tag = nil
        when 'FunctionDecl'
          params = (node['inner'] || []).select { it['kind'] == 'ParmVarDecl' }.map { it.dig('type', 'qualType') }
          entries << entry(kind: :function, name: node['name'], code: declaration_text(node, source),
                           raw: raw_comment_of(node, source), fields: [], offset:, file:, params:,
                           returns: node.dig('type', 'qualType')[/\A[^(]*/].strip)
        when 'VarDecl'
          entries << entry(kind: :variable, name: node['name'], code: declaration_text(node, source),
                           raw: raw_comment_of(node, source), fields: [], offset:, file:)
        end
      end
      entries + files.flat_map { macro_entries(it, macros) }
    end

    def macro_text(source, offset)
      finish = offset
      finish = source.index("\n", finish) + 1 while source[finish..].start_with?(/[^\n]*\\\n/)
      line_end = source.index("\n", finish) || source.size
      code_text(source, offset, line_end)
    end

    def words(text) = text.gsub("\\\n", ' ').split

    # Of a macro defined in several branches of `#if`, the definition that the
    # preprocessor keeps.
    def macro_entries(file, macros)
      source = source_of(file)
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
        raw = start && !before[start..].include?("*/\n") ? before[start..] : nil
        entry(kind: :macro, name:, code: macro_text(source, offset), raw:, fields: [], offset:, file:)
      end
    end

    # Returns `[tree, macros, files]`: `files` are the headers of include/ in the
    # order that the unit includes them.
    def parse(names)
      @parsed ||= {}
      @parsed[names] ||= begin
        tree = JSON.parse(clang(['-Xclang', '-ast-dump=json', '-fsyntax-only'], unit(names)).first)
        out, err = clang(['-E', '-dM', '-H'], unit(names))
        macros = out.lines.to_h { [it[/\A#define (\w+)/, 1], words(it)] }
        files = err.lines.filter_map { it[/\A\.+ (.*)$/, 1] }.map { File.expand_path(it) }
                                                             .select { it.start_with?("#{include_dir}/") }.map { it.delete_prefix("#{include_dir}/") }.uniq
        [tree, macros, files]
      end
    end

    # The comment of `@file` of a header: `[text, group]`.
    def file_comment(name)
      raw = source_of(name).dup.force_encoding(Encoding::UTF_8)[%r{/\*\*(?:(?!\*/).)*?@file(?:(?!\*/).)*\*/}m]
      raw ? parse_comment(raw).first(2) : [nil, nil]
    end

    def header_doc(name) = file_comment(name).first

    # The parts of a header in a group, between `/** @addtogroup ID @{ */` and
    # `/** @} */`: `[range, id]`.
    def regions(name)
      @regions ||= {}
      @regions[name] ||= begin
        source = source_of(name).dup.force_encoding(Encoding::UTF_8)
        found = []
        open = nil
        source.to_enum(:scan, %r{/\*\*(?:(?!\*/).)*?(?:@addtogroup|@\})(?:(?!\*/).)*\*/}m).each do
          match = Regexp.last_match
          unless source[match.end(0)..].match?(/\A[ \t]*\n[ \t]*(\n|\z)/)
            raise "include/#{name}: the comment of #{match[0]} is followed by a declaration (leave an empty line)"
          end

          if (id = match[0][/@addtogroup\s+(\S+)/, 1])
            raise "include/#{name}: @addtogroup #{id} in another one" if open
            raise "include/#{name}: @addtogroup #{id} without @{" unless match[0].include?('@{')

            open = [match.end(0), id]
          else
            raise "include/#{name}: @} without @addtogroup" unless open

            found << [open.first...match.begin(0), open.last]
            open = nil
          end
        end
        raise "include/#{name}: @addtogroup #{open.last} without @}" if open

        found
      end
    end

    def region_group(entry) = regions(entry.file).find { |range, _| range.cover?(entry.offset) }&.last

    def declared_groups(header)
      source = source_of(header).dup.force_encoding(Encoding::UTF_8)
      source.to_enum(:scan, %r{/\*\*(?:(?!\*/).)*?@defgroup(?:(?!\*/).)*\*/}m).map do
        match = Regexp.last_match
        unless source[match.end(0)..].match?(/\A[ \t]*\n[ \t]*(\n|\z)/)
          raise "include/#{header}: the comment of a @defgroup is followed by a declaration (leave an empty line)"
        end

        lines = comment_lines(match[0])
        lines.shift while lines.first&.strip&.empty?
        id, title = lines.shift.to_s[/\A\s*@defgroup\s+(.*)\z/, 1].to_s.split(/\s+/, 2)
        raise "include/#{header}: a @defgroup without an id or a title: #{match[0]}" unless id && title
        raise "include/#{header}: the group `#{id}` is of more than two levels" if id.count('.') > 1

        Group.new(id:, title: title.strip, intro: text_of(lines), header:, entries: [], subgroups: [])
      end
    end

    # The ids of the groups of the pages that the top-level headers declare,
    # read without the compiler.
    def group_ids = top_level_headers.flat_map { declared_groups(it) }.map(&:id).reject { it.include?('.') }

    def groups
      @groups ||= build_groups
    end

    def build_groups
      all = top_level_headers.flat_map { declared_groups(it) }
      duplicate = all.map(&:id).tally.find { |_, count| count > 1 }
      raise "the group `#{duplicate.first}` is declared twice" if duplicate

      by_id = all.to_h { [it.id, it] }
      groups, subgroups = all.partition { !it.id.include?('.') }
      subgroups.each do |sub|
        parent = by_id[sub.id[/\A[^.]*/]] || raise("the group `#{sub.id}` is in the group `#{sub.id[/\A[^.]*/]}`, which is not declared")
        parent.subgroups << sub
      end
      entries = {}
      order = []
      top_level_headers.each do |header|
        tree, macros, files = parse([header])
        order |= files
        public_files = files.reject { it.start_with?('naraku/internal/') }
        entries_of(public_files, tree, macros).each do |entry|
          (entries[[entry.file, entry.kind, entry.name]] ||= entry).headers << header
        end
      end
      unreached = public_headers - order
      raise "no top-level header includes #{unreached.join(', ')}" unless unreached.empty?

      entries.each_value do |entry|
        id = entry.group ||= region_group(entry) || file_comment(entry.file).last
        raise "include/#{entry.file}: `#{entry.name}` is in no group (write `@group ID` in its comment)" unless id

        group = by_id[id] || raise("include/#{entry.file}: `#{entry.name}` is in the group `#{id}`, which is not declared")
        group.entries << entry
        by_id.fetch(id[/\A[^.]*/]).entries << entry if id.include?('.')
      end
      all.each { |group| group.entries.sort_by! { [order.index(it.file), it.offset] } }
      groups
    end

    # Runs of at least RUN entries of a kind without documentation, of a file
    # and of the same top-level headers, whose names share a prefix longer than
    # `nk_`, are shown together.
    RUN = 5

    def prefix_of(names)
      first, last = names.minmax
      common = first.each_char.zip(last.each_char).take_while { |a, b| a == b }.map(&:first).join
      common[/\A.*_/] || common
    end

    # Of the C API, also of a file and of the same top-level headers.
    def together?(first, entry)
      first.kind == entry.kind && (!first.respond_to?(:headers) || (first.file == entry.file && first.headers == entry.headers))
    end

    def runs(entries)
      result = []
      entries.each do |entry|
        last = result.last
        if last.is_a?(Array) && entry.doc.nil? && together?(last.first, entry) && prefix_of([*last.map(&:name), entry.name]).size > 3
          last << entry
        elsif entry.doc.nil?
          result << [entry]
        else
          result << entry
        end
      end
      result.flat_map { |run| run.is_a?(Array) && run.size < RUN ? run.map { [it] } : [run] }
            .map { it.is_a?(Array) && it.size == 1 ? it.first : it }
    end

    def anchor(name) = name.downcase.gsub(/[^a-z0-9_ -]/, '').tr(' ', '-')

    def title_of(item) = item.is_a?(Array) ? "#{prefix_of(item.map(&:name))}*" : item.name

    def page_of(id) = "#{id}.md"

    # ---- Writing

    def generated_line = "<!-- #{NOTICE} -->"

    def kinds(item) = "#{item.size} #{item.first.kind}s"

    def headers_line(item)
      entry = item.is_a?(Array) ? item.first : item
      includes = entry.headers.map { "`#include <#{it}>`" }
      "Use #{[includes[..-2].join(', '), includes.last].reject(&:empty?).join(' or ')}; declared in `#{entry.file}`."
    end

    def write_code(out, entries)
      out.puts '```c'
      out.puts entries.map(&:code).join("\n")
      out.puts '```'
      out.puts
    end

    def write_item(out, from, heading, except: [], headers: true)
      level, title, anchor, item, = heading
      out.puts "#{'#' * level} #{title}"
      out.puts
      if item.is_a?(Array)
        out.puts "#{kinds(item)}."
        out.puts
        write_code(out, item)
      else
        write_code(out, [item])
        line = types_line(from, [item], [*except, type_key(item.name)])
        if line
          out.puts line
          out.puts
        end
        write_entry_text(out, from, item, anchor)
        out.puts
      end
      return unless headers

      out.puts headers_line(item)
      out.puts
    end

    def find_group(id) = groups.find { it.id == id } || raise(ArgumentError, "not a group of the C API: #{id}")

    def group_page(out, id)
      page = page_layout(id)
      from = page_of(id)
      out.puts generated_line
      out.puts
      out.puts "# #{page.group.title}"
      out.puts
      if page.group.intro
        out.puts linked(page.group.intro) { destination(from, it) }
        out.puts
      end
      page.headings.each do |heading|
        _, title, _, item, section = heading
        if item.nil?
          sub = page.group.subgroups.find { it.title == title }
          out.puts "## #{title}"
          out.puts
          if sub&.intro
            out.puts linked(sub.intro) { destination(from, it) }
            out.puts
          end
        elsif item.is_a?(TypeSection)
          write_section(out, from, heading, item)
        else
          own = section ? [section.key, *section.declarations.map(&:name)] : []
          write_item(out, from, heading, except: own)
        end
      end
    end

    def header_page(out, name)
      raise ArgumentError, "not an internal header: #{name}" unless internal_headers.include?(name)

      tree, macros, = parse([*public_headers, *internal_headers])
      entries = entries_of([name], tree, macros).sort_by(&:offset)
      out.puts generated_line
      out.puts
      out.puts "# #{name}"
      out.puts
      if (doc = header_doc(name))
        out.puts doc
        out.puts
      end
      from = "#{name.delete_suffix('.h')}.md"
      seen = Hash.new(0)
      runs(entries).each do |item|
        title = "`#{title_of(item)}`"
        slug = anchor(title)
        write_item(out, from, [2, title, seen[slug].zero? ? slug : "#{slug}-#{seen[slug]}", item, nil], headers: false)
        seen[slug] += 1
      end
    end

    def write_threads(out)
      out.puts '## Threads'
      out.puts
      out.puts 'Naraku assumes a single thread: it uses no atomic operations and no locks.'
      out.puts 'An object of Naraku, such as a pattern, a program or an encoding cache, is used'
      out.puts 'by one thread at a time, so a caller that matches in several threads at once'
      out.puts 'gives each thread its own objects. A program that `nk_program_complete` has'
      out.puts 'made stateless is the exception: the matchings of several threads may use it'
      out.puts 'at once. A matching may run inside another one, from its interrupt check.'
      out.puts
    end

    def index(out, headers = 'public')
      raise ArgumentError, "unknown headers: #{headers}" unless %w[public internal].include?(headers)

      out.puts generated_line
      out.puts
      out.puts '# The C API of Naraku'
      out.puts
      out.puts 'The documentation of the headers of `include/` by groups, made from the'
      out.puts 'declarations as the compiler reads them and their documentation comments'
      out.puts "(`rake doc`, `#{GeneratedFiles.source_path(__FILE__)}`). The top-level headers are"
      out.puts "#{top_level_headers.map { "`#{it}`" }.join(', ')}."
      out.puts
      write_threads(out)
      out.puts '## Groups'
      out.puts
      out.puts '| Group | Sections | Top-level headers | Declarations |'
      out.puts '|---|---|---|--:|'
      groups.each do |group|
        from = group.entries.flat_map(&:headers).uniq.sort_by { top_level_headers.index(it) }.map { "`#{it}`" }.join(', ')
        headings = page_layout(group.id).headings.select { it[3].nil? }
        sections = headings.map { "[#{it[1]}](#{page_of(group.id)}##{it[2]})" }.join(', ')
        out.puts "| [#{group.title}](#{page_of(group.id)}) | #{sections} | #{from} | #{group.entries.size} |"
      end
      out.puts
      if headers == 'internal'
        out.puts '## Internal headers'
        out.puts
        internal_headers.each { out.puts "- [#{it}](#{it.delete_suffix('.h')}.md)" }
        out.puts
      end
      out.puts '## Writing the descriptions'
      out.puts
      out.puts CONVENTIONS
    end
  end
end

require_relative 'api_doc/layout'
