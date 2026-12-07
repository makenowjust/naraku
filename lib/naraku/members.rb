# frozen_string_literal: true

module Naraku
  # The members of a `Data` for the fields of a struct of the C API: a member
  # of true or false is named as a question (`positive?` for `is_positive`).
  # A field that C adds is then an `ArgumentError`.
  module Members # :nodoc:
    def self.name_of(name, value)
      return name unless [true, false].include?(value)

      :"#{name.to_s.delete_prefix('is_')}?"
    end

    def self.of(fields) = fields.to_h { |name, value| [name_of(name, value), value] }
  end
  private_constant :Members
end
