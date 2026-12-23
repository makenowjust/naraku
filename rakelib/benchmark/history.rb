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
        lines.push("![Time ratio of each group by run](#{RATIO_CHART})", '',
                   'Each point is a run, from oldest to newest, on one scale for all groups. Above the line is slower than the base, and below is faster.', '')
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

    # The ratios are of pairs on one machine, so unlike the times, those of runs in different environments are comparable.
    def ratio_chart(results)
      rows = NarakuBenchmark.groups(results).sort.filter_map do |group, cases|
        next unless NarakuBenchmark.group_ratio(cases)

        [group, @runs.values.map { |run| NarakuBenchmark.group_ratio(NarakuBenchmark.groups(run[:results]).fetch(group, [])) }]
      end
      limit = [rows.flat_map(&:last).compact.map { Math.log(it).abs }.max, Math.log(1.1)].max
      height = 48 + (rows.size * 48)
      svg = [%(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 #{height}" width="1000" height="#{height}">),
             '<title>Time ratio of each group by run</title>',
             '<rect width="100%" height="100%" rx="10" fill="#101c2c"/>',
             '<g font-family="monospace" font-size="16" fill="#edf3fa">',
             '<g fill="#a8bdd6" font-size="14"><text x="20" y="30">GROUP</text><text x="260" y="30">TIME RATIO  →</text>',
             '<text x="975" y="30" text-anchor="end">LATEST</text></g>']
      rows.each_with_index do |(group, ratios), i|
        svg << %(<g transform="translate(0 #{48 + (i * 48)})"><path d="M16 0H984" stroke="#2b3c50"/>)
        svg << %(<text x="20" y="29">#{group}</text>#{ratio_line(ratios, limit)})
        svg << %(<text x="975" y="29" text-anchor="end">#{NarakuBenchmark.time_ratio(ratios.last)}</text></g>)
      end
      svg.push('</g></svg>').join("\n")
    end

    def ratio_line(ratios, limit)
      points = ratios.each_with_index.map do |ratio, i|
        next unless ratio

        x = ratios.size == 1 ? 860 : 260 + ((600.0 * i) / (ratios.size - 1))
        [x.round(1), (24 - (9 * Math.log(ratio) / limit)).round(1), ratio]
      end
      paths = ['<path d="M260 24H860" stroke="#465b72"/>']
      points.slice_when { |a, b| a.nil? || b.nil? }.each do |segment|
        next unless segment.first

        paths << %(<polyline points="#{segment.map { |x, y,| "#{x},#{y}" }.join(' ')}" stroke="#79c6ff" stroke-width="2" fill="none"/>)
      end
      points.compact.each do |x, y, ratio|
        color = if ratio >= 1.05 then '#ffcd74'
                elsif ratio <= 0.95 then '#5fe2bc'
                else '#79c6ff'
                end
        paths << %(<circle cx="#{x}" cy="#{y}" r="4" fill="#{color}" stroke="#101c2c" stroke-width="2"/>)
      end
      x, y, ratio = points.compact.max_by { |_, _, r| Math.log(r).abs }
      if (ratio - 1).abs >= 0.05
        label = NarakuBenchmark.time_ratio(ratio)
        paths << %(<text x="#{x}" y="#{ratio > 1 ? y - 6 : y + 12}" text-anchor="middle" font-size="11" fill="#a8bdd6">#{label}</text>)
      end
      paths.join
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
