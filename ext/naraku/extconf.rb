# frozen_string_literal: true

# Builds the CRuby extension used as the entry point of the tests.
#
# The core of Naraku (include/ and src/) does not depend on Ruby; this
# extension links `build/libnaraku.a` built by `make build/libnaraku.a`.
#
# Usage (from the repository root; `rake naraku:build_ext` does this):
#
#   mkdir -p build/ext/naraku && cd build/ext/naraku
#   ruby ../../../ext/naraku/extconf.rb && make

require 'mkmf'

# mkmf is configured through global variables.
# rubocop:disable Style/GlobalVars

root = File.expand_path('../..', __dir__)
lib = ENV.fetch('NARAKU_LIB', File.join(root, 'build/libnaraku.a'))
abort "#{lib} is missing. Run `make build/libnaraku.a` first." unless File.exist?(lib)

$INCFLAGS << " -I#{File.join(root, 'include')}"
$LOCAL_LIBS << " #{lib}"
$CFLAGS << " #{ENV.fetch('NARAKU_EXT_CFLAGS', '')}"
$LDFLAGS << " #{ENV.fetch('NARAKU_EXT_LDFLAGS', '')}"
# rubocop:enable Style/GlobalVars

create_makefile('naraku/naraku')

# The objects of the extension depend on the headers of the core (e.g. the
# layout of the charsets in internal/naraku_charset_internal.h), which mkmf does not track.
File.open('Makefile', 'a') do |makefile|
  makefile.puts
  makefile.puts "$(OBJS): #{Dir[File.join(root, 'include', '**', '*.h')].join(' ')}"
end
