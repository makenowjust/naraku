# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../tools/paths'

$LOAD_PATH.unshift(File.join(OptcarrotExample::UPSTREAM, 'lib'))
require 'optcarrot'

class OptcarrotTest < Minitest::Test
  # Preserve the reference implementation before the extension prepends Native.
  UPSTREAM = Optcarrot::NES.dup
  ROM = File.join(OptcarrotExample::UPSTREAM, 'examples/Lan_Master.nes')
  FRAMES = Integer(ENV.fetch('FRAMES', '180'))
end
