# frozen_string_literal: true

# The data structures of a compat charset (compat-and-consistent-charsets), built by
# `tools/compat_rules.rb` and written as C tables by
# `tools/gen_compat_charset.rb`.
module CompatCharset
  # A property: `ranges` is a sorted array of disjoint `[first, last]`.
  # `name` is the name of `\p{...}`, and `named` tells whether `\p{...}` accepts
  # it (otherwise the property is internal, e.g. XPosixPunct for `[[:punct:]]`).
  Prop = Struct.new(:constant_name, :name, :named, :ranges, keyword_init: true)

  # A case folding of regular expressions: `code` folds to `to` (full case
  # folding only if `full_only`).
  Fold = Struct.new(:code, :to, :full_only, keyword_init: true)

  Table = Struct.new(:encoding, :props, :folds, keyword_init: true)

  # A case mapping of strings (`String#upcase` and so on): `op` maps `code` to
  # `to` with `option` (`none`, `ascii` or `turkic`). `op` is one of `upcase`,
  # `downcase`, `capitalize` (the titlecase of one code; the case map applies it
  # to the first code of the downcase of the first character), `swapcase` and
  # `fold`.
  CaseMap = Struct.new(:op, :option, :code, :to, keyword_init: true)

  # The case mapping table, separate from the case folding of regular
  # expressions (they are different data in Onigmo).
  CaseMapTable = Struct.new(:encoding, :maps, keyword_init: true)

  CASE_MAP_OPS = %w[upcase downcase capitalize swapcase fold].freeze
  CASE_MAP_OPTIONS = %w[none ascii turkic].freeze
end
