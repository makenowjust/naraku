# frozen_string_literal: true

require_relative 'range_set'

module Unicode
  module UCD
    extend self

    def load_name(version)
      names = {}
      load_file_cp(version, 'extracted/DerivedName.txt') do |range, name|
        range.each do |cp|
          unless name.include?('*')
            names[name] = cp
            next
          end

          cp_hex = if cp <= 0xFFFF
                     cp.to_s(16).upcase.rjust(4, '0')
                   else
                     cp.to_s(16).upcase.rjust(6, '0')
                   end

          names[name.sub('*', cp_hex)] = cp
        end
      end

      names
    end

    # Keyed by the short names of the values.
    def load_gc(version)
      gc = {}
      load_file_cp(version, 'extracted/DerivedGeneralCategory.txt') do |range, category|
        gc[category] ||= RangeSet.new
        gc[category] << range
      end

      gc['LC'] = gc['Lu'] | gc['Ll'] | gc['Lt']
      gc['L'] = gc['Lu'] | gc['Ll'] | gc['Lt'] | gc['Lm'] | gc['Lo']
      gc['M'] = gc['Mn'] | gc['Mc'] | gc['Me']
      gc['N'] = gc['Nd'] | gc['Nl'] | gc['No']
      gc['P'] = gc['Pc'] | gc['Pd'] | gc['Ps'] | gc['Pe'] | gc['Pi'] | gc['Pf'] | gc['Po']
      gc['S'] = gc['Sm'] | gc['Sc'] | gc['Sk'] | gc['So']
      gc['Z'] = gc['Zs'] | gc['Zl'] | gc['Zp']
      gc['C'] = gc['Cc'] | gc['Cf'] | gc['Cs'] | gc['Co'] | gc['Cn']

      gc
    end

    # Keyed by the long names of the values.
    def load_sc(version)
      sc = {}
      load_file_cp(version, 'Scripts.txt') do |range, script|
        sc[script] ||= RangeSet.new
        sc[script] << range
      end

      sc['Unknown'] = ~sc.values.reduce(RangeSet.new, :|)

      sc
    end

    # Keyed by the long names of the `Script` values. The code points not in
    # ScriptExtensions.txt have their `Script` value.
    def load_scx(version, sc, sc_aliases)
      scx = {}
      sc.each_key { |script| scx[script] = sc[script].dup }

      common = scx['Common']
      inherited = scx['Inherited']

      load_file_cp(version, 'ScriptExtensions.txt') do |range, scripts|
        scripts.split.each do |script|
          script = sc_aliases[script] || script
          scx[script] << range
        end

        # The Script_Extensions value replaces `Common` and `Inherited` (UAX #24).
        range.each do |cp|
          common.delete(cp)
          inherited.delete(cp)
        end
      end

      scx
    end

    def load_blocks(version)
      blocks = {}
      load_file_cp(version, 'Blocks.txt') do |range, block|
        blocks[block] ||= RangeSet.new
        blocks[block] << range
      end

      blocks['No_Block'] = ~blocks.values.reduce(RangeSet.new, :|)

      blocks
    end

    def load_ages(version)
      ages = {}
      prev_age = nil
      load_file_cp(version, 'DerivedAge.txt') do |range, age|
        if prev_age != age
          # An age includes the code points of the older ages.
          ages[age] = prev_age ? ages[prev_age].dup : RangeSet.new
          prev_age = age
        end

        ages[age] << range
      end

      ages['Unassigned'] = ~ages.values.reduce(RangeSet.new, :|)

      ages
    end

    def load_props(version)
      props = {}
      load_file_cp(version, 'PropList.txt') do |range, prop|
        props[prop] ||= RangeSet.new
        props[prop] << range
      end

      props
    end

    # Returns the binary properties and the values of `Indic_Conjunct_Break`.
    def load_core_props(version)
      props = {}
      in_cb = {}
      load_file_cp(version, 'DerivedCoreProperties.txt') do |range, prop, value|
        if prop == 'InCB'
          in_cb[value] ||= RangeSet.new
          in_cb[value] << range
        else
          props[prop] ||= RangeSet.new
          props[prop] << range
        end
      end

      in_cb['None'] = ~in_cb.values.reduce(RangeSet.new, :|)

      [props, in_cb]
    end

    def load_emoji_props(version)
      props = {}
      load_file_cp(version, 'emoji/emoji-data.txt') do |range, prop|
        props[prop] ||= RangeSet.new
        props[prop] << range
      end

      props
    end

    # Keyed by the values as decimal strings.
    def load_ccc(version)
      ccc = {}
      load_file_cp(version, 'extracted/DerivedCombiningClass.txt') do |range, ccc_value|
        ccc[ccc_value] ||= RangeSet.new
        ccc[ccc_value] << range
      end

      ccc['0'] ||= RangeSet.new
      ccc['0'] = ccc['0'] | ~ccc.except('0').values.reduce(RangeSet.new, :|)

      ccc
    end

    def load_grapheme_cluster_breaks(version)
      gcb = {}
      load_file_cp(version, 'auxiliary/GraphemeBreakProperty.txt') do |range, prop|
        gcb[prop] ||= RangeSet.new
        gcb[prop] << range
      end

      gcb['Other'] = ~gcb.values.reduce(RangeSet.new, :|)

      gcb
    end

    def load_numeric_values(version)
      numeric_values = {}
      load_file_cp(version, 'extracted/DerivedNumericValues.txt') do |range, _, _, value|
        value = Rational(value)
        numeric_values[value] ||= RangeSet.new
        numeric_values[value] << range
      end

      numeric_values
    end

    # Maps each alias to the long name.
    def load_prop_aliases(version)
      prop_aliases = {}
      load_file(version, :ucd, 'PropertyAliases.txt') do |short_name, long_name, *other_names|
        [short_name, *other_names].each { |alias_name| prop_aliases[alias_name] = long_name }
      end

      prop_aliases
    end

    # Maps the short name of each property to a map of each alias of its values
    # to the long name.
    def load_prop_value_aliases(version)
      prop_value_aliases = {}

      load_file(version, :ucd, 'PropertyValueAliases.txt') do |prop, short_name, long_name, *other_names|
        value_aliases = prop_value_aliases[prop] ||= {}
        [short_name, *other_names].each do |alias_name|
          value_aliases[alias_name] = long_name
        end
      end

      prop_value_aliases
    end

    # Without SpecialCasing.txt.
    def load_simple_case_map(version)
      simple = {}
      load_file(version, :ucd, 'UnicodeData.txt') do |code, *line|
        next if code.start_with?('<')

        upper, lower, title = line[11..13].map { |v| v.empty? ? nil : v.to_i(16) }
        simple[code.to_i(16)] = { upper:, lower:, title: } if upper || lower || title
      end
      simple
    end

    # Each mapping is an array of code points, also the simple folding `:fold`.
    def load_case_map(version)
      case_map = {}

      load_file(version, :ucd, 'UnicodeData.txt') do |code, *line|
        next if code.start_with?('<')

        code = code.to_i(16)
        upper, lower, title = line[11..13].map { |v| v.empty? ? nil : v.to_i(16) }

        if upper || lower || title
          case_map[code] = {}
          case_map[code][:upper] = upper ? [upper] : [code]
          case_map[code][:lower] = lower ? [lower] : [code]
          case_map[code][:title] = title ? [title] : [code]
          case_map[code][:fold] = [code]
          case_map[code][:fold_full] = [code]
        end
      end

      load_file(version, :ucd, 'SpecialCasing.txt') do |code, lower, title, upper, conditions|
        next unless conditions.empty?

        code = code.to_i(16)
        lower = lower.split.map { |v| v.to_i(16) }
        title = title.split.map { |v| v.to_i(16) }
        upper = upper.split.map { |v| v.to_i(16) }

        case_map[code] ||= {}
        case_map[code][:lower] = lower == [code] ? [code] : lower
        case_map[code][:title] = title == [code] ? [code] : title
        case_map[code][:upper] = upper == [code] ? [code] : upper
        case_map[code][:fold] = [code]
        case_map[code][:fold_full] = [code]
      end

      load_file(version, :ucd, 'CaseFolding.txt') do |code, type, fold|
        # The Turkic foldings are handled by hand.
        next if type == 'T'

        code = code.to_i(16)
        fold = fold.split.map { |v| v.to_i(16) }

        case type
        when 'C'
          case_map[code][:fold] = fold.dup
          case_map[code][:fold_full] = fold
        when 'S'
          case_map[code][:fold] = fold
        when 'F'
          case_map[code][:fold_full] = fold
        end
      end

      case_map
    end

    def load_emoji_seqs(version)
      emoji_seqs = {}

      load_file(version, :emoji, 'emoji-sequences.txt') do |code, prop|
        emoji_seqs[prop] ||= {
          rs: RangeSet.new,
          seqs: [],
        }

        match = code.match(/\A(?<begin>[0-9a-fA-F]+)(?:\.\.(?<end>[0-9a-fA-F]+))?\z/)
        if match
          begin_cp = match[:begin].to_i(16)
          end_cp = match[:end]&.to_i(16) || begin_cp
          emoji_seqs[prop][:rs] << (begin_cp..end_cp)
          next
        end

        emoji_seqs[prop][:seqs] << code.split.map { |v| v.to_i(16) }
      end

      load_file(version, :emoji, 'emoji-zwj-sequences.txt') do |code, prop|
        emoji_seqs[prop] ||= {
          rs: RangeSet.new,
          seqs: [],
        }

        emoji_seqs[prop][:seqs] << code.split.map { |v| v.to_i(16) }
      end

      keys = emoji_seqs.keys
      emoji_seqs['RGI_Emoji'] = {
        rs: keys.map { emoji_seqs[it][:rs] }.reduce(RangeSet.new, :|),
        seqs: keys.flat_map { emoji_seqs[it][:seqs] },
      }

      emoji_seqs
    end

    private

    def path_for(version, type, file)
      File.join(File.dirname(__FILE__), '../../..', 'data/unicode', version, type.to_s, file)
    end

    def load_file(version, type, file)
      data_path = path_for(version, type, file)

      File.read(data_path).each_line(chomp: true) do |line|
        next if line.start_with?('#') || line.strip.empty?

        line = line.gsub(/#.*\z/, '').split(';', -1).map(&:strip)
        yield(*line)
      end

      nil
    end

    def load_file_cp(version, file)
      load_file(version, 'ucd', file) do |range_str, *values|
        match = range_str.match(/\A(?<begin>[0-9a-fA-F]+)(?:\.\.(?<end>[0-9a-fA-F]+))?\z/)

        raise "Invalid range format in #{file}: #{range_str}" unless match

        begin_cp = match[:begin].to_i(16)
        end_cp = match[:end]&.to_i(16) || begin_cp

        yield (begin_cp..end_cp), *values
      end
    end
  end
end
