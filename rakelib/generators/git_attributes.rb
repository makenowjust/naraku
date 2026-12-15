# frozen_string_literal: true

require_relative '../generated_files'

module Generators
  module GitAttributes
    NOTICE = GeneratedFiles.notice(__FILE__)

    module_function

    def generate(out, lines)
      width = lines.map { it[:glob].size }.max
      out.puts "# #{NOTICE}"
      out.puts
      lines.each { |line| out.puts "#{line[:glob].ljust(width)} #{line[:attr]}" }
    end
  end
end
