# frozen_string_literal: true

# Instrument the generated host API in a separate build. Sample durations
# sparsely because a clock read can cost more than an array access.
class HostProfile
  PERIOD = 127

  def write(out, functions)
    out.puts <<~C
      #include <time.h>
      static uint64_t calls[#{functions.size}], samples[#{functions.size}], elapsed[#{functions.size}];
      static uint64_t now_ns(void) {
        struct timespec ts;
        clock_gettime(CLOCK_MONOTONIC, &ts);
        return (uint64_t)ts.tv_sec * 1000000000 + ts.tv_nsec;
      }
    C
    functions.each_value.with_index do |function, i|
      signature = function.signature
      body = function.body
      result = signature.split.first
      assignment = result == 'void' ? '' : "#{result} value = "
      fast = result == 'void' ? "#{body}; return;" : "#{body};"
      out.puts <<~C
        #{signature} {
          if (++calls[#{i}] > 256 && calls[#{i}] % #{PERIOD} != 1) { #{fast} }
          uint64_t start = now_ns();
          #{assignment}#{body.delete_prefix('return ')};
          elapsed[#{i}] += now_ns() - start;
          samples[#{i}]++;
          #{'return value;' unless result == 'void'}
        }
      C
    end
    out.puts 'static VALUE host_stats(VALUE self) {', 'VALUE stats = rb_hash_new();'
    functions.each_with_index do |(name, function), i|
      kind = function.operation == :call ? 'dispatch' : function.operation.to_s
      out.puts <<~C
        if (calls[#{i}]) rb_hash_aset(stats, rb_str_new_cstr("#{name}"),
          rb_ary_new_from_args(4, rb_str_new_cstr("#{kind}"), ULL2NUM(calls[#{i}]),
            ULL2NUM(samples[#{i}]), ULL2NUM(elapsed[#{i}])));
      C
    end
    out.puts <<~C
        memset(calls, 0, sizeof(calls));
        memset(samples, 0, sizeof(samples));
        memset(elapsed, 0, sizeof(elapsed));
        return stats;
      }
      void oc_profile_init(VALUE mod) {
        rb_define_singleton_method(mod, "host_stats", host_stats, 0);
      }
    C
  end

  def run(rom)
    nes = Optcarrot::NES.new(['--headless', rom])
    nes.reset
    120.times { nes.step }
    Optcarrot.host_stats
    frames = 60
    frames.times { nes.step }
    stats = Optcarrot.host_stats
    puts "checksum #{nes.ppu.output_pixels.pack('C*').sum}"
    stats.group_by { |_, (kind, *)| kind }.each do |kind, rows|
      total = rows.sum { |_, (_, count, *)| count }
      puts format('%s %.1f calls/frame', kind, total.fdiv(frames))
      puts '         calls/frame    inclusive ms/frame   function'
      times = rows.map do |name, (_, count, samples, elapsed)|
        [elapsed.fdiv(samples) * count / frames / 1e6, count.fdiv(frames), name]
      end
      times.max(15).each { |ms, calls, name| puts format('%20.1f %21.3f   %s', calls, ms, name) }
    end
  ensure
    nes&.dispose
  end
end
