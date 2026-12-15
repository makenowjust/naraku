# frozen_string_literal: true

require_relative '../generated_files'

module Generators
  module GitAttributes
    NOTICE = GeneratedFiles.notice(__FILE__)

    module_function

    def generate(out, lines)
      width = lines.each_key.map(&:size).max
      out.puts "# #{NOTICE}"
      out.puts
      lines.each { |pattern, attributes| out.puts "#{pattern.ljust(width)} #{attributes}" }
    end
  end
end
