# frozen_string_literal: true

# download_mappings.rb - Download the mapping tables that the repository does
# not contain (their terms do not allow redistributing them, or state no
# terms; see COPYRIGHT).
#
# Usage: ruby tools/download_mappings.rb
#
# The tables are saved in `data/mappings/`, each checked against its SHA-256
# (tools/compat/mappings/README.md lists their sources). A table that is
# already there with its SHA-256 is not downloaded again. `rake generate`,
# `rake lint` and `rake test:ruby` download the missing ones first
# (`rake data:mappings`).

require 'digest'
require 'fileutils'
require 'open-uri'

module DownloadedMappings
  # The directory of the tables, relative to the top of the repository.
  DIR = 'data/mappings'

  ROOT = File.expand_path('..', __dir__)

  # The tables: the name in DIR => [URL, SHA-256].
  FILES = {
    'GB12345.TXT' => [
      'https://web.archive.org/web/20020313064201id_/http://www.unicode.org:80/Public/MAPPINGS/OBSOLETE/EASTASIA/GB/GB12345.TXT',
      '8631e79686e088d9c1defe68b08ec7f40f4bc725c20335db6b7714e4c0e014fa',
    ],
    'eucjp-ms/eucJP-0201A.txt' => [
      'https://web.archive.org/web/19981201034114id_/http://www.opengroup.or.jp:80/jvc/cde/eucJP-0201A.txt',
      'd39d1d4967278af9a53268f68621399a1744783ef4e47bb58cc0e73977cc7b57',
    ],
    'eucjp-ms/eucJP-0208M.txt' => [
      'https://web.archive.org/web/20000915202321id_/http://www.opengroup.or.jp:80/jvc/cde/eucJP-0208M.txt',
      'e352ceb40f26dc812f41bfdc657a1e4ff3e51a25c7bf85351c8a3712e35e6d71',
    ],
    'eucjp-ms/eucJP-0212M.txt' => [
      'https://web.archive.org/web/20000915202338id_/http://www.opengroup.or.jp:80/jvc/cde/eucJP-0212M.txt',
      '9d10055a9c74038365053067093eeef3e698d01b7a2a4b03f5525e4aeb3df6bb',
    ],
    'eucjp-ms/eucJP-13th.txt' => [
      'https://web.archive.org/web/19981205194352id_/http://www.opengroup.or.jp:80/jvc/cde/eucJP-13th.txt',
      'd95b9841f5f295ba7001bbb89d36b7d5a3f0a8ae94704ca8d2f1f65d3c5c70e4',
    ],
    'eucjp-ms/eucJP-udc.txt' => [
      'https://web.archive.org/web/19981205012155id_/http://www.opengroup.or.jp:80/jvc/cde/eucJP-udc.txt',
      'ee4de99424de328e648e292eefbcaaed077a7906b3a02e25635c9cc2b6e2b482',
    ],
    'eucjp-ms/eucJP-ibmext.txt' => [
      'https://web.archive.org/web/19981201230401id_/http://www.opengroup.or.jp:80/jvc/cde/eucJP-ibmext.txt',
      'a553946b869c71a833d8c1ad55d992a8e9f1b2e1e3a75765ae0b63b7e63f3583',
    ],
    'uao250-b2u.txt' => [
      'https://moztw.org/docs/big5/table/uao250-b2u.txt',
      '73e6457e39ca6d09efeaa32a7ad760d02f6fb35acd9ea0b2102114d584c37995',
    ],
  }.freeze

  # The tries of a download (the Internet Archive sometimes fails for a while).
  ATTEMPTS = 3

  class Error < StandardError; end

  module_function

  # The path of the table `name`, relative to the top of the repository.
  def path(name) = File.join(DIR, name)

  def absolute_path(name) = File.join(ROOT, path(name))

  def valid?(name)
    file = absolute_path(name)
    File.file?(file) && Digest::SHA256.file(file).hexdigest == FILES.fetch(name)[1]
  end

  # The tables that are missing or differ from their SHA-256.
  def missing = FILES.keys.reject { valid?(it) }

  def download_missing(out: $stdout)
    missing.each { download(it, out:) }
  end

  # Downloads the table `name`, and writes it only when it has its SHA-256.
  def download(name, out: $stdout)
    url, sha256 = FILES.fetch(name)
    file = absolute_path(name)
    out.print "Downloading '#{path(name)}' from #{url}... "
    out.flush
    body = fetch(url)
    digest = Digest::SHA256.hexdigest(body)
    raise Error, "#{path(name)}: the download from #{url} has the SHA-256 #{digest}, not #{sha256}." if digest != sha256

    FileUtils.mkdir_p(File.dirname(file))
    File.binwrite("#{file}.tmp", body)
    File.rename("#{file}.tmp", file)
    out.puts "done (#{body.bytesize} bytes)."
  end

  def fetch(url)
    attempt = 0
    begin
      attempt += 1
      URI.parse(url).open(open_timeout: 30, read_timeout: 120) do |io|
        io.binmode
        io.read
      end
    rescue OpenURI::HTTPError, SystemCallError, SocketError, IOError, Timeout::Error => e
      if attempt < ATTEMPTS
        sleep(2 * attempt)
        retry
      end
      raise Error, "cannot download #{url} (#{e.class}: #{e.message}). The mapping tables of #{DIR}/ are " \
                   'downloaded from their sources (tools/compat/mappings/README.md): run ' \
                   '`ruby tools/download_mappings.rb` when online.'
    end
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    DownloadedMappings.download_missing
  rescue DownloadedMappings::Error => e
    abort e.message
  end
end
