# frozen_string_literal: true

module OptcarrotExample
  ROOT = File.expand_path('..', __dir__)
  BUILD = File.expand_path('../../../build', ROOT)
  UPSTREAM = File.join(BUILD, 'optcarrot-upstream')
  EXTENSION = File.join(BUILD, 'kikyo-optcarrot')
  STANDALONE = File.join(BUILD, 'kikyo-optcarrot-standalone')
  RUNNER = File.join(STANDALONE, 'optcarrot')
  NATIVE = File.join(ROOT, 'bin/optcarrot-native')
end
