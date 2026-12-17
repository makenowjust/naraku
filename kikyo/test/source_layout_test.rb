# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../lib/kikyo/ruby_checks'
require_relative '../lib/kikyo/c_ruby'

class SourceLayoutTest < Minitest::Test
  def test_source_paths_match_namespaces
    root = File.expand_path('../lib/kikyo', __dir__)
    Dir.glob('**/*.rb', base: root).each do |path|
      names = path.delete_suffix('.rb').split('/').map do |part|
        part == 'ir' ? 'IR' : part.split('_').map(&:capitalize).join
      end
      assert Kikyo.const_defined?(names.join('::'), false), "#{path} should define Kikyo::#{names.join('::')}"
    end
  end
end
