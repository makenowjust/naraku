# frozen_string_literal: true

require 'bundler/setup'
require 'etc'
require 'fileutils'
require 'rake/file_utils'
require 'rbconfig'
require 'shellwords'

require_relative 'tools/download_mappings'
require_relative 'tools/generated_files'
require_relative 'tools/unicode/version'

# The version of Unicode and the older versions that the Unicode charset
# answers for (tools/unicode/version.rb).
UNICODE_VERSION = Unicode::VERSION
UNICODE_OLDER_VERSIONS = Unicode::OLDER_VERSIONS
UNICODE_RUBY_SOURCES = FileList['tools/unicode/*.rb'].to_a.freeze

# Compat charsets (the default charsets of the non-Unicode encodings,
# compatible with Onigmo): name => [C symbol, scheme]. They are made from the
# correct data (the UCD and `tools/compat/mappings`) and the quirks of Onigmo
# kept for compatibility (`tools/compat_rules.rb`).
COMPAT_CHARSETS = {
  'ascii' => %w[ink_charset_ascii NK_SCHEME_US_ASCII],
  'iso_8859_1' => %w[ink_charset_iso_8859_1_compat NK_SCHEME_SINGLE_BYTE],
  'shift_jis' => %w[ink_charset_shift_jis_compat NK_SCHEME_SHIFT_JIS],
  'euc_jp' => %w[ink_charset_euc_jp_compat NK_SCHEME_EUC_JP],
  'windows_31j' => %w[ink_charset_windows_31j_compat NK_SCHEME_SHIFT_JIS],
  # ---- Korean (EUC-KR, CP949): tools/compat/korean.rb
  'euc_kr' => %w[ink_charset_euc_kr_compat NK_SCHEME_EUC_KR],
  'cp949' => %w[ink_charset_cp949_compat NK_SCHEME_CP949],

  # ---- Simplified Chinese (GB2312, GB12345, GBK, GB18030): tools/compat/simplified_chinese.rb
  'gb2312' => %w[ink_charset_gb2312_compat NK_SCHEME_EUC_KR],
  'gb12345' => %w[ink_charset_gb12345_compat NK_SCHEME_EUC_KR],
  'gbk' => %w[ink_charset_gbk_compat NK_SCHEME_GBK],
  'gb18030' => %w[ink_charset_gb18030_compat NK_SCHEME_GB18030],

  # ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW): tools/compat/traditional_chinese.rb
  'big5' => %w[ink_charset_big5_compat NK_SCHEME_BIG5],
  'big5_hkscs' => %w[ink_charset_big5_hkscs_compat NK_SCHEME_BIG5_HKSCS],
  'big5_uao' => %w[ink_charset_big5_uao_compat NK_SCHEME_BIG5_UAO],
  'euc_tw' => %w[ink_charset_euc_tw_compat NK_SCHEME_EUC_TW],

  # ---- Special (MacJapanese, Emacs-Mule): tools/compat/special.rb
  'emacs_mule' => %w[ink_charset_emacs_mule_compat NK_SCHEME_EMACS_MULE],

  # ---- Single-byte (the remaining single-byte encodings): tools/compat/single_byte.rb

  'iso_8859_2' => %w[ink_charset_iso_8859_2_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_3' => %w[ink_charset_iso_8859_3_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_4' => %w[ink_charset_iso_8859_4_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_5' => %w[ink_charset_iso_8859_5_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_6' => %w[ink_charset_iso_8859_6_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_7' => %w[ink_charset_iso_8859_7_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_8' => %w[ink_charset_iso_8859_8_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_9' => %w[ink_charset_iso_8859_9_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_10' => %w[ink_charset_iso_8859_10_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_11' => %w[ink_charset_iso_8859_11_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_13' => %w[ink_charset_iso_8859_13_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_14' => %w[ink_charset_iso_8859_14_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_15' => %w[ink_charset_iso_8859_15_compat NK_SCHEME_SINGLE_BYTE],
  'iso_8859_16' => %w[ink_charset_iso_8859_16_compat NK_SCHEME_SINGLE_BYTE],
  'koi8_r' => %w[ink_charset_koi8_r_compat NK_SCHEME_SINGLE_BYTE],
  'koi8_u' => %w[ink_charset_koi8_u_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1250' => %w[ink_charset_windows_1250_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1251' => %w[ink_charset_windows_1251_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1252' => %w[ink_charset_windows_1252_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1253' => %w[ink_charset_windows_1253_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1254' => %w[ink_charset_windows_1254_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1255' => %w[ink_charset_windows_1255_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1256' => %w[ink_charset_windows_1256_compat NK_SCHEME_SINGLE_BYTE],
  'windows_1257' => %w[ink_charset_windows_1257_compat NK_SCHEME_SINGLE_BYTE],
  'windows_874' => %w[ink_charset_windows_874_compat NK_SCHEME_SINGLE_BYTE],
}.freeze

# Consistent charsets of non-Unicode encodings (used under `(*unicode_consistent)`):
# name => [C symbol, scheme]. They are the table from codes to Unicode of the
# correct data and the case folding restricted to the charset. The ones of the
# families are used only by the source of their family (static, without the
# prefix of the library).
CONSISTENT_CHARSETS = {
  'iso_8859_1' => %w[ink_charset_iso_8859_1_consistent NK_SCHEME_SINGLE_BYTE],
  'shift_jis' => %w[ink_charset_shift_jis_consistent NK_SCHEME_SHIFT_JIS],
  'euc_jp' => %w[ink_charset_euc_jp_consistent NK_SCHEME_EUC_JP],
  'windows_31j' => %w[ink_charset_windows_31j_consistent NK_SCHEME_SHIFT_JIS],
  'sjis_docomo' => %w[ink_charset_sjis_docomo_consistent NK_SCHEME_SHIFT_JIS],
  'sjis_kddi' => %w[ink_charset_sjis_kddi_consistent NK_SCHEME_SHIFT_JIS],
  'sjis_softbank' => %w[ink_charset_sjis_softbank_consistent NK_SCHEME_SHIFT_JIS],
  'utf8_docomo' => %w[ink_charset_utf8_docomo_consistent NK_SCHEME_UTF_8],
  'utf8_kddi' => %w[ink_charset_utf8_kddi_consistent NK_SCHEME_UTF_8],
  'utf8_softbank' => %w[ink_charset_utf8_softbank_consistent NK_SCHEME_UTF_8],
  'cp51932' => %w[ink_charset_cp51932_consistent NK_SCHEME_EUC_JP],
  'eucjp_ms' => %w[ink_charset_eucjp_ms_consistent NK_SCHEME_EUC_JP],
  'euc_jis_2004' => %w[ink_charset_euc_jis_2004_consistent NK_SCHEME_EUC_JP],
  'shift_jis_2004' => %w[ink_charset_shift_jis_2004_consistent NK_SCHEME_SHIFT_JIS],
  # ---- Korean (EUC-KR, CP949): tools/compat/korean.rb
  'euc_kr' => %w[charset_euc_kr_consistent NK_SCHEME_EUC_KR],
  'cp949' => %w[charset_cp949_consistent NK_SCHEME_CP949],

  # ---- Simplified Chinese (GB2312, GB12345, GBK, GB18030): tools/compat/simplified_chinese.rb
  'gb2312' => %w[charset_gb2312_consistent NK_SCHEME_EUC_KR],
  'gb12345' => %w[charset_gb12345_consistent NK_SCHEME_EUC_KR],
  'gbk' => %w[charset_gbk_consistent NK_SCHEME_GBK],
  'gb18030_2022' => %w[charset_gb18030_consistent NK_SCHEME_GB18030],

  # ---- Traditional Chinese (Big5, CP950, Big5-HKSCS, CP951, Big5-UAO, EUC-TW): tools/compat/traditional_chinese.rb
  'big5' => %w[charset_big5_consistent NK_SCHEME_BIG5],
  'cp950' => %w[charset_cp950_consistent NK_SCHEME_BIG5],
  'big5_hkscs' => %w[charset_big5_hkscs_consistent NK_SCHEME_BIG5_HKSCS],
  'cp951' => %w[charset_cp951_consistent NK_SCHEME_BIG5_HKSCS],
  'big5_uao' => %w[charset_big5_uao_consistent NK_SCHEME_BIG5_UAO],
  'euc_tw' => %w[charset_euc_tw_consistent NK_SCHEME_EUC_TW],

  # ---- Special (MacJapanese, Emacs-Mule): tools/compat/special.rb
  'mac_japanese' => %w[charset_mac_japanese_consistent NK_SCHEME_SHIFT_JIS],
  'emacs_mule' => %w[charset_emacs_mule_consistent NK_SCHEME_EMACS_MULE],
  'stateless_iso_2022_jp' => %w[charset_stateless_iso_2022_jp_consistent NK_SCHEME_EMACS_MULE],
  'stateless_iso_2022_jp_kddi' => %w[charset_stateless_iso_2022_jp_kddi_consistent NK_SCHEME_EMACS_MULE],

  # ---- Single-byte (the remaining single-byte encodings): tools/compat/single_byte.rb

  'iso_8859_2' => %w[charset_iso_8859_2_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_3' => %w[charset_iso_8859_3_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_4' => %w[charset_iso_8859_4_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_5' => %w[charset_iso_8859_5_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_6' => %w[charset_iso_8859_6_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_7' => %w[charset_iso_8859_7_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_8' => %w[charset_iso_8859_8_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_9' => %w[charset_iso_8859_9_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_10' => %w[charset_iso_8859_10_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_11' => %w[charset_iso_8859_11_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_13' => %w[charset_iso_8859_13_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_14' => %w[charset_iso_8859_14_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_15' => %w[charset_iso_8859_15_consistent NK_SCHEME_SINGLE_BYTE],
  'iso_8859_16' => %w[charset_iso_8859_16_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1250' => %w[charset_windows_1250_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1251' => %w[charset_windows_1251_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1252' => %w[charset_windows_1252_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1253' => %w[charset_windows_1253_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1254' => %w[charset_windows_1254_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1255' => %w[charset_windows_1255_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1256' => %w[charset_windows_1256_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1257' => %w[charset_windows_1257_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_1258' => %w[charset_windows_1258_consistent NK_SCHEME_SINGLE_BYTE],
  'windows_874' => %w[charset_windows_874_consistent NK_SCHEME_SINGLE_BYTE],
  'koi8_r' => %w[charset_koi8_r_consistent NK_SCHEME_SINGLE_BYTE],
  'koi8_u' => %w[charset_koi8_u_consistent NK_SCHEME_SINGLE_BYTE],
  'tis_620' => %w[charset_tis_620_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm437' => %w[charset_ibm437_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm720' => %w[charset_ibm720_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm737' => %w[charset_ibm737_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm775' => %w[charset_ibm775_consistent NK_SCHEME_SINGLE_BYTE],
  'cp850' => %w[charset_cp850_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm852' => %w[charset_ibm852_consistent NK_SCHEME_SINGLE_BYTE],
  'cp852' => %w[charset_cp852_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm855' => %w[charset_ibm855_consistent NK_SCHEME_SINGLE_BYTE],
  'cp855' => %w[charset_cp855_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm857' => %w[charset_ibm857_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm860' => %w[charset_ibm860_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm861' => %w[charset_ibm861_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm862' => %w[charset_ibm862_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm863' => %w[charset_ibm863_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm864' => %w[charset_ibm864_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm865' => %w[charset_ibm865_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm866' => %w[charset_ibm866_consistent NK_SCHEME_SINGLE_BYTE],
  'ibm869' => %w[charset_ibm869_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_cent_euro' => %w[charset_mac_cent_euro_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_croatian' => %w[charset_mac_croatian_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_cyrillic' => %w[charset_mac_cyrillic_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_greek' => %w[charset_mac_greek_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_iceland' => %w[charset_mac_iceland_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_roman' => %w[charset_mac_roman_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_romania' => %w[charset_mac_romania_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_thai' => %w[charset_mac_thai_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_turkish' => %w[charset_mac_turkish_consistent NK_SCHEME_SINGLE_BYTE],
  'mac_ukraine' => %w[charset_mac_ukraine_consistent NK_SCHEME_SINGLE_BYTE],
  'gb1988' => %w[charset_gb1988_consistent NK_SCHEME_SINGLE_BYTE],
}.freeze

# The consistent charsets compiled by src/encoding/charset/consistent.c; the
# others are compiled by the files of their families (src/encoding/family/*.c).
# Their generated headers are next to the files that include them.
CHARSET_SOURCE_CONSISTENT_CHARSETS = %w[
  iso_8859_1 shift_jis euc_jp windows_31j sjis_docomo sjis_kddi sjis_softbank utf8_docomo utf8_kddi utf8_softbank cp51932
  eucjp_ms euc_jis_2004 shift_jis_2004
].freeze

def consistent_charset_dir(name)
  CHARSET_SOURCE_CONSISTENT_CHARSETS.include?(name) ? 'src/encoding/charset/generated' : 'src/encoding/family/generated'
end

# The version of Ruby whose converters the mappings of the compat charsets are
# checked against (`tools/check_mappings.rb`). Run with that Ruby, e.g.
# `CONVERTER_RUBY="mise exec ruby@4.0.10 -- ruby" rake lint:mappings`.
CONVERTER_RUBY_VERSION = '4.0.10'

# The command to load the test files in `dir` (the tests run on the Ruby running
# rake).
def test_loader(dir) = "Dir.glob(#{"#{dir}/**/*_test.rb".inspect}).sort.each { require File.expand_path(it) }"

# The inputs of the generators besides their scripts: the libraries they
# require and the data they read (the UCD of each version, the mapping tables).
def ucd_files(*versions) = versions.flat_map { Dir["data/unicode/#{it}/**/*"] }.select { File.file?(it) }.sort

UNICODE_INPUTS = [*UNICODE_RUBY_SOURCES, *ucd_files(UNICODE_VERSION)].freeze
UNICODE_VERSIONS_INPUTS = [*UNICODE_RUBY_SOURCES, *ucd_files(UNICODE_VERSION, *UNICODE_OLDER_VERSIONS)].freeze
COMPAT_INPUTS = [
  'tools/compat_charset.rb', 'tools/compat_rules.rb', 'tools/constant_start.rb', 'tools/string_props_table.rb',
  *FileList['tools/compat/*.rb'],
  *FileList['tools/compat/mappings/**/*'].select { File.file?(it) },
  *DownloadedMappings::FILES.keys.map { DownloadedMappings.path(it) }, *UNICODE_INPUTS
].freeze

# The public headers (include/naraku.h, include/naraku_prism.h and the headers
# of include/naraku; the internal ones are in include/naraku/internal), and the
# inputs of their documentation (tools/gen_api_doc.rb reads the public headers
# as one translation unit).
API_DOC_INPUTS = [*FileList['include/*.h'].sort, *FileList['include/naraku/*.h'].sort].freeze
API_DOC_HEADERS = API_DOC_INPUTS.map { it.delete_prefix('include/') }.freeze

# The generated headers: target => the generator (`ruby SCRIPT ARGS... > target`),
# its inputs besides the script (`inputs`), and the group of the files
# generated in one process (`group`; by default the file alone). See
# tools/generated_files.rb.
GENERATED_HEADER_RULES = {
  'include/naraku/prop_names.h' => {
    script: 'tools/gen_prop_names.rb', args: ['--header', UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  'src/encoding/generated/name2prop.gen.h' => {
    script: 'tools/gen_prop_names.rb', args: [UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  'src/encoding/generated/char_names_unicode.gen.h' => {
    script: 'tools/gen_char_names.rb', args: [UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  'src/encoding/generated/string_props_unicode.gen.h' => {
    script: 'tools/gen_string_props.rb', args: [UNICODE_VERSION], inputs: ['tools/string_props_table.rb', *UNICODE_INPUTS]
  },
  'src/encoding/generated/grapheme_unicode.gen.h' => {
    script: 'tools/gen_grapheme.rb', args: [UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  'src/encoding/generated/normalization_unicode.gen.h' => {
    script: 'tools/gen_normalization.rb', args: [UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  # The conformance test of NormalizationTest.txt, as case files of the tests in C.
  'test/cases/normalization_test.txt' => {
    script: 'tools/gen_normalization_test.rb', args: [UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  'test/cases/normalization_test_unchanged.txt' => {
    script: 'tools/gen_normalization_test.rb', args: ['--unchanged', UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  # The names of the characters of the UCD, as a case file of the tests in C.
  'test/cases/char_names_ucd.txt' => {
    script: 'tools/gen_char_names_test.rb', args: [UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  # The expected boundaries of GraphemeBreakTest.txt, as a case file of the tests in C.
  'test/cases/grapheme_break_test.txt' => {
    script: 'tools/gen_grapheme_break_test.rb', args: [UNICODE_VERSION], inputs: UNICODE_INPUTS
  },
  'src/encoding/charset/generated/char_prop_range_unicode.gen.h' => {
    script: 'tools/gen_char_prop_range.rb', args: [UNICODE_VERSION, '--unicode'], inputs: UNICODE_INPUTS
  },
  'src/encoding/charset/generated/ctype_unicode.gen.h' => {
    script: 'tools/gen_char_prop_range.rb', args: [UNICODE_VERSION, '--unicode-ctype'], inputs: UNICODE_INPUTS
  },
  'src/encoding/charset/generated/case_map_unicode.gen.h' => {
    script: 'tools/gen_case_map.rb', args: [UNICODE_VERSION, '--unicode'], inputs: UNICODE_INPUTS
  },
  'src/encoding/generated/case_info_unicode.gen.h' => {
    script: 'tools/gen_case_map.rb', args: [UNICODE_VERSION, '--unicode-lookup'], inputs: UNICODE_INPUTS
  },
  'include/naraku/unicode_versions.h' => {
    script: 'tools/gen_unicode_versions.rb', args: ['--header', UNICODE_VERSION, *UNICODE_OLDER_VERSIONS],
    inputs: UNICODE_VERSIONS_INPUTS
  },
  'src/encoding/charset/generated/upper_or_title_unicode.gen.h' => {
    script: 'tools/gen_unicode_versions.rb', args: [UNICODE_VERSION, *UNICODE_OLDER_VERSIONS],
    inputs: UNICODE_VERSIONS_INPUTS
  },
  'include/naraku/prism_encodings.h' => {
    script: 'tools/gen_prism_encodings.rb', args: ['--header'], inputs: ['tools/prism_encodings.rb']
  },
  **%w[minimal others].to_h do |group|
    [
      "src/prism/generated/prism_encodings_#{group}.gen.h",
      { script: 'tools/gen_prism_encodings.rb', args: ["--#{group}"], inputs: ['tools/prism_encodings.rb'] },
    ]
  end,
  # A compat charset, its set of the codes that begin a constant name (for the
  # encodings for prism), and its case mapping of strings, in separate files.
  **COMPAT_CHARSETS.each_with_object({}) do |(name, (symbol, scheme)), rules|
    {
      "src/encoding/charset/generated/#{symbol.delete_prefix('ink_')}.gen.h" => [],
      "src/encoding/charset/generated/constant_start_#{symbol.delete_prefix('ink_charset_')}.gen.c" => ['--constant-start'],
      "src/encoding/charset/generated/case_maps_#{symbol.delete_prefix('ink_charset_')}.gen.h" => ['--case-maps'],
    }.each do |target, option|
      rules[target] = { script: 'tools/gen_compat_charset.rb', args: [*option, UNICODE_VERSION, name, symbol, scheme],
                        inputs: COMPAT_INPUTS, group: "compat #{name}" }
    end
  end,
  **CONSISTENT_CHARSETS.to_h do |name, (symbol, scheme)|
    [
      "#{consistent_charset_dir(name)}/#{symbol.delete_prefix('ink_')}.gen.h",
      { script: 'tools/gen_consistent_charset.rb', args: [UNICODE_VERSION, name, symbol, scheme],
        inputs: COMPAT_INPUTS },
    ]
  end,
  # The documentation of the API (docs/api): a page per public header and the
  # index, from the declarations as clang reads them.
  **API_DOC_HEADERS.to_h do |name|
    ["docs/api/#{name.delete_suffix('.h')}.md",
     { script: 'tools/gen_api_doc.rb', args: [name], inputs: API_DOC_INPUTS, group: 'api doc' }]
  end,
  'docs/api/README.md' => {
    script: 'tools/gen_api_doc.rb', args: ['--index'], inputs: API_DOC_INPUTS, group: 'api doc'
  },
}.then do |rules|
  # NK_MAX_UNFOLD_ITEMS, from the Unicode charset and the tables of all the charsets above.
  charset_headers = rules.keys.grep(%r{/generated/charset_}).sort
  rules.merge(
    'include/naraku/unfold_limit.h' => {
      script: 'tools/gen_unfold_limit.rb', args: [UNICODE_VERSION, *charset_headers],
      inputs: [*UNICODE_INPUTS, *charset_headers]
    }
  )
end.freeze

GENERATED_HEADERS = GENERATED_HEADER_RULES.keys.freeze

# The generators read the UCD of UNICODE_VERSION and UNICODE_OLDER_VERSIONS
# (`ruby tools/download_ucd.rb VERSION` puts it in data/unicode/VERSION).
# Without it, they stop with an error and write nothing.

def require_ucd
  [UNICODE_VERSION, *UNICODE_OLDER_VERSIONS].each do |version|
    next if File.exist?(File.join("data/unicode/#{version}/ucd", 'UnicodeData.txt'))

    abort "data/unicode/#{version}/ucd is missing: run `ruby tools/download_ucd.rb #{version}` to generate the headers."
  end
end

def generated_jobs
  GENERATED_HEADER_RULES.map do |target, rule|
    GeneratedFiles::Job.new(target:, script: rule[:script], args: rule[:args], inputs: [rule[:script], *rule[:inputs]],
                            group: rule.fetch(:group, target))
  end
end

# Loads the data that most generators share, before the processes of the
# generators fork.
def preload_generator_data
  require_relative 'tools/compat_rules'
  require_relative 'tools/unicode/normalization'
  Unicode::CharPropCatalog.shared(UNICODE_VERSION)
  Unicode::CaseMap.shared(UNICODE_VERSION)
  Unicode::Normalization.shared(UNICODE_VERSION)
end

# Runs `jobs` into `out_of.call(job)` in parallel and records their
# fingerprints (`fingerprints`, with the digests of their outputs). Returns the
# results of `GeneratedFiles.run`.
def run_generators(jobs, fingerprints, digests, out_of:)
  require_ucd unless jobs.empty?
  inputs = jobs.to_h { [it.target, GeneratedFiles.fingerprint(it, digests)] }
  estimates = fingerprints.transform_values { it['seconds'] }.compact
  results = GeneratedFiles.run(jobs, out_of:, estimates:, preload: method(:preload_generator_data),
                                     workers: Integer(ENV.fetch('JOBS', Etc.nprocessors)))
  results.each do |target, result|
    next unless result[:ok]

    fingerprints[target] = {
      'inputs' => inputs.fetch(target), 'output' => GeneratedFiles.file_digest(out_of.call(jobs.find { it.target == target })),
      'seconds' => result[:seconds].round(3)
    }
  end
  results
end

# Whether the generated file is older than an input (when its generation has
# no fingerprint, as in a fresh clone: the files of the repository are taken as
# they are when they are not older than the inputs).
def older_than_inputs?(job)
  !File.exist?(job.target) || job.inputs.any? { File.exist?(it) && File.mtime(it) > File.mtime(job.target) }
end

# Generates the headers whose inputs have changed since their last generation
# (all with `FORCE=1`). A header that the generator of another one reads (the
# charsets for NK_MAX_UNFOLD_ITEMS) is generated before it.
def codegen(only: nil)
  fingerprints = GeneratedFiles.load_fingerprints
  force = ENV['FORCE'] == '1'
  pending = generated_jobs
  pending.select! { only.match?(it.target) } if only
  until pending.empty?
    targets = pending.to_set(&:target)
    ready, pending = pending.partition { |job| job.inputs.none? { targets.include?(it) && it != job.target } }
    digests = {}
    stale = ready.select do |job|
      record = fingerprints[job.target]
      next true if force || !File.exist?(job.target)
      next older_than_inputs?(job) unless record

      record['inputs'] != GeneratedFiles.fingerprint(job, digests) ||
        record['output'] != (digests[job.target] ||= GeneratedFiles.file_digest(job.target))
    end
    stale.each { puts "generating #{it.target}" }
    results = run_generators(stale, fingerprints, digests, out_of: :target.to_proc)
    GeneratedFiles.save_fingerprints(fingerprints)
    abort 'Some generators failed.' unless results.values.all? { it[:ok] }
  end
end

# Generates the documentation of the API (the files of docs/api whose inputs
# have changed), or with INTERNAL=1, the documentation of all the headers
# (with the internal ones) into build/doc-internal, apart from the repository.
def generate_api_doc
  if ENV['INTERNAL'] == '1'
    names = [*API_DOC_HEADERS, *FileList['include/naraku/internal/*.h'].sort.map { it.delete_prefix('include/') }]
    jobs = [*names.map { [it, "#{it.delete_suffix('.h')}.md"] }, ['--index', 'README.md']].map do |arg, out|
      GeneratedFiles::Job.new(target: "build/doc-internal/#{out}", script: 'tools/gen_api_doc.rb',
                              args: ['--internal', arg], inputs: [], group: 'api doc')
    end
    results = GeneratedFiles.run(jobs, out_of: :target.to_proc)
    abort 'Some generators failed.' unless results.values.all? { it[:ok] }
    puts 'The documentation of all the headers is in build/doc-internal/README.md.'
  else
    codegen(only: %r{\Adocs/api/})
    puts 'The documentation of the API is in docs/api/README.md.'
  end
end

# Checks that the generated headers are the output of their generators: the
# ones whose inputs have not changed since they were last checked or generated
# are compared by the digest of that output (all are generated again with
# FORCE=1).
def check_generated
  out_dir = 'build/check_generated'
  fingerprints = GeneratedFiles.load_fingerprints
  force = ENV['FORCE'] == '1'
  digests = {}
  jobs = generated_jobs
  to_run = jobs.reject do |job|
    !force && fingerprints.dig(job.target, 'inputs') == GeneratedFiles.fingerprint(job, digests)
  end
  out_of = ->(job) { File.join(out_dir, job.target) }
  to_run.each { FileUtils.rm_f(out_of.call(it)) }
  puts "generating #{to_run.size} of #{jobs.size} files (the others have the same inputs as when last generated)"
  results = run_generators(to_run, fingerprints, digests, out_of:)
  GeneratedFiles.save_fingerprints(fingerprints)
  abort 'Some generators failed.' unless results.values.all? { it[:ok] }
  stale = jobs.filter_map do |job|
    job.target unless fingerprints.dig(job.target, 'output') == GeneratedFiles.file_digest(job.target)
  end
  abort "The generated files differ from the generators: #{stale.join(', ')}" unless stale.empty?
  puts 'The generated files match the generators.'
end

# Runs the CRuby tests in `dir` with the extension in `ext_dir`, in JOBS
# processes (by default, one per processor) that take the tests in turn
# (test/test_helper.rb); the output of each process is printed after all have
# ended. `libs` are more directories to load from. Not through /bin/sh: macOS
# drops DYLD_* variables of `env` when running a protected binary such as
# /bin/sh.
def run_cruby_tests(ext_dir, env = {}, dir: 'test', libs: [])
  command = [RbConfig.ruby, "-I#{ext_dir}", '-Ilib', *libs.map { "-I#{it}" }, '-Itest', '-e', test_loader(dir), '--',
             *Shellwords.split(ENV.fetch('TESTOPTS', ''))]
  count = Integer(ENV.fetch('JOBS', Etc.nprocessors))
  return sh(env, *command) if count <= 1

  log_dir = 'build/test-cruby'
  mkdir_p log_dir
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  pids = Array.new(count) do |i|
    log = File.join(log_dir, "part-#{i}.log")
    [Process.spawn(env.merge('NARAKU_TEST_SHARD' => "#{i}/#{count}"), *command, out: log, err: %i[child out]), log]
  end
  failed = pids.count do |pid, log|
    _, status = Process.wait2(pid)
    puts "---- #{log}", File.read(log)
    !status.success?
  end
  puts format('%d processes, %.1fs', count, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
  abort "#{failed} of the #{count} processes of the tests failed." if failed.positive?
end

# Builds libnaraku.a and the CRuby extension with ASan, and runs the CRuby tests.
def run_cruby_tests_with_asan
  asan = ENV.fetch('ASAN_FLAGS', '-fsanitize=address -fno-omit-frame-pointer')
  asan_runtime = `clang -print-file-name=libclang_rt.asan_osx_dynamic.dylib`.strip
  sh 'make clean'
  sh({ 'CFLAGS' => "-g #{asan}" }, 'make build/libnaraku.a')
  mkdir_p 'build/ext-asan/naraku'
  Dir.chdir('build/ext-asan/naraku') do
    rm_f Dir['naraku.{bundle,so,dll}']
    sh(
      { 'NARAKU_EXT_CFLAGS' => asan, 'NARAKU_EXT_LDFLAGS' => asan },
      "#{RbConfig.ruby} ../../../ext/naraku/extconf.rb > /dev/null && make V=0"
    )
  end
  env = { 'ASAN_OPTIONS' => 'detect_leaks=0' }
  # On macOS, a Ruby built without ASan needs the ASan runtime to be preloaded.
  env['DYLD_INSERT_LIBRARIES'] = asan_runtime if RUBY_PLATFORM.include?('darwin') && File.exist?(asan_runtime)
  run_cruby_tests('build/ext-asan', env)
ensure
  # Do not leave the ASan objects for the normal build.
  sh 'make clean'
end

# Builds and runs the tests in C (test/c), which call the core directly,
# without Ruby. TESTOPTS is passed to the runner (`--full`, `--exhaustive`,
# `-j N`, `--all-failures`, `--list`, or patterns of the names of the tests).
def run_c_tests(config, cc)
  args = ['make', 'test-c', "TEST_C_CONFIG=#{config}", "TEST_C_ARGS=#{ENV.fetch('TESTOPTS', '')}"]
  args << "CC=#{cc}" if cc
  sh(*args)
end

# Runs the proofs of the scheme API with CBMC and the check that no proof holds
# vacuously (verify/cbmc/README.md). CBMC runs by hand, not on CI.
def run_cbmc
  args = %w[SCHEMES HARNESSES].filter_map { |name| "#{name}=#{ENV.fetch(name)}" if ENV.key?(name) }
  sh 'make', '-k', '-C', 'verify/cbmc', "-j#{ENV.fetch('JOBS', Etc.nprocessors)}", *args, 'check'
end

# The fuzz targets (verify/fuzz/README.md): the files of verify/fuzz/targets,
# or TARGETS. They run by hand, not on CI.
FUZZ_DIR = 'verify/fuzz'
FUZZ_BUILD = 'build/fuzz'

def fuzz_targets
  all = FileList["#{FUZZ_DIR}/targets/*.c"].map { File.basename(it, '.c') }.sort
  chosen = ENV.fetch('TARGETS', '').split
  unknown = chosen - all
  abort "Unknown fuzz targets: #{unknown.join(' ')} (the targets: #{all.join(' ')})" unless unknown.empty?
  chosen.empty? ? all : chosen
end

def fuzz_make(*)
  sh('make', '-C', FUZZ_DIR, "-j#{ENV.fetch('JOBS', Etc.nprocessors)}", "TARGETS=#{fuzz_targets.join(' ')}", *)
end

# The environment of libFuzzer: its temporary files in the build.
def fuzz_env
  tmp = File.expand_path("#{FUZZ_BUILD}/tmp")
  mkdir_p tmp
  { 'TMPDIR' => tmp }
end

# Runs each target for TIME seconds (by default 30) in JOBS processes (libFuzzer's
# -fork), from its corpus and its seeds (`rake verify:fuzz:seed`), into
# build/fuzz/corpus/<target>; a failing input is written to
# build/fuzz/artifacts/<target>/. MAX_LEN is the longest input (by default 4096).
def run_fuzz
  fuzz_make
  time = Integer(ENV.fetch('TIME', '30'))
  jobs = Integer(ENV.fetch('JOBS', Etc.nprocessors))
  max_len = Integer(ENV.fetch('MAX_LEN', '4096'))
  failed = fuzz_targets.reject do |target|
    work = "#{FUZZ_BUILD}/corpus/#{target}"
    artifacts = "#{FUZZ_BUILD}/artifacts/#{target}/"
    mkdir_p [work, artifacts]
    inputs = ["#{FUZZ_DIR}/corpus/#{target}", "#{FUZZ_BUILD}/seeds/#{target}"].select { File.directory?(it) }
    system(fuzz_env, "#{FUZZ_BUILD}/libfuzzer/bin/#{target}", work, *inputs, "-fork=#{jobs}",
           "-max_total_time=#{time}", "-max_len=#{max_len}", "-artifact_prefix=#{artifacts}", '-print_final_stats=1')
  end
  abort "The fuzzing of #{failed.join(', ')} found failing inputs (#{FUZZ_BUILD}/artifacts)." unless failed.empty?
end

# Minimizes the corpus of each target: the inputs of verify/fuzz/corpus/<target>
# and of build/fuzz/corpus/<target> (the runs of `rake verify:fuzz`) that
# reach some coverage not reached by smaller ones (libFuzzer's -merge=1)
# become the new verify/fuzz/corpus/<target>.
def merge_fuzz_corpus
  fuzz_make
  fuzz_targets.each do |target|
    corpus = "#{FUZZ_DIR}/corpus/#{target}"
    merged = "#{FUZZ_BUILD}/merged/#{target}"
    rm_rf merged
    mkdir_p [merged, corpus]
    inputs = [corpus, "#{FUZZ_BUILD}/corpus/#{target}"].select { File.directory?(it) }
    sh(fuzz_env, "#{FUZZ_BUILD}/libfuzzer/bin/#{target}", '-merge=1', merged, *inputs)
    rm Dir["#{corpus}/*"]
    cp Dir["#{merged}/*"], corpus
    files = Dir["#{corpus}/*"]
    puts format('%s: %d inputs, %d bytes', target, files.size, files.sum { File.size(it) })
  end
end

desc 'Build libnaraku.a'
task :build do
  sh 'make build/libnaraku.a'
end

namespace :build do
  desc 'Build the CRuby extension (ext/naraku), the entry point of the tests in Ruby'
  task ext: :build do
    mkdir_p 'build/ext/naraku'
    Dir.chdir('build/ext/naraku') do
      # The extension links build/libnaraku.a statically; relink it every time.
      rm_f Dir['naraku.{bundle,so,dll}']
      sh "#{RbConfig.ruby} ../../../ext/naraku/extconf.rb > /dev/null && make V=0"
    end
  end
end

desc 'Clean the build artifacts'
task :clean do
  sh 'make clean'
end

# The generated headers are in the repository, so that building Naraku needs
# neither Ruby nor the UCD: `rake build` does not generate them. After a change
# to a generator or to its inputs, run `rake generate`; `rake lint:generated`
# checks that the headers in the repository are the output of the generators.
desc 'Generate the headers whose inputs have changed (all with FORCE=1; JOBS=N processes)'
task(generate: 'data:mappings') { codegen }

namespace :data do
  # The mapping tables that the repository does not contain (their terms do
  # not allow redistributing them, or state no terms; see COPYRIGHT).
  desc 'Download the mapping tables that are not in the repository into data/mappings (tools/download_mappings.rb)'
  task :mappings do
    DownloadedMappings.download_missing
  rescue DownloadedMappings::Error => e
    abort e.message
  end
end

desc 'Generate the documentation of the API (docs/api; INTERNAL=1: all the headers into build/doc-internal)'
task(:doc) { generate_api_doc }

desc 'Run the tests in C, the tests in Ruby and the tests of Kagura'
task test: %w[test:c test:ruby test:kagura]

namespace :test do
  desc 'Run the tests in C (test/c) built with cc, without Ruby'
  task(:c) { run_c_tests('plain', ENV.fetch('CC', nil)) }

  namespace :c do
    desc 'Run the tests in C with AddressSanitizer and UBSan (CC defaults to clang)'
    task(:asan) { run_c_tests('asan', ENV.fetch('CC', 'clang')) }

    desc 'Run the tests in C built with Fil-C (FILC_CC: <fil-c>/build/bin/clang of a release, Linux only)'
    task(:filc) { run_c_tests('filc', ENV.fetch('FILC_CC') { abort 'Set FILC_CC to the clang of Fil-C.' }) }
  end

  desc 'Run the tests in Ruby (test/**/*_test.rb) with the CRuby extension'
  task ruby: %w[build:ext data:mappings] do
    run_cruby_tests('build/ext')
  end

  namespace :ruby do
    desc 'Run the tests in Ruby with libnaraku.a and the extension built with ASan'
    task asan: 'data:mappings' do
      run_cruby_tests_with_asan
    end
  end

  # Kagura (kagura/), the reference implementation, is not a part of Naraku:
  # a plain implementation of the matching on the tree of the parser, which
  # defines the results of a matching.
  desc 'Run the tests of Kagura, the reference implementation (kagura/test), with the CRuby extension'
  task kagura: 'build:ext' do
    run_cruby_tests('build/ext', dir: 'kagura/test', libs: ['kagura/lib'])
  end
end

desc 'Run all the lints (lint:ruby, lint:generated, lint:mappings, lint:prism_sources, lint:headers, lint:xallocator)'
task lint: %w[lint:ruby lint:generated lint:mappings lint:prism_sources lint:headers lint:xallocator]

namespace :lint do
  desc 'Lint Ruby files with RuboCop'
  task :ruby do
    sh 'bundle exec rubocop'
  end

  desc 'Check that the generated headers in the repository match the generators (all with FORCE=1; JOBS=N)'
  task(generated: 'data:mappings') { check_generated }

  desc "Check the mappings of the compat charsets against Ruby #{CONVERTER_RUBY_VERSION}'s converters"
  task mappings: 'data:mappings' do
    # The Ruby of the converters runs outside the bundle of this Rakefile.
    Bundler.with_unbundled_env do
      sh("#{ENV.fetch('CONVERTER_RUBY', 'ruby')} tools/check_mappings.rb #{CONVERTER_RUBY_VERSION}")
    end
  end

  desc 'Check that the sources for prism (tools/prism_encodings.rb --sources, --minimal-sources) build and link alone'
  task(:prism_sources) { sh 'make', 'check-prism-sources' }

  desc 'Check that the public headers compile without the internal ones (include/naraku/internal; also run by test:c)'
  task(:headers) { sh 'make', 'check-public-headers' }

  desc 'Check that the sources built with NARAKU_XALLOCATOR allocate and free only through it, with the sizes'
  task(:xallocator) { sh 'make', "-j#{ENV.fetch('JOBS', Etc.nprocessors)}", 'check-xallocator' }
end

namespace :verify do
  desc 'Prove the scheme API with CBMC and check that no proof holds vacuously (verify/cbmc; SCHEMES=, HARNESSES=, JOBS=)'
  task(:cbmc) { run_cbmc }

  desc 'Fuzz the targets of verify/fuzz with libFuzzer (TARGETS=, TIME= seconds each, JOBS=, MAX_LEN=, CLANG=)'
  task(:fuzz) { run_fuzz }

  namespace :fuzz do
    desc 'Build the fuzz targets with libFuzzer, ASan and UBSan (TARGETS=, CLANG=)'
    task(:build) { fuzz_make }

    desc 'Minimize the corpus of the fuzz targets into verify/fuzz/corpus (TARGETS=)'
    task(:merge) { merge_fuzz_corpus }

    desc 'Run the fuzz targets on their corpus without libFuzzer (TARGETS=, CC=)'
    task(:replay) { fuzz_make('replay') }

    desc 'Write the seeds of the fuzz targets from test/cases into build/fuzz/seeds'
    task(:seed) { fuzz_make('seeds') }
  end
end

desc 'Format C and Ruby source files'
task format: %w[format:c format:ruby]

namespace :format do
  desc 'Format C source files'
  task :c do
    sh 'make format'
  end

  desc 'Auto-correct Ruby files with RuboCop'
  task :ruby do
    sh 'bundle exec rubocop -A'
  end
end

task default: :build
