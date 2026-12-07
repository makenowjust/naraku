# frozen_string_literal: true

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

# Naraku, the regular expression engine, as a CRuby extension.
#
# Everything in `Naraku` is written in Ruby, by the functions of `Naraku::C`,
# which is the C API as it is.
module Naraku
end
