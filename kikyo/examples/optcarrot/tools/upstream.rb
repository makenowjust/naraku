# frozen_string_literal: true

require 'prism'

# Find the definition Ruby actually loaded, including reopened classes.
class Upstream
  def initialize(klass)
    @klass = klass
    @sources = {}
  end

  def original(name)
    file, line = @klass.instance_method(name).source_location
    tree = @sources[file] ||= Prism.parse_file(file).value
    method = tree.breadth_first_search { |n| n.is_a?(Prism::DefNode) && n.name == name && n.location.start_line == line }
    method or raise "missing #{@klass}##{name} at #{file}:#{line}"
  end
end
