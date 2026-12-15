# frozen_string_literal: true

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

# The objects depend on the headers of the core, which mkmf does not track.
File.open('Makefile', 'a') do |makefile|
  makefile.puts
  headers = Dir[File.join(root, 'include', '**', '*.h'), File.join(__dir__, '*.h')]
  makefile.puts "$(OBJS): #{headers.join(' ')}"
end
