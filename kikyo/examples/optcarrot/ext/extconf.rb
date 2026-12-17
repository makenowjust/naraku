# frozen_string_literal: true

require 'mkmf'

# mkmf is configured through global variables.
# rubocop:disable Style/GlobalVars
$CFLAGS << ' -O3'
$defs << '-DNDEBUG'
$srcs = %w[optcarrot.c extension.c config.c drivers.c]
# rubocop:enable Style/GlobalVars

create_makefile('optcarrot_native')
File.open('Makefile', 'a') { it.puts "\nextension.o: bindings.h\nextension.o config.o drivers.o: config.h optcarrot.h\noptcarrot.o: optcarrot.h" }
