# frozen_string_literal: true

# download_mappings.rb - Download the mapping tables that the repository does
# not contain (their terms do not allow redistributing them, or state no
# terms; see COPYRIGHT) into `data/mappings/downloaded/`
# (tools/lib/download_mappings.rb).
#
# Usage: ruby tools/download_mappings.rb

require_relative 'lib/download_mappings'

begin
  DownloadedMappings.download_missing
rescue DownloadedMappings::Error => e
  abort e.message
end
