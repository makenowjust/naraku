# frozen_string_literal: true

require 'digest'

module Unicode
  # The data of the Unicode normalization forms (UAX #15) of a version of the
  # UCD: the canonical combining classes and the decomposition mappings of
  # `UnicodeData.txt`, the composition exclusions (`CompositionExclusions.txt`
  # and Full_Composition_Exclusion of `DerivedNormalizationProps.txt`), and the
  # quick check properties (NFD_QC, NFC_QC, NFKD_QC, NFKC_QC of
  # `DerivedNormalizationProps.txt`). The Hangul syllables are decomposed and
  # composed by the formulas of the Unicode Standard (3.12), not by data.
  #
  # The values derived from the data are checked against the properties that
  # the UCD gives (the quick check values and Full_Composition_Exclusion), so
  # that a change of the data that breaks an assumption of the tables stops
  # the generator.
  class Normalization
    HANGUL_S_BASE = 0xAC00
    HANGUL_L_BASE = 0x1100
    HANGUL_V_BASE = 0x1161
    HANGUL_T_BASE = 0x11A7
    HANGUL_L_COUNT = 19
    HANGUL_V_COUNT = 21
    HANGUL_T_COUNT = 28
    HANGUL_N_COUNT = HANGUL_V_COUNT * HANGUL_T_COUNT
    HANGUL_S_COUNT = HANGUL_L_COUNT * HANGUL_N_COUNT
    HANGUL_SYLLABLES = HANGUL_S_BASE...(HANGUL_S_BASE + HANGUL_S_COUNT)
    HANGUL_L = HANGUL_L_BASE...(HANGUL_L_BASE + HANGUL_L_COUNT)
    HANGUL_V = HANGUL_V_BASE...(HANGUL_V_BASE + HANGUL_V_COUNT)
    # The trailing consonants (without HANGUL_T_BASE itself, which is no consonant).
    HANGUL_T = (HANGUL_T_BASE + 1)...(HANGUL_T_BASE + HANGUL_T_COUNT)

    # The forms: whether each composes, and whether each uses the compatibility decompositions.
    FORMS = {
      nfc: { compose: true, compat: false },
      nfd: { compose: false, compat: false },
      nfkc: { compose: true, compat: true },
      nfkd: { compose: false, compat: true },
    }.freeze

    # The files of the UCD read (relative to `data/unicode/VERSION/ucd`).
    FILES = %w[UnicodeData.txt CompositionExclusions.txt DerivedNormalizationProps.txt].freeze

    # The data of `version`, made once per process and shared by its users
    # (none of them changes it).
    def self.shared(version)
      @shared ||= {}
      @shared[version] ||= new(version)
    end

    attr_reader :version, :ccc, :canonical_mappings, :compat_mappings, :compositions, :quick_checks,
                :full_composition_exclusion

    def initialize(version)
      @version = version
      @ccc = Hash.new(0)
      @canonical_mappings = {}
      @compat_mappings = {}
      load_unicode_data
      @exclusions = load_composition_exclusions
      @quick_checks, @full_composition_exclusion = load_derived_normalization_props
      @compositions = build_compositions
      @canonical_full = {}
      @compat_full = {}
      verify
    end

    def path(file) = File.join(__dir__, '..', '..', '..', 'data', 'unicode', @version, 'ucd', file)

    # The SHA-256 of each file read, for the record of the generated files.
    def digests = FILES.to_h { [it, Digest::SHA256.file(path(it)).hexdigest] }

    def hangul_syllable?(code) = HANGUL_SYLLABLES.cover?(code)

    # Whether `code` is a Hangul syllable without a trailing consonant (LV).
    def hangul_lv?(code) = hangul_syllable?(code) && ((code - HANGUL_S_BASE) % HANGUL_T_COUNT).zero?

    # The full canonical decomposition of `code` (itself when it has none).
    def canonical(code)
      @canonical_full[code] ||=
        if hangul_syllable?(code)
          hangul_decomposition(code)
        elsif (mapping = @canonical_mappings[code])
          mapping.flat_map { canonical(it) }
        else
          [code]
        end
    end

    # The full compatibility decomposition of `code` (itself when it has none).
    def compat(code)
      @compat_full[code] ||=
        if hangul_syllable?(code)
          hangul_decomposition(code)
        elsif (mapping = @canonical_mappings[code] || @compat_mappings[code])
          mapping.flat_map { compat(it) }
        else
          [code]
        end
    end

    def decomposition(code, compat:) = compat ? compat(code) : canonical(code)

    # The codes that have a decomposition mapping in UnicodeData.txt (not the Hangul syllables).
    def decomposable_codes = (@canonical_mappings.keys + @compat_mappings.keys).sort

    # The primary composite of the pair `first`, `second`, or nil.
    def compose(first, second)
      if HANGUL_L.cover?(first) && HANGUL_V.cover?(second)
        return HANGUL_S_BASE + ((((first - HANGUL_L_BASE) * HANGUL_V_COUNT) + second - HANGUL_V_BASE) * HANGUL_T_COUNT)
      end
      return first + second - HANGUL_T_BASE if hangul_lv?(first) && HANGUL_T.cover?(second)

      @compositions.dig(first, second)
    end

    # The quick check value (`:yes`, `:no` or `:maybe`) of `code` for `form`.
    def quick_check(form, code) = @quick_checks.fetch(form).fetch(code, :yes)

    # Normalizes the codes `codes` to `form` (the reference algorithm of the
    # Unicode Standard, 3.11: the full decomposition, the canonical ordering
    # and, for NFC and NFKC, the canonical composition).
    def normalize(codes, form)
      compat, compose = FORMS.fetch(form).values_at(:compat, :compose)
      decomposed = reorder(codes.flat_map { decomposition(it, compat:) })
      compose ? canonical_compose(decomposed) : decomposed
    end

    # The characters that the normalization of a text of the characters
    # `chars` may give besides those characters themselves: their
    # decompositions (canonical and compatibility), and the primary composites
    # of characters that the text or the decompositions can have.
    def reachable_characters(chars)
      chars = chars.to_set
      products = Set.new
      chars.each do |u|
        products.merge(canonical(u)) if hangul_syllable?(u) || @canonical_mappings.key?(u)
        products.merge(compat(u)) if hangul_syllable?(u) || @canonical_mappings.key?(u) || @compat_mappings.key?(u)
      end
      available = chars | products
      composites = @compositions.flat_map do |_, seconds|
        seconds.values.select { |composite| canonical(composite).all? { available.include?(it) } }
      end
      products.merge(composites)
      # The Hangul syllables composed of conjoining jamo of the text.
      if chars.any? { HANGUL_V.cover?(it) } && chars.any? { HANGUL_L.cover?(it) }
        HANGUL_SYLLABLES.each { |s| products << s if canonical(s).all? { available.include?(it) } }
      end
      products
    end

    private

    def hangul_decomposition(code)
      index = code - HANGUL_S_BASE
      l = HANGUL_L_BASE + (index / HANGUL_N_COUNT)
      v = HANGUL_V_BASE + ((index % HANGUL_N_COUNT) / HANGUL_T_COUNT)
      t = HANGUL_T_BASE + (index % HANGUL_T_COUNT)
      t == HANGUL_T_BASE ? [l, v] : [l, v, t]
    end

    def load_unicode_data
      File.foreach(path('UnicodeData.txt')) do |line|
        fields = line.chomp.split(';', -1)
        code = fields[0].to_i(16)
        @ccc[code] = fields[3].to_i unless fields[3] == '0'
        next if fields[5].empty?

        tag, *rest = fields[5].split
        if tag.start_with?('<')
          @compat_mappings[code] = rest.map { it.to_i(16) }
        else
          @canonical_mappings[code] = [tag, *rest].map { it.to_i(16) }
        end
      end
    end

    def load_composition_exclusions
      File.foreach(path('CompositionExclusions.txt')).filter_map do |line|
        body = line.sub(/#.*/, '').strip
        body.to_i(16) unless body.empty?
      end.to_set
    end

    def each_range(file)
      File.foreach(path(file)) do |line|
        body = line.sub(/#.*/, '').strip
        next if body.empty?

        range, *values = body.split(';').map(&:strip)
        first, last = range.split('..').map { it.to_i(16) }
        yield first..(last || first), *values
      end
    end

    def load_derived_normalization_props
      quick_checks = FORMS.keys.to_h { [it, {}] }
      fce = Set.new
      each_range('DerivedNormalizationProps.txt') do |range, prop, value|
        case prop
        when 'NFD_QC', 'NFC_QC', 'NFKD_QC', 'NFKC_QC'
          form = prop.delete_suffix('_QC').downcase.to_sym
          v = { 'N' => :no, 'M' => :maybe }.fetch(value)
          range.each { quick_checks[form][it] = v }
        when 'Full_Composition_Exclusion'
          range.each { fce << it }
        end
      end
      [quick_checks, fce]
    end

    # The primary composites: the canonical decompositions of two characters
    # without Full_Composition_Exclusion, as first => {second => composite}.
    def build_compositions
      compositions = Hash.new { |h, k| h[k] = {} }
      @canonical_mappings.each do |code, mapping|
        next if mapping.size != 2 || @full_composition_exclusion.include?(code)

        compositions[mapping[0]][mapping[1]] = code
      end
      compositions.default_proc = nil
      compositions
    end

    # The canonical ordering: a stable sort of each run of non-starters by their combining classes.
    def reorder(codes)
      result = []
      run = []
      codes.each do |u|
        if @ccc[u].zero?
          result.concat(run.sort_by.with_index { |c, i| [@ccc[c], i] })
          run = []
          result << u
        else
          run << u
        end
      end
      result.concat(run.sort_by.with_index { |c, i| [@ccc[c], i] })
    end

    def canonical_compose(codes)
      result = []
      starter = nil
      last_ccc = nil
      codes.each do |u|
        cc = @ccc[u]
        if starter
          blocked = result.size > starter + 1 && (last_ccc.zero? || last_ccc >= cc)
          composite = blocked ? nil : compose(result[starter], u)
          if composite
            result[starter] = composite
            next
          end
        end
        starter = result.size if cc.zero?
        last_ccc = cc
        result << u
      end
      result
    end

    # The checks of the assumptions of the tables against the properties of the UCD.
    def verify
      # Full_Composition_Exclusion: the exclusions of CompositionExclusions.txt,
      # the singletons, and the decompositions of a non-starter or to a non-starter.
      derived = @exclusions.dup
      @canonical_mappings.each do |code, mapping|
        derived << code if mapping.size == 1 || @ccc[code] != 0 || @ccc[mapping[0]] != 0
      end
      raise 'Full_Composition_Exclusion differs from the one derived from the data' unless derived == @full_composition_exclusion

      seconds = @compositions.values.flat_map(&:keys).to_set + HANGUL_V.to_a + HANGUL_T.to_a
      # The other codes have no decomposition, do not combine, and are Yes in every form.
      codes = (decomposable_codes + HANGUL_SYLLABLES.to_a + seconds.to_a + @quick_checks.values.flat_map(&:keys)).uniq
      codes.each do |code|
        canonical_decomposes = hangul_syllable?(code) || @canonical_mappings.key?(code)
        compat_decomposes = canonical_decomposes || @compat_mappings.key?(code)
        expected = {
          nfd: canonical_decomposes ? :no : :yes,
          nfkd: compat_decomposes ? :no : :yes,
          nfc: nfc_quick_check(code, seconds),
          nfkc: nfkc_quick_check(code, compat_decomposes, seconds),
        }
        expected.each do |form, value|
          next if quick_check(form, code) == value

          raise format('%s_QC of U+%04X is %s in the UCD, %s by the data', form.upcase, code, quick_check(form, code), value)
        end
      end

      # A starter whose quick check is Yes has a boundary before it: its
      # decomposition starts with a starter that does not combine with a
      # character before it.
      FORMS.each do |form, options|
        (decomposable_codes + HANGUL_SYLLABLES.to_a).each do |code|
          next unless @ccc[code].zero? && quick_check(form, code) == :yes

          first = decomposition(code, compat: options[:compat]).first
          next if @ccc[first].zero? && !(options[:compose] && seconds.include?(first))

          raise format('U+%04X has no boundary before it in %s', code, form.upcase)
        end
      end
    end

    def nfc_quick_check(code, seconds)
      return :no if @full_composition_exclusion.include?(code)

      # A character whose decomposition starts with one that combines with a character before it.
      seconds.include?(canonical(code).first) ? :maybe : :yes
    end

    def nfkc_quick_check(code, compat_decomposes, seconds)
      return :no if @full_composition_exclusion.include?(code)
      return :no if @compat_mappings.key?(code)
      # A character whose canonical decomposition has a character with a compatibility decomposition.
      return :no if compat_decomposes && compat(code) != canonical(code)

      seconds.include?(compat(code).first) ? :maybe : :yes
    end
  end
end
