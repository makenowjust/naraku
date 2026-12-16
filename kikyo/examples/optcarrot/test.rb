# frozen_string_literal: true

target = ARGV.shift unless ARGV.first&.start_with?('-')
extension = %w[nes cpu ppu apu extension]
suites = case target
         when nil, 'extension' then extension
         when 'standalone' then %w[standalone]
         when 'all' then extension + %w[standalone]
         else abort 'Usage: ruby test.rb [extension|standalone|all] [minitest options]'
         end
suites.each { require_relative "test/#{it}_test" }
