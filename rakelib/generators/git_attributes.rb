# frozen_string_literal: true

require_relative '../generated_files'

module Generators
  # GitHub folds the files marked `linguist-generated` in the diffs of pull
  # requests and leaves them out of the languages of the repository.
  module GitAttributes
    NOTICE = GeneratedFiles.notice(__FILE__)

    module_function

    # `groups` are the pairs of a comment and its lines, a line being the pair of
    # a pattern and its attributes. A line overrides the lines before it, so the
    # lines keep their order, and a line written before is left out.
    def generate(out, groups)
      seen = Set.new
      groups = groups.map { |comment, lines| [comment, lines.select { seen.add?(it) }] }
      width = groups.flat_map { |_, lines| lines.map { it.first.size } }.max
      out.puts "# #{NOTICE}"
      groups.each do |comment, lines|
        out.puts
        out.puts "# #{comment}"
        lines.each { |pattern, attributes| out.puts "#{pattern.ljust(width)} #{attributes}" }
      end
    end
  end
end
