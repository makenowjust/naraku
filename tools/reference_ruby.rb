# frozen_string_literal: true

# The version of the reference Ruby: the latest release of Ruby.
#
# Naraku reproduces the behavior of this version (the compat charsets, D-7),
# and the tests compare Naraku with it in the same process. The intended
# differences in `docs/ja/design/encoding-design/behavior-changes.md` are
# the differences from this version. Update them together.
REFERENCE_RUBY_VERSION = '4.0.10'
