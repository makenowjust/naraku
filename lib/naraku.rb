# frozen_string_literal: true

# The CRuby extension of Naraku, used as the entry point of the tests: the
# extension in C (`ext/naraku`) defines `Naraku::C`, the C API as it is, and
# these files define the API on it.

require 'naraku/naraku'

require_relative 'naraku/members'
require_relative 'naraku/case_fold'
require_relative 'naraku/error'
require_relative 'naraku/limits'
require_relative 'naraku/encoding'
require_relative 'naraku/node'
require_relative 'naraku/parse'
require_relative 'naraku/program'
require_relative 'naraku/compiler'
require_relative 'naraku/regexp'

# Naraku, the regular expression engine, as a CRuby extension (the entry
# point of the tests in Ruby): the parser of the patterns (`Naraku.parse`,
# `Naraku.parse_light`), the encodings (`Naraku::Encoding`), and the errors
# and the warnings of the C API (`Naraku::Error`, `Naraku::Warning`).
#
# Everything in `Naraku` is written in Ruby, by the functions of `Naraku::C`,
# which is the C API as it is: what C defines (the functions, the constants,
# and the classes that hold the data of C) is in `Naraku::C` only.
module Naraku
end
