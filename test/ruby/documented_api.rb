# frozen_string_literal: true

require 'naraku'
require_relative '../../rakelib/generators/ruby_api_doc'

# The modules and the classes of `Naraku` that the documentation of the API
# has.
module NarakuDocumentedApi
  MODEL = Generators::RubyApiDoc.read

  def self.modules_in(mod)
    inner = mod.constants(false).map { mod.const_get(it) }.select { it.is_a?(Module) && it.name.start_with?("#{mod.name}::") }
    [mod, *inner.flat_map { modules_in(it) }]
  end

  # A class is in it once, also with another name (`Naraku::Error` of
  # `Naraku::C::Error`).
  MODULES = modules_in(Naraku).uniq.reject { MODEL.namespaces[it.name]&.hidden }.sort_by(&:name).freeze
end
