# frozen_string_literal: true

require 'optcarrot'
require_relative '../../../../build/kikyo-optcarrot/optcarrot_native'

Optcarrot.send(:remove_const, :NES)
Optcarrot.const_set(:NES, Optcarrot::Native::NES)
