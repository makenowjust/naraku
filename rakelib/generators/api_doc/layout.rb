# frozen_string_literal: true

module Generators
  module ApiDoc
    module_function

    TypeSection = Struct.new(:key, :declarations, :helpers, :functions, keyword_init: true)

    # The parts of a page: the one of the group itself (`group` nil) and those
    # of its subgroups, each with its items (TypeSection, an entry or a run).
    Part = Struct.new(:group, :items, keyword_init: true)

    # The headings of a page: `[level, title, anchor, item, section]`.
    Page = Struct.new(:group, :parts, :headings, keyword_init: true)

    POINTER = /\A(?:const\s+)?((?:(?:struct|union|enum)\s+)?\w+)\s*((?:\*\s*(?:const\s*)?)*)\z/

    # `[type, pointers]` of a type as clang writes it, through the typedefs;
    # `nil` for another type.
    def base_type(text)
      match = POINTER.match(text.to_s.strip.sub(/\bconst\s*\z/, '').strip) or return nil
      resolve_type(match[1], match[2].count('*'))
    end

    # The type that the typedefs of the API give each `struct NAME`, and the
    # types that other typedefs name: `{name => [type, pointers]}`.
    def typedef_names
      @typedef_names ||= groups.flat_map(&:entries).each_with_object({}) do |entry, names|
        next unless entry.kind == :type

        if (match = entry.code.match(/\Atypedef\s+(struct|union|enum)\s+(\w+)\s*(?:\{.*\})?\s*(\w+);\z/m))
          names["#{match[1]} #{match[2]}"] ||= [match[3], 0]
        elsif (match = entry.code.match(/\Atypedef\s+(?:const\s+)?(\w+)\s*(\**)\s*(\w+);\z/))
          names[match[3]] ||= [match[1], match[2].size]
        end
      end
    end

    def type_key(name) = resolve_type(name, 0).first

    def resolve_type(name, pointers)
      seen = []
      while (to = typedef_names[name]) && !seen.include?(name) && type_names.include?(to.first)
        seen << name
        name, more = to
        pointers += more
      end
      [name, pointers]
    end

    def type_names = @type_names ||= groups.flat_map(&:entries).select { it.kind == :type }.to_set(&:name)

    # A struct or a union, of which a function may be a method.
    def record?(entry) = entry.kind == :type && entry.code.match?(/\A(?:typedef\s+)?(?:struct|union)\b/)

    def stem_of(key) = "#{key.sub(/\A(?:struct|union|enum) /, '').delete_suffix('_t')}_"

    def enum?(entry) = entry.kind == :type && entry.code.match?(/\A(?:typedef\s+)?enum\b/)

    def words_of(code) = code.scan(/\b(?:(?:struct|union|enum)\s+)?[A-Za-z_]\w*\b/)

    def used_types(entry) = words_of(entry.code).map { type_key(it) }.uniq

    def users_of(name)
      @users_of ||= groups.flat_map(&:entries).each_with_object(Hash.new { |h, k| h[k] = [] }) do |entry, users|
        used_types(entry).each { users[it] << entry }
      end
      @users_of[name]
    end

    def same_group?(entry, other) = entry.group == other.group

    def page_layout(id)
      @pages ||= {}
      @pages[id] ||= build_page(find_group(id))
    end

    def build_page(group)
      entries = group.entries
      by_key = entries.select { it.kind == :type }.group_by { type_key(it.name) }
      definitions = by_key.transform_values { |list| list.find { it.code.include?('{') } || list.find { it.name == type_key(it.name) } || list.first }
      owner = {}
      definitions.each do |key, definition|
        next unless enum?(definition) && by_key[key].size == 1

        users = users_of(key) - by_key[key]
        users = users.reject { it.kind == :type && type_key(it.name) == key }
        user = users.first
        next unless users.size == 1 && user.kind == :type && same_group?(user, definition) && definitions.key?(type_key(user.name))

        owner[definition] = type_key(user.name)
      end
      sections = definitions.reject { |_, definition| owner.key?(definition) }
      entries.each do |entry|
        next if owner.key?(entry)

        key = owner_of(entry, sections, definitions, group)
        owner[entry] = key if key
      end
      by_owner = owner.group_by(&:last).transform_values { it.map(&:first) }
      built = sections.to_h do |key, definition|
        members = by_owner.fetch(key, [])
        own = by_key[key] - members - [definition]
        [definition, TypeSection.new(key:, declarations: [definition, *own].sort_by { entries.index(it) },
                                     helpers: members.reject { it.kind == :function }.sort_by { entries.index(it) },
                                     functions: members.select { it.kind == :function }.sort_by { entries.index(it) })]
      end
      placed = built.values.flat_map { [*it.declarations, *it.helpers, *it.functions] }
      parts = [nil, *group.subgroups].map do |sub|
        id = sub ? sub.id : group.id
        flow = entries.select { it.group == id }
        items = []
        flow.each do |entry|
          if built.key?(entry)
            items << built[entry]
          elsif !placed.include?(entry)
            items << entry
          end
        end
        Part.new(group: sub, items: items.slice_when { |a, b| a.is_a?(TypeSection) || b.is_a?(TypeSection) }
                                         .flat_map { it.first.is_a?(TypeSection) ? it : runs(it) })
      end
      page = Page.new(group:, parts:, headings: [])
      number_headings(page)
      page
    end

    def owner_of(entry, sections, definitions, group)
      if entry.memberof
        key = type_key(entry.memberof)
        unless sections.key?(key)
          where = definitions.key?(key) ? 'a type that goes with another' : "not a type of the group `#{group.id}`"
          raise "include/#{entry.file}: `#{entry.name}` is @memberof `#{entry.memberof}`, #{where}"
        end
        return key
      end
      return nil if entry.kind == :type

      candidates = sections.select { |_, definition| same_group?(entry, definition) }
      prefixed = ->(keys) { keys.select { entry.name.downcase.start_with?(stem_of(it).downcase) }.max_by(&:size) }
      if entry.kind == :function
        params = entry.params.map { base_type(it) }
        receiver = params.first&.then { |name, pointers| name if pointers == 1 }
        returned = base_type(entry.returns)&.then { |name, pointers| name if pointers == 1 && !entry.returns.start_with?('const') }
        outputs = params.compact.select { it.last == 2 }.map(&:first)
        keys = [receiver, returned, *outputs].compact.uniq.select { candidates.key?(it) && record?(candidates[it]) }
        return keys.first if keys.size <= 1

        prefixed.call(keys) || keys.first
      else
        prefixed.call(candidates.keys)
      end
    end

    def title_of_section(section) = section.key

    def number_headings(page)
      page.parts.each do |part|
        page.headings << [2, part.group.title, nil, nil, nil] if part.group
        level = part.group ? 3 : 2
        part.items.each do |item|
          if item.is_a?(TypeSection)
            page.headings << [level, "`#{item.key}`", nil, item, item]
            [*runs(item.helpers), *item.functions].each { page.headings << [level + 1, "`#{title_of(it)}`", nil, it, item] }
          else
            page.headings << [level, "`#{title_of(item)}`", nil, item, nil]
          end
        end
      end
      seen = Hash.new(0)
      page.headings.each do |heading|
        slug = anchor(heading[1])
        heading[2] = seen[slug].zero? ? slug : "#{slug}-#{seen[slug]}"
        seen[slug] += 1
      end
    end

    def entries_of_item(item)
      case item
      when TypeSection then item.declarations
      when Array then item
      else [item]
      end
    end

    # The places of the names of the public API: `{name => [page, anchor, entry]}`
    # (`page` relative to the directory of the pages). An enumerator is at its type.
    def targets
      @targets ||= groups.each_with_object({}) do |group, index|
        page_layout(group.id).headings.each do |_, _, anchor, item, _|
          next unless item

          entries_of_item(item).each do |entry|
            place = [page_of(group.id), anchor, entry]
            index[entry.name] ||= place
            index[type_key(entry.name)] ||= place if entry.kind == :type
            entry.fields.each { |member, value, _| index[member] ||= place if value }
          end
        end
      end
    end

    # The names in backticks of `text`, out of the blocks of code, linked to
    # the destinations that the block gives (`nil` for none).
    def linked(text)
      text.split(/(^```.*?^```$)/m).each_slice(2).map do |prose, code|
        linked_prose = prose.gsub(/(?<!\[)`([^`\n]+)`/) do
          name = Regexp.last_match(1)
          destination = yield(name)
          destination ? "[`#{name}`](#{destination})" : "`#{name}`"
        end
        "#{linked_prose}#{code}"
      end.join
    end

    # The destination of `name` from the page `from`, but not the item itself.
    def destination(from, name, except = nil)
      page, anchor, = targets[name]
      return nil if page.nil? || (page == from && anchor == except)

      page == from ? "##{anchor}" : "#{Pathname(page).relative_path_from(Pathname(from).dirname)}##{anchor}"
    end

    def link(from, name) = (destination = destination(from, name)) ? "[`#{name}`](#{destination})" : "`#{name}`"

    def used_by(section)
      group = section.declarations.first.group
      own = section.functions
      groups.flat_map(&:entries).select do |entry|
        entry.kind == :function && !own.include?(entry) && entry.group != group &&
          entry.params.any? { base_type(it)&.then { |name, _| type_key(name) == section.key } }
      end
    end

    def types_line(from, entries, except)
      names = entries.flat_map { used_types(it) }.uniq - except
      names = names.select { targets[it] && targets[it].last.kind == :type }
      names.empty? ? nil : "Types: #{names.map { link(from, it) }.join(', ')}."
    end

    def write_entry_text(out, from, entry, anchor)
      out.puts entry.doc ? linked(entry.doc) { destination(from, it, anchor) } : '(No description.)'
      return if entry.fields.empty?

      out.puts
      entry.fields.each do |member, value, text|
        head = value.nil? ? "`#{member}`" : "`#{member}` = #{value}"
        text &&= linked(text) { destination(from, it, anchor) }
        out.puts text ? "- #{head}: #{text.gsub("\n", "\n  ")}" : "- #{head}"
      end
    end

    def write_section(out, from, heading, section)
      level, title, anchor, = heading
      out.puts "#{'#' * level} #{title}"
      out.puts
      unless section.functions.empty?
        out.puts "Functions: #{section.functions.map { link(from, it.name) }.join(', ')}."
        out.puts
      end
      write_code(out, section.declarations)
      own = [section.key, *section.declarations.map(&:name), *section.helpers.select { it.kind == :type }.map { type_key(it.name) }]
      line = types_line(from, section.declarations, own)
      if line
        out.puts line
        out.puts
      end
      section.declarations.select(&:doc).then { it.empty? ? [section.declarations.first] : it }.each do |entry|
        write_entry_text(out, from, entry, anchor)
        out.puts
      end
      users = used_by(section)
      unless users.empty?
        out.puts "Used by: #{users.map { link(from, it.name) }.join(', ')}."
        out.puts
      end
      out.puts headers_line(section.declarations.first)
      out.puts
    end
  end
end
