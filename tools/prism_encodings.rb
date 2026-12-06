# frozen_string_literal: true

# Prints the sources of Naraku that prism compiles
# (tools/lib/prism_encodings.rb), a path per line, for the builds of prism:
#
#   ruby tools/prism_encodings.rb --sources
#   ruby tools/prism_encodings.rb --minimal-sources
#
# It runs with `ruby` alone (no gems), also with the older versions of Ruby
# that prism builds with.

require_relative 'lib/prism_encodings'

case ARGV
when ['--sources'] then puts PRISM_SOURCES
when ['--minimal-sources'] then puts PRISM_MINIMAL_SOURCES
else abort 'usage: prism_encodings.rb --sources|--minimal-sources'
end
