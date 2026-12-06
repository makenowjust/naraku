# frozen_string_literal: true

require 'naraku'
require_relative '../../rakelib/generators/ruby_api_doc'

# The modules and the classes of `Naraku` that the documentation of the API
# has (docs/api/ruby, by rakelib/generators/ruby_api_doc.rb): the ones that
# are its constants, but the hidden ones (with `:nodoc:`, or in one with it).
# test/ruby/api_doc_test.rb checks their documentation, and
# test/ruby/api_in_ruby_test.rb that their API is defined in Ruby.
module NarakuDocumentedApi
  MODEL = Generators::RubyApiDoc.read

  # A module or a class, with the modules and the classes in it that are its
  # constants.
  def self.modules_in(mod)
    inner = mod.constants(false).map { mod.const_get(it) }.select { it.is_a?(Module) && it.name.start_with?("#{mod.name}::") }
    [mod, *inner.flat_map { modules_in(it) }]
  end

  # A class is in it once, also with another name (`Naraku::Error` of
  # `Naraku::C::Error`).
  MODULES = modules_in(Naraku).uniq.reject { MODEL.namespaces[it.name]&.hidden }.sort_by(&:name).freeze
end
