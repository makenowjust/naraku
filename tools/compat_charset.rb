# frozen_string_literal: true

# Reads the source of truth of a compat charset (D-7):
#
# - `tools/compat/NAME.extracted.txt`: the table extracted from Ruby as it is
#   (`tools/extract_compat_charset.rb`).
# - `tools/compat/NAME.fixes.txt` (optional): the fixes, one per item of
#   `docs/ja/design/encoding-design/behavior-changes.md`.
#
# Used by `tools/gen_compat_charset.rb` (the build) and by the tests. It does
# not use Ruby's regular expressions or encodings.
module CompatCharset
  # A property: `ranges` is a sorted array of disjoint `[first, last]`.
  # `name` is the name `\p{...}` accepts (`nil` if the property is internal).
  Prop = Struct.new(:constant_name, :name, :named, :ranges, keyword_init: true)

  # A case folding: `code` folds to `to` (full case folding only if `full_only`).
  Fold = Struct.new(:code, :to, :full_only, keyword_init: true)

  # A fix: `op` (`:add` or `:remove`) `ranges` to the property.
  Fix = Struct.new(:id, :constant_name, :op, :ranges, keyword_init: true)

  Table = Struct.new(:ruby_version, :ruby_revision, :encoding, :props, :folds, keyword_init: true)

  # A case mapping of strings (`String#upcase` and so on): `op` maps `code` to
  # `to` with `option` (`none`, `ascii` or `turkic`). `op` is one of `upcase`,
  # `downcase`, `capitalize` (the first character), `swapcase` and `fold`.
  CaseMap = Struct.new(:op, :option, :code, :to, keyword_init: true)

  # The case mapping table, separate from the case folding of regular
  # expressions (in Ruby, they are different data).
  CaseMapTable = Struct.new(:ruby_version, :ruby_revision, :encoding, :maps, keyword_init: true)

  # A fix of the case mapping: `to` replaces the mapping (`[code]` removes it).
  CaseMapFix = Struct.new(:id, :op, :option, :code, :to, keyword_init: true)

  CASE_MAP_OPS = %w[upcase downcase capitalize swapcase fold].freeze
  CASE_MAP_OPTIONS = %w[none ascii turkic].freeze

  COMPAT_DIR = File.expand_path('compat', __dir__)

  module_function

  def extracted_path(name) = File.join(COMPAT_DIR, "#{name}.extracted.txt")

  def fixes_path(name) = File.join(COMPAT_DIR, "#{name}.fixes.txt")

  def case_map_extracted_path(name) = File.join(COMPAT_DIR, "#{name}.casemap.extracted.txt")

  def case_map_fixes_path(name) = File.join(COMPAT_DIR, "#{name}.casemap.fixes.txt")

  def load_case_map_extracted(path)
    table = CaseMapTable.new(maps: [])
    File.foreach(path, chomp: true) do |line|
      next if line.empty? || line.start_with?('#')

      keyword, *args = line.split
      case keyword
      when 'ruby'
        table.ruby_version, table.ruby_revision = args
      when 'encoding'
        table.encoding = args[0]
      when 'map'
        op, option, code, *to = args
        raise "#{path}: unknown line: #{line}" unless CASE_MAP_OPS.include?(op) && CASE_MAP_OPTIONS.include?(option)

        table.maps << CaseMap.new(op:, option:, code: code.hex, to: to.map(&:hex))
      else
        raise "#{path}: unknown line: #{line}"
      end
    end
    table
  end

  def load_case_map_fixes(path)
    return [] unless File.exist?(path)

    File.foreach(path, chomp: true).filter_map do |line|
      next if line.empty? || line.start_with?('#')

      keyword, id, kind, op, option, code, *to = line.split
      raise "#{path}: unknown line: #{line}" unless keyword == 'fix' && kind == 'map'

      CaseMapFix.new(id:, op:, option:, code: code.hex, to: to.map(&:hex))
    end
  end

  # Returns the case mapping table with the fixes applied.
  def apply_case_map(table, fixes)
    maps = table.maps.map(&:dup)
    fixes.each do |fix|
      maps.reject! { it.op == fix.op && it.option == fix.option && it.code == fix.code }
      maps << CaseMap.new(op: fix.op, option: fix.option, code: fix.code, to: fix.to) unless fix.to == [fix.code]
    end
    CaseMapTable.new(**table.to_h, maps:)
  end

  # Loads `NAME.casemap.extracted.txt` and `NAME.casemap.fixes.txt`, and
  # returns `[extracted, fixes, applied]`.
  def load_case_map(name)
    extracted = load_case_map_extracted(case_map_extracted_path(name))
    fixes = load_case_map_fixes(case_map_fixes_path(name))
    [extracted, fixes, apply_case_map(extracted, fixes)]
  end

  def parse_ranges(args) = normalize(args.map { |range| range.split('-').map(&:hex) })

  def load_extracted(path)
    table = Table.new(props: [], folds: [])
    File.foreach(path, chomp: true) do |line|
      next if line.empty? || line.start_with?('#')

      keyword, *args = line.split
      case keyword
      when 'ruby'
        table.ruby_version, table.ruby_revision = args
      when 'encoding'
        table.encoding = args[0]
      when 'prop', 'prop_internal'
        constant_name, name, *ranges = args
        named = keyword == 'prop'
        table.props << Prop.new(constant_name:, name:, named:, ranges: parse_ranges(ranges))
      when 'fold'
        code, to = args.map(&:hex)
        table.folds << Fold.new(code:, to: [to], full_only: false)
      when 'fold_full'
        code, *to = args.map(&:hex)
        table.folds << Fold.new(code:, to:, full_only: true)
      else
        raise "#{path}: unknown line: #{line}"
      end
    end
    table
  end

  def load_fixes(path)
    return [] unless File.exist?(path)

    File.foreach(path, chomp: true).filter_map do |line|
      next if line.empty? || line.start_with?('#')

      keyword, id, kind, constant_name, op, *ranges = line.split
      raise "#{path}: unknown line: #{line}" unless keyword == 'fix' && kind == 'prop' && %w[add remove].include?(op)

      Fix.new(id:, constant_name:, op: op.to_sym, ranges: parse_ranges(ranges))
    end
  end

  # Returns the table with the fixes applied.
  def apply(table, fixes)
    props = table.props.map(&:dup)
    fixes.each do |fix|
      prop = props.find { it.constant_name == fix.constant_name }
      raise "#{fix.id}: unknown property #{fix.constant_name}" unless prop

      prop.ranges = fix.op == :add ? union(prop.ranges, fix.ranges) : subtract(prop.ranges, fix.ranges)
    end
    Table.new(**table.to_h, props:)
  end

  # Loads `NAME.extracted.txt` and `NAME.fixes.txt`, and returns
  # `[extracted, fixes, applied]`.
  def load(name)
    extracted = load_extracted(extracted_path(name))
    fixes = load_fixes(fixes_path(name))
    [extracted, fixes, apply(extracted, fixes)]
  end

  # ==========================================================================
  # Ranges: sorted arrays of disjoint `[first, last]`
  # ==========================================================================

  def normalize(ranges)
    ranges.sort.each_with_object([]) do |(a, b), acc|
      if !acc.empty? && a <= acc[-1][1] + 1
        acc[-1][1] = [acc[-1][1], b].max
      else
        acc << [a, b]
      end
    end
  end

  def union(xs, ys) = normalize(xs + ys)

  def subtract(xs, ys)
    xs.flat_map do |a, b|
      ys.reduce([[a, b]]) do |pieces, (c, d)|
        pieces.flat_map do |p, q|
          next [[p, q]] if d < p || q < c

          [([p, c - 1] if p < c), ([d + 1, q] if d < q)].compact
        end
      end
    end
  end

  def intersect(xs, ys) = subtract(xs, subtract(xs, ys))

  def symmetric_difference(xs, ys) = union(subtract(xs, ys), subtract(ys, xs))
end
