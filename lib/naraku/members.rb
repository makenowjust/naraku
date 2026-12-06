# frozen_string_literal: true

module Naraku
  # The members of the `Data` of the API for the fields of the structs of the
  # C API, as `Naraku::C` gives them (a Hash by the names of the fields): a
  # member is named as its field, but a member of true or false, which is
  # named as a question (`positive?` for `is_positive`, and `has_max?` and
  # `ignore_case?` for `has_max` and `ignore_case`). Every class of `Data`
  # that is made of a struct takes its members by these names, so that a
  # field that C adds, of true or false too, is a member that its class does
  # not have (an `ArgumentError`).
  module Members # :nodoc:
    # The name of the member for the field `name` whose value is `value`.
    def self.name_of(name, value)
      return name unless [true, false].include?(value)

      :"#{name.to_s.delete_prefix('is_')}?"
    end

    # The members for the fields `fields` (a Hash), by their names.
    def self.of(fields) = fields.to_h { |name, value| [name_of(name, value), value] }
  end
  private_constant :Members
end
