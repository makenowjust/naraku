# frozen_string_literal: true

target = ARGV.shift unless ARGV.first&.start_with?('-')
suites = case target
         when nil, 'extension' then %w[devices extension]
         when 'standalone' then %w[standalone]
         when 'all' then %w[devices extension standalone]
         else abort 'Usage: ruby test.rb [extension|standalone|all] [minitest options]'
         end
suites.each { require_relative "test/#{it}_test" }
