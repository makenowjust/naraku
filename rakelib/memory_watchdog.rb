# frozen_string_literal: true

require 'fileutils'
require 'shellwords'

# Runs the processes of the tests under a limit of their memory, so that a
# test whose memory runs away is stopped before it takes the memory of the
# machine. Each process spawned runs in a process group of its own (with the
# processes it forks, as the workers of the tests in C); the watchdog samples
# the memory of the processes of the groups every INTERVAL seconds, and when
# the memory of one of them passes the limit, it kills all the groups that it
# watches.
#
# The limit is of each process, not of the sum of a group: the processes that
# run the tests side by side (the workers of the tests in C, which share the
# group of their runner, and the parts of the tests in Ruby) take the memory of
# their tests each, as many as JOBS, where a runaway is one process.
#
# The memory of a process is all that it takes from the machine, also when the
# system has compressed it or swapped it out:
#
# - macOS: its physical footprint (`ri_phys_footprint` of `proc_pid_rusage`,
#   the memory that `top` and the Activity Monitor show). The resident memory
#   (`ps`) does not count the compressed memory, and a process whose memory
#   runs away looks small there, as macOS compresses most of it.
# - Linux: its resident memory and its memory swapped out (`VmRSS` and
#   `VmSwap` of /proc/PID/status).
#
# A limit of the address space (`ulimit -v`) would not do: macOS does not
# enforce it, and AddressSanitizer reserves terabytes of address space.
#
# The limit is MEMORY_LIMIT (`8G`, `500M`; a number alone is in MB), by
# default 8 GB: some times what a process of the tests with AddressSanitizer
# takes (some GB), and few enough to leave the machine usable.
#
#   watchdog = MemoryWatchdog.new
#   watchdog.spawn(env, *command, out: log)  # as Process.spawn, more than one at a time
#   statuses = watchdog.wait                 # the statuses of the processes spawned
#   abort watchdog.report if watchdog.killed?
class MemoryWatchdog
  VARIABLE = 'MEMORY_LIMIT'
  DEFAULT_LIMIT = '8G'
  UNITS = { '' => 1024**2, 'M' => 1024**2, 'G' => 1024**3 }.freeze

  # The seconds between two samples of the memory.
  INTERVAL = 0.5

  # The variable that names a directory where each process of the tests
  # writes the name of the test that it runs, into the first line of the
  # file named by its process ID (test/ruby/test_helper.rb, test/c/test_main.c,
  # verify/fuzz/replay.c): the watchdog names the test of the process that
  # passed the limit when it kills them.
  RUNNING_DIR_VARIABLE = 'NARAKU_TEST_RUNNING_DIR'
  RUNNING_DIR = 'build/test-running'

  # The limit in bytes, from MEMORY_LIMIT.
  def self.limit(text = ENV.fetch(VARIABLE, DEFAULT_LIMIT))
    match = /\A(\d+(?:\.\d+)?)\s*(?:([MG])B?)?\z/i.match(text.strip)
    bytes = match && (Float(match[1]) * UNITS.fetch(match[2].to_s.upcase)).to_i
    raise ArgumentError, "#{VARIABLE}=#{text}: write the limit as 8G, 500M or 500 (in MB)" unless bytes&.positive?

    bytes
  end

  def self.format_size(bytes)
    bytes >= 1024**3 ? format('%.1f GB', bytes.fdiv(1024**3)) : format('%d MB', bytes / (1024**2))
  end

  # The memory of the processes on macOS, through libproc.
  class DarwinSampler
    PROC_PGRP_ONLY = 2
    RUSAGE_INFO_V0 = 0
    # struct rusage_info_v0: a UUID of 16 bytes, then ten counters of 8 bytes,
    # the eighth of which is ri_phys_footprint.
    RUSAGE_INFO_V0_SIZE = 16 + (10 * 8)
    PHYS_FOOTPRINT_OFFSET = 16 + (7 * 8)
    # The processes of a group that one call lists (the tests have far fewer).
    MAX_PIDS = 4096

    def initialize
      require 'fiddle'

      int = Fiddle::TYPE_INT
      pointer = Fiddle::TYPE_VOIDP
      @list_pids = Fiddle::Function.new(Fiddle::Handle::DEFAULT['proc_listpids'], [int, int, pointer, int], int)
      @pid_rusage = Fiddle::Function.new(Fiddle::Handle::DEFAULT['proc_pid_rusage'], [int, int, pointer], int)
      @pids = "\0".b * (MAX_PIDS * 4)
      @info = "\0".b * RUSAGE_INFO_V0_SIZE
    end

    # The memory of the processes of the groups: pid => [pgid, bytes].
    def sample(pgids)
      pgids.each_with_object({}) do |pgid, memory|
        size = @list_pids.call(PROC_PGRP_ONLY, pgid, @pids, @pids.bytesize)
        @pids.unpack("i#{size.clamp(0, @pids.bytesize) / 4}").each do |pid|
          next unless pid.positive? && @pid_rusage.call(pid, RUSAGE_INFO_V0, @info).zero?

          memory[pid] = [pgid, @info.unpack1('Q', offset: PHYS_FOOTPRINT_OFFSET)]
        end
      end
    end
  end

  # The memory of the processes on Linux, from /proc.
  class LinuxSampler
    # The resident memory and the memory swapped out, in kB.
    MEMORY_LINE = /^Vm(?:RSS|Swap):\s*(\d+)/

    def initialize(proc_dir = '/proc')
      @proc_dir = proc_dir
    end

    # The memory of the processes of the groups: pid => [pgid, bytes].
    def sample(pgids)
      Dir.children(@proc_dir).each_with_object({}) do |name, memory|
        next unless name.match?(/\A\d+\z/)

        stat = File.binread("#{@proc_dir}/#{name}/stat")
        # The fields after the name of the command (in parentheses): the state,
        # the parent and the process group.
        pgid = stat[(stat.rindex(')') + 2)..].split(' ', 4)[2].to_i
        next unless pgids.include?(pgid)

        memory[Integer(name)] = [pgid, File.binread("#{@proc_dir}/#{name}/status").scan(MEMORY_LINE).sum { it[0].to_i } * 1024]
      rescue SystemCallError
        # The process has ended.
        next
      end
    end
  end

  # The limit, and the peaks of the memory of a process and of all the
  # processes (in bytes).
  attr_reader :limit, :peak, :total_peak

  def initialize(limit: self.class.limit)
    @limit = limit
    @sampler =
      if RUBY_PLATFORM.include?('darwin')
        DarwinSampler.new
      elsif RUBY_PLATFORM.include?('linux')
        LinuxSampler.new
      else
        warn "The memory of the tests is not watched on #{RUBY_PLATFORM}."
        nil
      end
    @labels = {}
    @waiting = []
    @peak = 0
    @total_peak = 0
    @report = nil
    @running_dir = File.expand_path("#{RUNNING_DIR}/#{Process.pid}")
  end

  # Spawns a process of the tests (the arguments of Process.spawn, the command
  # as an array: not through a shell) in a process group of its own, without
  # the standard input. `label` names it in the report (by default, the
  # command).
  def spawn(env, *command, label: Shellwords.join(command), **)
    FileUtils.mkdir_p(@running_dir)
    pid = Process.spawn(env.merge(RUNNING_DIR_VARIABLE => @running_dir), [command[0], command[0]], *command.drop(1),
                        in: File::NULL, **, pgroup: true)
    @labels[pid] = label
    @waiting << pid
    pid
  end

  # Waits for the processes spawned since the last wait, while it watches
  # their memory; returns their statuses, in the order of their spawn. When
  # the memory of a process passes the limit, the groups are killed
  # (`killed?`). The processes left in a group after the process spawned ends
  # are killed too.
  def wait
    pids = @waiting.dup
    @waiting.clear
    queue = Thread::Queue.new
    pids.each do |pid|
      Thread.new do
        queue << Process.wait2(pid)
      rescue Errno::ECHILD
        queue << [pid, nil]
      end
    end
    statuses = {}
    until statuses.size == pids.size
      pid, status = queue.pop(timeout: INTERVAL)
      if pid
        statuses[pid] = status
        kill_group(pid)
      end
      watch(pids - statuses.keys) unless killed?
    end
    statuses.values_at(*pids)
  ensure
    # Interrupted (as by Ctrl-C, which the groups of the tests do not receive):
    # the processes do not outlive the watchdog.
    (pids - statuses.keys).each { kill_group(it) } if pids && statuses
    FileUtils.rm_rf(@running_dir)
  end

  def killed? = !@report.nil?

  # Why the processes were killed, or the peaks of their memory (nil when the
  # memory is not watched).
  def report
    return @report if killed?

    size = self.class.method(:format_size)
    @sampler && "The peak of the memory of the tests: #{size.call(@peak)} in a process, " \
                "#{size.call(@total_peak)} in all (the limit of a process: #{size.call(@limit)}, #{VARIABLE})."
  end

  private

  def watch(pgids)
    return unless @sampler && !pgids.empty?

    memory = @sampler.sample(pgids)
    pid, (pgid, bytes) = memory.max_by { |_, (_, b)| b }
    return unless pid

    @peak = bytes if bytes > @peak
    total = memory.sum { |_, (_, b)| b }
    @total_peak = total if total > @total_peak
    return if bytes <= @limit

    pgids.each { kill_group(it) }
    group = memory.sum { |_, (g, b)| g == pgid ? b : 0 }
    @report = over_limit_report(pid, bytes, pgid, group)
  end

  def kill_group(pgid)
    Process.kill(:KILL, -pgid)
  rescue Errno::ESRCH, Errno::EPERM
    nil
  end

  def over_limit_report(pid, bytes, pgid, group)
    size = self.class.method(:format_size)
    running = begin
      File.foreach(File.join(@running_dir, pid.to_s)).first&.chomp
    rescue SystemCallError
      nil
    end
    <<~REPORT.chomp
      A process of the tests passed the limit of memory of #{size.call(@limit)} (#{VARIABLE}), and the tests were killed.
        the process: #{size.call(bytes)}, PID #{pid}#{", in the test #{running}" if running && !running.empty?}
        its process group: #{size.call(group)}, #{@labels.fetch(pgid)}
    REPORT
  end
end
