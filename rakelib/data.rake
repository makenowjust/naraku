# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'open-uri'

# The data that the repository does not contain, downloaded by `rake data`:
# the UCD of the versions of Unicode (`rake data:unicode`, into data/unicode),
# and the mapping tables that cannot be redistributed (`rake data:mappings`,
# into data/mappings/downloaded). The generators read them; the generated
# files are in the repository.
module Downloads
  # The Unicode Character Database (UCD) and the emoji data of a version of
  # Unicode, in data/unicode/VERSION.
  module UCD
    # The files of the UCD.
    FILES = %w[
      Blocks.txt
      CompositionExclusions.txt
      DerivedAge.txt
      DerivedCoreProperties.txt
      DerivedNormalizationProps.txt
      EmojiSources.txt
      Jamo.txt
      NameAliases.txt
      NamedSequences.txt
      NormalizationTest.txt
      CaseFolding.txt
      PropList.txt
      PropertyAliases.txt
      PropertyValueAliases.txt
      ScriptExtensions.txt
      Scripts.txt
      SpecialCasing.txt
      UnicodeData.txt
      auxiliary/GraphemeBreakProperty.txt
      auxiliary/GraphemeBreakTest.txt
      emoji/emoji-data.txt
      extracted/DerivedCombiningClass.txt
      extracted/DerivedGeneralCategory.txt
      extracted/DerivedName.txt
      extracted/DerivedNumericValues.txt
    ].freeze

    # The files of the `emoji` directory.
    EMOJI_FILES = %w[
      emoji-sequences.txt
      emoji-zwj-sequences.txt
    ].freeze

    module_function

    # Whether the UCD of `version` is there.
    def present?(version) = File.exist?(path_for(version, :ucd, 'UnicodeData.txt'))

    # The URL of a file of the type (:ucd or :emoji) of the version.
    def url_for(version, type, file)
      case type
      when :ucd
        "https://www.unicode.org/Public/#{version}/ucd/#{file}"
      when :emoji
        # `emoji` data files were moved to each version's directory starting from
        # Unicode 17.0.0.
        if version.split('.').first.to_i >= 17
          "https://www.unicode.org/Public/#{version}/emoji/#{file}"
        else
          emoji_version = version.split('.').take(2).join('.')
          "https://www.unicode.org/Public/emoji/#{emoji_version}/#{file}"
        end
      else
        raise ArgumentError, "Unknown type: #{type}"
      end
    end

    # The local path of a file of the type of the version.
    def path_for(version, type, file) = File.join('data/unicode', version, type.to_s, file)

    # Downloads the files of the versions.
    def download_versions(versions)
      versions.each do |version|
        FILES.each { download(version, :ucd, it) }
        EMOJI_FILES.each { download(version, :emoji, it) }
      end
    end

    # Downloads a file of the type of the version. A file that is already there
    # is not downloaded again unless the one of the site is newer.
    def download(version, type, file)
      url = url_for(version, type, file)
      path = path_for(version, type, file)
      FileUtils.mkdir_p(File.dirname(path))
      mtime = File.mtime(path) if File.exist?(path)

      options = {
        # I don't know why but downloading some files under `emoji` directory with
        # `If-Modified-Since` header causes 520 error, so we only set the header
        # for non `emoji` files.
        'If-Modified-Since' => type == :emoji ? nil : mtime&.httpdate,
      }.compact

      begin
        URI.open(url, options) do |remote_file| # rubocop:disable Security/Open
          new_mtime = remote_file.last_modified
          print "Downloading '#{file}'... "
          File.open(path, 'wb') do |local_file|
            IO.copy_stream(remote_file, local_file)
          end
          puts "done (#{File.size(path)} bytes, #{new_mtime})."
          File.utime(new_mtime, new_mtime, path)
        end
      rescue OpenURI::HTTPError => e
        raise e unless e.io.status[0] == '304'

        puts "File '#{file}' is up to date."
      end
    end
  end

  # The mapping tables that the repository does not contain (their terms do not
  # allow redistributing them, or state no terms; see COPYRIGHT), in
  # data/mappings/downloaded (where tools/lib/compat_rules.rb reads them).
  #
  # Each table is checked against its SHA-256 (data/mappings/README.md lists
  # their sources). A table that is already there with its SHA-256 is not
  # downloaded again. `rake generate`, `rake lint` and `rake test:ruby` download
  # the missing ones first.
  module Mappings
    # The directory of the tables, relative to the top of the repository.
    DIR = 'data/mappings/downloaded'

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

    def valid?(name)
      file = path(name)
      File.file?(file) && Digest::SHA256.file(file).hexdigest == FILES.fetch(name)[1]
    end

    # The tables that are missing or differ from their SHA-256.
    def missing = FILES.keys.reject { valid?(it) }

    def download_missing(out: $stdout)
      missing.each { download(it, out:) }
    end

    # The files of the repository (`git ls-files`, with the staged ones) that
    # are downloaded tables: the files of DIR, and the files named as a table
    # anywhere else (`rake lint:downloaded_mappings`).
    def tracked_tables
      files = IO.popen(%w[git ls-files -z], &:read)
      raise Error, '`git ls-files` failed: the check needs the repository' unless Process.last_status.success?

      names = FILES.keys.map { File.basename(it) }
      files.split("\0").select { it.start_with?("#{DIR}/") || names.include?(File.basename(it)) }
    end

    # Downloads the table `name`, and writes it only when it has its SHA-256.
    def download(name, out: $stdout)
      url, sha256 = FILES.fetch(name)
      file = path(name)
      out.print "Downloading '#{file}' from #{url}... "
      out.flush
      body = fetch(url)
      digest = Digest::SHA256.hexdigest(body)
      raise Error, "#{file}: the download from #{url} has the SHA-256 #{digest}, not #{sha256}." if digest != sha256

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
                     'downloaded from their sources (data/mappings/README.md): run `rake data:mappings` when online.'
      end
    end
  end
end

desc 'Download the data that are not in the repository (data:unicode and data:mappings)'
task data: %w[data:unicode data:mappings]

namespace :data do
  desc 'Download the UCD of the versions of Unicode that are missing into data/unicode'
  task :unicode do
    Downloads::UCD.download_versions([UNICODE_VERSION, *UNICODE_OLDER_VERSIONS].reject { Downloads::UCD.present?(it) })
  end

  # The mapping tables that the repository does not contain (their terms do
  # not allow redistributing them, or state no terms; see COPYRIGHT).
  desc 'Download the mapping tables that are not in the repository into data/mappings/downloaded'
  task :mappings do
    Downloads::Mappings.download_missing
  rescue Downloads::Mappings::Error => e
    abort e.message
  end
end

namespace :lint do
  # The tables of Downloads::Mappings must not be in the repository: their
  # terms do not allow redistributing them, or state no terms (COPYRIGHT).
  desc 'Check that the repository does not contain the mapping tables that are downloaded (data:mappings)'
  task :downloaded_mappings do
    tables = Downloads::Mappings.tracked_tables
    next puts 'The repository contains no downloaded mapping table.' if tables.empty?

    abort <<~MESSAGE
      The repository contains mapping tables that must not be redistributed (data/mappings/README.md,
      COPYRIGHT): `rake data:mappings` downloads them into #{Downloads::Mappings::DIR}/ instead.
      Remove them from the index (`git rm --cached PATH`):
      #{tables.map { "  #{it}" }.join("\n")}
    MESSAGE
  rescue Downloads::Mappings::Error => e
    abort e.message
  end
end
