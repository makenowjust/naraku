# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require_relative '../../rakelib/generated_files'

class GeneratedFilesTest < Minitest::Test
  def test_failed_worker_is_reported_even_when_the_output_exists
    skip 'no fork' unless Process.respond_to?(:fork)

    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        File.write('failed', 'previous')
        failed = GeneratedFiles::Job.new(target: 'failed', group: :failed, generator: method(:stop_worker), args: [Process.pid])
        other = GeneratedFiles::Job.new(target: 'other', group: :other, generator: ->(out) { out.write('ok') }, args: [])
        results = nil
        capture_subprocess_io { results = GeneratedFiles.run([failed, other], out_of: :target.to_proc, workers: 2) }

        refute results.fetch('failed')[:ok]
        assert results.fetch('other')[:ok]
        assert_equal 'previous', File.read('failed')
        assert_equal 'ok', File.read('other')
      end
    end
  end

  private

  def stop_worker(_, parent)
    exit!(1) unless Process.pid == parent
  end
end
