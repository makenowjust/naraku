# frozen_string_literal: true

# Generates the documentation of the API in Markdown from the headers
# (include/naraku_*.h), as the compiler reads them: the declarations are taken
# from the syntax tree that clang dumps (`-Xclang -ast-dump=json`), with the
# documentation comments (`/** ... */`) that clang attaches to them, and the
# macros from the definitions that the preprocessor keeps (`-E -dM`) with the
# comments before them in the header.
#
# Usage:
#   ruby tools/gen_api_doc.rb [--internal] HEADER > docs/api/HEADER.md
#   ruby tools/gen_api_doc.rb [--internal] --index > docs/api/README.md
#
# HEADER is the name of a header of include/ (e.g. naraku_scheme.h). The public
# headers are the headers of include/ but the internal ones (`*_internal.h`);
# `--internal` takes the internal ones too. The index lists the headers and
# the public declarations without a documentation comment. CLANG is the
# command of clang (`clang` by default).

require 'json'
require 'open3'

INCLUDE_DIR = File.expand_path('../include', __dir__)
CLANG = ENV.fetch('CLANG', 'clang')

# A declaration of a header: `kind` (:macro, :function, :type, :variable),
# its name, the declaration as C, its documentation (nil without one), the
# documentation of its fields or enumerators (`fields`, as `[name, text]`), and
# its offset in the header.
Entry = Struct.new(:kind, :name, :code, :doc, :fields, :offset, keyword_init: true)

def headers(internal)
  Dir[File.join(INCLUDE_DIR, 'naraku_*.h')].map { File.basename(it) }.sort
                                           .reject { !internal && it.include?('_internal') }
end

# The translation unit that includes the headers.
def unit(names) = names.map { "#include <#{it}>\n" }.join

def clang(args, input)
  out, err, status = Open3.capture3(CLANG, '-x', 'c', '-std=c99', "-I#{INCLUDE_DIR}", *args, '-', stdin_data: input)
  abort "clang failed: #{err}" unless status.success?
  out
end

# The text of a documentation comment `/** ... */` (or `///` lines) without
# its marks and the leading `*` of its lines.
def comment_text(raw)
  lines = raw.sub(%r{\A/\*\*}, '').sub(%r{\*/\z}, '').lines.map(&:rstrip)
  lines = lines.map { it.sub(%r{\A\s*///\s?}, '').sub(/\A\s*\*( |\z)/, '').sub(/\A\s+\z/, '') }
  lines.shift while lines.first&.strip&.empty?
  lines.pop while lines.last&.strip&.empty?
  lines[0] = lines[0].lstrip unless lines.empty?
  lines.join("\n")
end

# The documentation comment around `offset` of `source` (an offset in the
# comment, as clang gives it).
def comment_at(source, offset)
  start = source.rindex('/**', offset) || source.rindex('///', offset)
  return nil unless start

  finish = source.index('*/', start)
  return nil unless finish

  comment_text(source[start...(finish + 2)])
end

# The location of a node in the file it is expanded in.
def location(node)
  loc = node['loc'] || {}
  loc = loc['expansionLoc'] || loc
  [loc['file'], loc['offset'], node.dig('range', 'begin', 'expansionLoc', 'file') || node.dig('range', 'begin', 'file')]
end

def comment_of(node, source)
  full = (node['inner'] || []).find { it['kind'] == 'FullComment' }
  return nil unless full

  offset = full.dig('loc', 'offset') || full.dig('range', 'begin', 'offset')
  offset && comment_at(source, offset)
end

# `type` with the name of what it declares (e.g. `const uint8_t *p`,
# `uint64_t words[4]`, `void (*f)(int)`).
def declarator(type, name)
  return type.sub('(*)', "(*#{name})") if type.include?('(*)')
  return "#{Regexp.last_match(1)} #{name}#{Regexp.last_match(2)}" if type =~ /\A(.*?)\s*(\[.*\])\z/
  return "#{type}#{name}" if type.end_with?('*')

  "#{type} #{name}"
end

# The return type of a function type `R (A, B)`.
def return_type(type)
  depth = 0
  (type.size - 1).downto(0) do |i|
    depth += 1 if type[i] == ')'
    depth -= 1 if type[i] == '('
    return type[0...i].rstrip if depth.zero?
  end
  type
end

def function_code(node)
  params = (node['inner'] || []).select { it['kind'] == 'ParmVarDecl' }
  args = params.map { declarator(it.dig('type', 'qualType'), it['name'].to_s).rstrip }
  args << '...' if node['variadic']
  args = ['void'] if args.empty?
  prefix = []
  prefix << 'static' if node['storageClass'] == 'static'
  prefix << 'inline' if node['inline']
  ret = return_type(node.dig('type', 'qualType'))
  head = ret.end_with?('*') ? "#{ret}#{node['name']}" : "#{ret} #{node['name']}"
  "#{[*prefix, head].join(' ')}(#{args.join(', ')});"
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

# The body of a struct, union or enum, and the documentation of its members.
# The enumerators have their values (the ones not written are the previous
# value plus one).
def tag_body(node, source)
  members = []
  next_value = 0
  lines = (node['inner'] || []).filter_map do |member|
    case member['kind']
    when 'FieldDecl'
      doc = comment_of(member, source)
      members << [member['name'], doc] if doc
      "  #{declarator(member.dig('type', 'qualType'), member['name'].to_s)};"
    when 'EnumConstantDecl'
      doc = comment_of(member, source)
      members << [member['name'], doc] if doc
      value = constant_value(member) || next_value
      next_value = value + 1
      "  #{member['name']} = #{value},"
    end
  end
  ["{\n#{lines.join("\n")}\n}", members]
end

# The entries of the header `name` (in the order of the header).
def entries_of(name, tree, macros)
  path = File.join(INCLUDE_DIR, name)
  source = File.read(path)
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
        body, members = tag_body(node, source)
        keyword = node['kind'] == 'EnumDecl' ? 'enum' : node['tagUsed']
        next unless node['completeDefinition'] || node['inner']

        entries << Entry.new(kind: :type, name: "#{keyword} #{node['name']}", code: "#{keyword} #{node['name']} #{body};",
                             doc: comment_of(node, source), fields: members, offset:)
      else
        pending_tag = node
      end
    when 'TypedefDecl'
      owned = node['inner']&.find { it['kind'] == 'ElaboratedType' }&.dig('ownedTagDecl', 'id')
      if pending_tag && owned == pending_tag['id']
        body, members = tag_body(pending_tag, source)
        keyword = pending_tag['kind'] == 'EnumDecl' ? 'enum' : pending_tag['tagUsed']
        code = "typedef #{keyword} #{body} #{node['name']};"
        doc = comment_of(node, source) || comment_of(pending_tag, source)
        entries << Entry.new(kind: :type, name: node['name'], code:, doc:, fields: members, offset:)
      else
        type = node.dig('type', 'qualType')
        entries << Entry.new(kind: :type, name: node['name'], code: "typedef #{declarator(type, node['name'])};",
                             doc: comment_of(node, source), fields: [], offset:)
      end
      pending_tag = nil
    when 'FunctionDecl'
      entries << Entry.new(kind: :function, name: node['name'], code: function_code(node),
                           doc: comment_of(node, source), fields: [], offset:)
    when 'VarDecl'
      storage = node['storageClass'] ? "#{node['storageClass']} " : ''
      entries << Entry.new(kind: :variable, name: node['name'],
                           code: "#{storage}#{declarator(node.dig('type', 'qualType'), node['name'])};",
                           doc: comment_of(node, source), fields: [], offset:)
    end
  end
  entries + macro_entries(source, macros)
end

# The macros defined in the header `source` (but its include guard), with
# their definitions as the preprocessor keeps them.
def macro_entries(source, macros)
  guard = source[/^#ifndef\s+(\w+)\s*\n#define\s+\1\b/, 1]
  seen = {}
  source.to_enum(:scan, /^[ \t]*#[ \t]*define[ \t]+(\w+)/).filter_map do
    name = Regexp.last_match(1)
    offset = Regexp.last_match.begin(0)
    next if name == guard || seen[name] || !macros.key?(name)

    seen[name] = true
    before = source[0...offset].rstrip
    doc = before.end_with?('*/') && (start = before.rindex('/**')) && !before[start..].include?("*/\n") ? comment_text(before[start..]) : nil
    Entry.new(kind: :macro, name:, code: macros[name], doc:, fields: [], offset:)
  end
end

def parse(names)
  tree = JSON.parse(clang(['-Xclang', '-ast-dump=json', '-fsyntax-only'], unit(names)))
  macros = clang(['-E', '-dM'], unit(names)).lines.to_h do |line|
    name = line[/\A#define (\w+)/, 1]
    [name, line.chomp]
  end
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

def generated_line = '<!-- This file is generated by `tools/gen_api_doc.rb`. DO NOT EDIT! -->'

def gen_header_page(name, entries)
  puts generated_line
  puts
  puts "# #{name}"
  puts
  if (doc = header_doc(name))
    puts doc
    puts
  end
  undocumented = []
  groups(entries).each do |item|
    if item.is_a?(Array)
      title = "#{prefix_of(item.map(&:name))}*"
      undocumented << "`#{title}` (#{item.size} #{item.first.kind}s)"
      puts "## `#{title}`"
      puts
      puts "#{item.size} #{item.first.kind}s without a description."
      puts
      puts '```c'
      item.each { puts it.code }
      puts '```'
    else
      undocumented << "`#{item.name}`" unless item.doc
      puts "## `#{item.name}`"
      puts
      puts '```c'
      puts item.code
      puts '```'
      puts
      puts item.doc || '(No description.)'
      unless item.fields.empty?
        puts
        item.fields.each { |member, text| puts "- `#{member}`: #{text.gsub("\n", "\n  ")}" }
      end
    end
    puts
  end
  return if undocumented.empty?

  puts '## Declarations without a description'
  puts
  undocumented.each { puts "- #{it}" }
  puts
end

def gen_index(names, entries_by_header)
  puts generated_line
  puts
  puts '# The API of Naraku'
  puts
  puts 'The documentation of the headers of `include/`, made from the declarations'
  puts 'as the compiler reads them and their documentation comments'
  puts '(`rake naraku:doc`, `tools/gen_api_doc.rb`).'
  puts
  puts '| Header | Declarations | Without a description |'
  puts '|---|--:|--:|'
  names.each do |name|
    entries = entries_by_header.fetch(name)
    puts "| [#{name}](#{name.sub(/\.h\z/, '.md')}) | #{entries.size} | #{entries.count { it.doc.nil? }} |"
  end
  puts
  puts '## Declarations without a description'
  puts
  names.each do |name|
    items = groups(entries_by_header.fetch(name)).filter_map do |item|
      if item.is_a?(Array)
        "`#{prefix_of(item.map(&:name))}*` (#{item.size} #{item.first.kind}s)"
      elsif item.doc.nil?
        "`#{item.name}`"
      end
    end
    next if items.empty?

    puts "- [#{name}](#{name.sub(/\.h\z/, '.md')}): #{items.join(', ')}"
  end
  puts
end

args = ARGV.dup
internal = args.delete('--internal')
index = args.delete('--index')
names = headers(internal)
tree, macros = parse(names)
if index
  gen_index(names, names.to_h { [it, entries_of(it, tree, macros).sort_by(&:offset)] })
else
  name = args.first
  abort 'usage: gen_api_doc.rb [--internal] HEADER|--index' unless name && names.include?(name)

  gen_header_page(name, entries_of(name, tree, macros).sort_by(&:offset))
end
