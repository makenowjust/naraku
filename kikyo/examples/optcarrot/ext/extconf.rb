# frozen_string_literal: true

require 'mkmf'

# mkmf is configured through global variables.
# rubocop:disable Style/GlobalVars
$CFLAGS << ' -O3'
$defs << '-DNDEBUG'
$srcs = %w[core.c extension.c]
# rubocop:enable Style/GlobalVars

create_makefile('optcarrot_native')
File.open('Makefile', 'a') { it.puts "\nextension.o: bindings.h core.h\ncore.o: core.h" }
