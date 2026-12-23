# frozen_string_literal: true

require 'fileutils'
require_relative 'run'

module NarakuBenchmark
  class History
    LIMIT = 30
    RATIO_CHART = 'charts/time-ratio.svg'

    def initialize(directory, repository)
      @directory = directory
      @url = "https://github.com/#{repository}"
    end

    def record(data, number)
      results = data.fetch(:results)
      valid = results.values.all? do |r|
        head_only = data[:base_error] || r[:base_error]
        r.dig(:median_ns, :head) && (head_only ? !r[:ratio] && !r[:median_ns][:base] : r[:ratio] && r[:median_ns][:base])
      end
      raise 'Expected benchmark results' unless data[:base] && !results.empty? && valid

      FileUtils.mkdir_p(File.join(@directory, 'results'))
      FileUtils.mkdir_p(File.join(@directory, 'charts'))
      name = format('%010d', Integer(number))
      File.write(File.join(@directory, 'results', "#{name}.json"), "#{JSON.pretty_generate(data)}\n")
      render
    end

    def self.read(path)
      data = JSON.parse(File.read(path), symbolize_names: true)
      data[:results] = data.fetch(:results).transform_keys(&:to_s)
      data
    end

    def links(run)
      base = run.fetch(:base)
      head = run.fetch(:head)
      return "[#{head[0, 9]}](#{@url}/commit/#{head}) (head only)" if run[:base_error]

      "[#{base[0, 9]} → #{head[0, 9]}](#{@url}/compare/#{base}...#{head})"
    end

    def render
      files = Dir.glob(File.join(@directory, 'results', '*.json')).last(LIMIT)
      @runs = files.to_h { |path| [File.basename(path, '.json'), History.read(path)] }
      name, @latest = @runs.to_a.last
      results = @latest.fetch(:results)
      report = NarakuBenchmark.report(results, base_error: @latest[:base_error])
      File.write(File.join(@directory, 'report.md'), "#{links(@latest)}\n\n#{report}")
      lines = ['# Naraku benchmarks', '', "#{links(@latest)} · [Report](report.md) · [JSON](results/#{name}.json)", '']
      if @latest[:base_error]
        lines << NarakuBenchmark.comparison_warning(@latest[:base_error])
      else
        failed = results.count { |_, r| r[:base_error] }
        lines.push(NarakuBenchmark.case_warning(failed, results.size), '') if failed.positive?
        regressions = results.count { |_, r| r[:status] == 'regression' }
        lines.push("**#{results.size - failed} cases compared · #{regressions} flagged for time regression**", '',
                   'Time ratio = head / base. Base = 1.000. Lower is faster. Each group shows the geometric mean of its case ratios.', '')
        File.write(File.join(@directory, RATIO_CHART), ratio_chart(results))
        lines.push("![Cumulative time ratio of each group](#{RATIO_CHART})", '',
                   'Each line multiplies the time ratios of the runs from oldest to newest, on one scale for all groups. Up is slower.',
                   'The number at its end is the total, and "vs best" is relative to the lowest point.',
                   'A line starts again from 1.000 after a missing run or base.', '')
        lines.concat(NarakuBenchmark.group_summary(results) { |group| "[#{group}](#{chart_path(group)})" })
      end
      lines.push('', '## Measurements by case', '',
                 'Each row runs from oldest to newest, on its own scale from zero.',
                 'Times are medians. Heap is the peak increase in live bytes during the first operation.', '')
      groups = NarakuBenchmark.groups(results).sort
      lines.concat(case_charts('Time', groups, :median_ns))
      lines.concat(case_charts('Peak heap', groups.select { |_, rows| rows.first.last[:peak_bytes] }, :peak_bytes))
      lines.push('## Recent runs', '', '| Measured (UTC) | Comparison | CPU | JSON |', '|---|---|---|---|')
      @runs.reverse_each do |key, run|
        date = run.fetch(:measured_at).tr('T', ' ').delete_suffix('Z')
        lines << "| #{date} | #{links(run)} | #{run[:cpu]} | [JSON](results/#{key}.json) |"
      end
      File.write(File.join(@directory, 'README.md'), "#{lines.join("\n")}\n")
    end

    def case_charts(title, groups, metric)
      return [] if groups.empty?

      lines = ["### #{title}", '']
      groups.each do |group, rows|
        path = chart_path(group, metric)
        File.write(File.join(@directory, path), chart(group, rows, metric))
        lines.push("<details><summary>#{group}</summary>", '', "![#{title} of #{group}](#{path})", '', '</details>', '')
      end
      lines
    end

    def series(name, current, metric = :median_ns)
      values = []
      previous = nil
      @runs.each_value do |run|
        result = run[:results][name]
        compatible = result && result[:fingerprint] == current[:fingerprint] &&
                     %i[driver build_rules platform cpu compiler].all? { |key| run[key] == @latest[key] }
        compatible &&= result[:peak_bytes] && run[:memory_driver] == @latest[:memory_driver] if metric == :peak_bytes
        if compatible
          head_only = run[:base_error] || result[:base_error]
          values << nil if previous && (head_only || previous != run[:base])
          values << result[metric][:base] unless head_only || previous == run[:base]
          values << result[metric][:head]
          previous = run[:head]
        else
          values << nil
          previous = nil
        end
      end
      values
    end

    def chart_path(group, metric = :median_ns)
      raise "Invalid group #{group}" unless group.match?(%r{\A[a-z0-9-]+/[a-z0-9-]+\z})

      "charts/#{group.tr('/', '-')}#{'-heap' if metric == :peak_bytes}.svg"
    end

    # The products of the time ratios by the position of the run. The ratios are of pairs on one machine, so unlike the times,
    # they go on over runs in different environments. A missing run or base starts another segment.
    def cumulative_ratios(group)
      segments = []
      previous = nil
      @runs.each_value.with_index do |run, i|
        ratio = NarakuBenchmark.group_ratio(NarakuBenchmark.groups(run[:results]).fetch(group, []))
        if ratio
          segments << [[i, 1.0]] unless previous == run[:base]
          segments.last << [i + 1, segments.last.last.last * ratio]
        end
        previous = ratio && run[:head]
      end
      segments
    end

    def ratio_chart(results)
      rows = NarakuBenchmark.groups(results).sort.filter_map do |group, cases|
        [group, cumulative_ratios(group)] if NarakuBenchmark.group_ratio(cases)
      end
      limit = [rows.flat_map { |_, segments| segments.flatten(1).map { |_, value| Math.log(value).abs } }.max, Math.log(1.1)].max
      height = 48 + (rows.size * 48)
      svg = [%(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 #{height}" width="1000" height="#{height}">),
             '<title>Cumulative time ratio of each group</title>',
             '<rect width="100%" height="100%" rx="10" fill="#101c2c"/>',
             '<g font-family="monospace" font-size="16" fill="#edf3fa">',
             '<g fill="#a8bdd6" font-size="14"><text x="20" y="30">GROUP</text><text x="260" y="30">CUMULATIVE TIME RATIO  →</text>',
             '<text x="975" y="30" text-anchor="end">VS BEST</text></g>']
      rows.each_with_index do |(group, segments), i|
        values = segments.last.map(&:last)
        best = values.last / values.min
        svg << %(<g transform="translate(0 #{48 + (i * 48)})"><path d="M16 0H984" stroke="#2b3c50"/>)
        svg << %(<text x="20" y="29">#{group}</text>#{ratio_line(segments, limit)})
        svg << %(<text x="975" y="29" text-anchor="end" fill="#{best >= 1.05 ? '#ffcd74' : '#edf3fa'}">#{NarakuBenchmark.time_ratio(best)}</text></g>)
      end
      svg.push('</g></svg>').join("\n")
    end

    def ratio_line(segments, limit)
      paths = ['<path d="M260 24H840" stroke="#465b72"/>']
      circles = []
      x = y = nil
      segments.each do |segment|
        points = segment.map do |position, value|
          x = (260 + (580.0 * position / @runs.size)).round(1)
          y = (24 - (15 * Math.log(value) / limit)).round(1)
          "#{x},#{y}"
        end
        paths << %(<polyline points="#{points.join(' ')}" stroke="#79c6ff" stroke-width="2" fill="none"/>)
        segment.each_cons(2).zip(points.drop(1)) do |((_, before), (_, after)), point|
          color = if after / before >= 1.05 then '#ffcd74'
                  elsif after / before <= 0.95 then '#5fe2bc'
                  else '#79c6ff'
                  end
          cx, cy = point.split(',')
          circles << %(<circle cx="#{cx}" cy="#{cy}" r="4" fill="#{color}" stroke="#101c2c" stroke-width="2"/>)
        end
      end
      label = NarakuBenchmark.time_ratio(segments.last.last.last)
      [*paths, *circles, %(<text x="#{x + 10}" y="#{y + 4}" font-size="12" fill="#a8bdd6">#{label}</text>)].join
    end

    def chart(group, rows, metric = :median_ns)
      memory = metric == :peak_bytes
      label = memory ? 'PEAK HEAP' : 'TIME'
      height = 48 + (rows.size * 62)
      svg = [%(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 #{height}" width="1000" height="#{height}">),
             %(<title>#{group} · #{label} per operation</title>),
             '<rect width="100%" height="100%" rx="10" fill="#101c2c"/>',
             '<g font-family="monospace" font-size="16" fill="#edf3fa">',
             %(<g fill="#a8bdd6" font-size="14"><text x="20" y="30">CASE</text><text x="360" y="30">#{label}  →</text>),
             '<g text-anchor="end"><text x="690" y="30">BASE</text><text x="837" y="30">HEAD</text><text x="975" y="30">RATIO</text></g></g>']
      rows.each_with_index do |(name, result), i|
        y = 48 + (i * 62)
        if memory
          values = result[metric].transform_values { "#{it} B" }
          ratio = result[:ratio] ? NarakuBenchmark.peak_ratio(result[metric]) : '—'
          color = '#edf3fa'
        else
          values = NarakuBenchmark.times(result[metric])
          ratio = result[:ratio] ? NarakuBenchmark.time_ratio(result[:ratio]) : '—'
          color = { 'regression' => '#ff9789', 'faster' => '#5fe2bc', 'slower' => '#ffcd74' }.fetch(result[:status], '#edf3fa')
        end
        svg << %(<g transform="translate(0 #{y})"><path d="M16 0H984" stroke="#2b3c50"/>)
        svg << %(<text x="20" y="37">#{name.delete_prefix("#{group}/")}</text>)
        svg << sparkline(series(name, result, metric))
        svg << %(<g text-anchor="end"><text x="690" y="37">#{values.fetch(:base, '—')}</text><text x="837" y="37">#{values[:head]}</text>)
        svg << %(<text x="975" y="37" fill="#{color}">#{ratio}</text></g></g>)
      end
      svg.push('</g></svg>').join("\n")
    end

    def sparkline(values)
      maximum = [values.compact.max, 1].max
      points = values.each_with_index.map do |value, i|
        next unless value

        x = values.size == 1 ? 540 : 360 + ((180.0 * i) / (values.size - 1))
        format('%.1f,%.1f', x, 50 - (38 * value / maximum.to_f))
      end
      paths = points.slice_when { |a, b| a.nil? || b.nil? }.filter_map do |segment|
        next unless segment.first

        %(<polyline points="#{segment.join(' ')}" stroke="#79c6ff" stroke-width="2.5" fill="none"/>)
      end
      paths << '<path d="M360 50H540" stroke="#465b72"/>'
      paths << %(<circle cx="540" cy="#{points.last.split(',').last}" r="4" fill="#79c6ff"/>)
      paths.join
    end
  end
end
