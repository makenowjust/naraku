# frozen_string_literal: true

require 'minitest/autorun'
require 'rbconfig'
require_relative '../../rakelib/memory_watchdog'

# The watchdog of the memory of the tests (rakelib/memory_watchdog.rb), on a
# small limit.
class MemoryWatchdogTest < Minitest::Test
  LIMIT = 100 * (1024**2)

  # A process that forks a process whose memory grows by 1 MB at a time, up to
  # 250 MB (so that it takes no more if the watchdog does not kill it), and
  # writes the name of its test as the tests do.
  RUNAWAY = <<~RUBY
    pid = fork do
      File.write(File.join(ENV.fetch('NARAKU_TEST_RUNNING_DIR'), Process.pid.to_s), "RunawayTest#test_memory\\n")
      blocks = []
      250.times do
        blocks << ('x' * 1_048_576)
        sleep 0.004
      end
      sleep 10
    end
    Process.wait(pid)
  RUBY

  def skip_unless_watched
    skip "The memory is not watched on #{RUBY_PLATFORM}." unless RUBY_PLATFORM.match?(/darwin|linux/)
  end

  # Spawns Ruby without Bundler and RubyGems, so that the process spawned stays
  # far under the limit: with them, and with ASan, it takes about as much as
  # the limit, and the watchdog may kill it for itself.
  def spawn_light_ruby(watchdog, script, **)
    watchdog.spawn({ 'RUBYOPT' => nil }, RbConfig.ruby, '--disable-gems', '-e', script, **)
  end

  def test_kills_the_group_over_the_limit
    skip_unless_watched
    watchdog = MemoryWatchdog.new(limit: LIMIT)
    pid = spawn_light_ruby(watchdog, RUNAWAY, label: 'the runaway')
    status = watchdog.wait.first
    assert_predicate watchdog, :killed?
    assert_equal Signal.list.fetch('KILL'), status.termsig

    report = watchdog.report
    assert_match(/passed the limit of memory of 100 MB \(MEMORY_LIMIT\)/, report)
    assert_match(/its process group: \d+ MB, the runaway$/, report)
    # The process over the limit is the forked one, killed with its group.
    in_the_test = /the process: \d+ MB, PID (\d+), in the test RunawayTest#test_memory$/
    assert_match(in_the_test, report)
    forked = Integer(report[in_the_test, 1])
    refute_equal pid, forked
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
    sleep 0.05 while alive?(forked) && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
    refute alive?(forked), 'the forked process is killed'
  end

  def test_passes_a_process_under_the_limit
    skip_unless_watched
    watchdog = MemoryWatchdog.new(limit: LIMIT)
    spawn_light_ruby(watchdog, 'exit 3')
    assert_equal 3, watchdog.wait.first.exitstatus
    refute_predicate watchdog, :killed?
    assert_match(/\AThe peak of the memory of the tests: \d+ MB in a process, \d+ MB in all \(the limit of a process: 100 MB, MEMORY_LIMIT\)\.\z/,
                 watchdog.report)
  end

  # The sampler of Linux on a /proc of files: the names of the commands may
  # have spaces and parentheses, a kernel thread has no VmRSS, and a process
  # may end between the listing and the reading.
  def test_linux_sampler
    root = File.expand_path("../../build/test-memory-watchdog-#{Process.pid}", __dir__)
    {
      '100' => ['100 (ruby) S 1 100 100 0 -1 4194560', "Name:\truby\nVmRSS:\t  204800 kB\nVmSwap:\t   10240 kB\n"],
      '101' => ['101 (a (b) c) R 100 100 100 0 -1 0', "Name:\ta (b) c\nVmRSS:\t    1024 kB\nVmSwap:\t       0 kB\n"],
      '102' => ['102 (ended) S 100 100 100 0 -1 0', nil],
      '2' => ['2 (kthreadd) S 0 0 0 0 -1 0', "Name:\tkthreadd\n"],
      '300' => ['300 (other) S 1 300 300 0 -1 0', "Name:\tother\nVmRSS:\t 9999999 kB\n"],
      'self' => [nil, nil],
    }.each do |name, (stat, status)|
      FileUtils.mkdir_p("#{root}/#{name}")
      File.write("#{root}/#{name}/stat", stat) if stat
      File.write("#{root}/#{name}/status", status) if status
    end
    assert_equal({ 100 => [100, 215_040 * 1024], 101 => [100, 1024 * 1024] },
                 MemoryWatchdog::LinuxSampler.new(root).sample([100]))
  ensure
    FileUtils.rm_rf(root)
  end

  def test_limit
    assert_equal 8 * (1024**3), MemoryWatchdog.limit('8G')
    assert_equal 8 * (1024**3), MemoryWatchdog.limit('8 GB')
    assert_equal 1536 * (1024**2), MemoryWatchdog.limit('1.5g')
    assert_equal 500 * (1024**2), MemoryWatchdog.limit('500M')
    assert_equal 500 * (1024**2), MemoryWatchdog.limit('500')
    %w[0 -1 G 500B 1T].each do |text|
      assert_raises(ArgumentError, text) { MemoryWatchdog.limit(text) }
    end
  end

  private

  def alive?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::ESRCH
    false
  end
end
