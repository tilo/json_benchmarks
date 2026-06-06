#!/usr/bin/env ruby
# frozen_string_literal: true
#
# tools/compare_versions.rb — Generate an apples-to-apples cross-version
# comparison JSON.
#
# Reads results/<timestamp>_ruby<X.Y.Z>.raw.json files (newest first), filters
# to runs where ALL requested versions were freshly measured (cached_versions
# doesn't include them), then for each cell:
#
#   1. Within each run: apply stats_method to the 40-sample array.
#   2. Across N matching runs: aggregate (median 3+, mean 2, identity 1).
#
# The same stats method is applied to every cell — including non-SmarterJSON
# adapters (Oj, JSON, Yajl) sourced from `results` — so the comparison is
# truly apples-to-apples.
#
# Output: results/<timestamp>_ruby<X.Y.Z>_<stats>.comparison.json
#
# Usage:
#   ruby tools/compare_versions.rb <stats_method> <version1> [<version2>...]
#   N=5 ruby tools/compare_versions.rb p10 1.1.0 1.2.0

require "json"
require "rubygems"
require "time"
require_relative "merge_helpers"

VALID_METHODS = %w[min p5 p10 median best_window5].freeze

if ARGV.size < 2
  warn "Usage: ruby tools/compare_versions.rb <stats_method> <version1> [<version2>...]"
  warn "Example: ruby tools/compare_versions.rb p10 1.1.0 1.2.0"
  warn "Stats methods: #{VALID_METHODS.join(', ')}"
  exit 1
end

stats_method = ARGV[0]
versions     = ARGV[1..-1]

unless VALID_METHODS.include?(stats_method)
  warn "ERROR: invalid stats_method #{stats_method.inspect}; must be one of: #{VALID_METHODS.join(', ')}"
  exit 1
end

invalid = versions.reject { |v| v.match?(/\A\d+\.\d+\.\d+(\.\w+)?\z/) }
if invalid.any?
  warn "ERROR: invalid version format: #{invalid.join(', ')}"
  exit 1
end

method_sym = stats_method.to_sym
n_cap      = ENV["N"]&.to_i

root     = File.expand_path("..", __dir__)
scan_dir = File.join(root, "results")
out_dir  = scan_dir

unless Dir.exist?(scan_dir)
  warn "ERROR: scan dir not found: #{scan_dir}"
  exit 1
end

candidates = Dir.glob(File.join(scan_dir, "202*.raw.json"))
                .reject { |f| File.symlink?(f) }
                .sort
                .reverse

parsed = {}
candidates.each do |path|
  begin
    parsed[path] = JSON.parse(File.read(path))
  rescue JSON::ParserError => e
    warn "WARNING: could not parse #{File.basename(path)}: #{e.message}"
  end
end

version_sources = {}   # version => [[path, data], ...] newest-first
versions.each do |version|
  found = parsed.select do |_, data|
    cached = data["cached_versions"] || []
    vt     = data["version_timings"] || {}
    !cached.include?(version) && vt[version].is_a?(Hash) && !vt[version].empty?
  end.to_a
  found = found.first(n_cap) if n_cap
  version_sources[version] = found
end

missing = version_sources.select { |_, srcs| srcs.empty? }.keys
if missing.any?
  warn "ERROR: no fresh raw runs found for: #{missing.join(', ')}"
  exit 1
end

source_signatures = version_sources.transform_values { |srcs| srcs.map { |p, _| File.basename(p) }.sort }
all_same_sources  = source_signatures.values.uniq.size == 1

puts "Comparing #{versions.size} version(s), stats_method=#{stats_method}"
if all_same_sources
  puts "Same-session source for all versions (apples-to-apples):"
  source_signatures.values.first.each { |b| puts "  - #{b}" }
else
  puts "WARNING: cross-session comparison — versions sourced from different runs."
  puts "Per-version sources:"
  versions.each do |version|
    srcs = version_sources[version].map { |p, _| File.basename(p) }
    puts "  #{version}:"
    srcs.each { |b| puts "    - #{b}" }
  end
end

# ── Aggregate version_timings per (version, filename, c|rb) ──────────────────

version_timings_out = {}
versions.each do |version|
  per_cell = Hash.new { |h, fn| h[fn] = { "c" => [], "rb" => [] } }
  version_sources[version].each do |_, data|
    timings = data.dig("version_timings", version) || {}
    timings.each do |filename, cell|
      %w[c rb].each do |path|
        v = MergeHelpers.cell_value(cell, path, method: method_sym)
        per_cell[filename][path] << v if v && v > 0
      end
    end
  end
  out = {}
  per_cell.each do |filename, paths|
    cell = {}
    %w[c rb].each do |path|
      agg = MergeHelpers.aggregate(paths[path])
      cell[path] = agg if agg
    end
    out[filename] = cell unless cell.empty?
  end
  version_timings_out[version] = out
end

union_paths = version_sources.values.flat_map { |srcs| srcs.map(&:first) }.uniq
matching = union_paths.map { |p| [p, parsed[p]] }

# ── Aggregate non-SmarterJSON adapter results across runs ───────────────────────

adapter_samples = Hash.new { |h, fn| h[fn] = Hash.new { |hh, an| hh[an] = [] } }
adapter_bytes   = {}

matching.each do |_, data|
  (data["results"] || {}).each do |filename, file_data|
    adapter_bytes[filename] ||= file_data["_bytes"]
    file_data.each do |adapter_name, cell|
      next if adapter_name == "_bytes"
      next if adapter_name.start_with?("SmarterJSON.")  # already in version_timings
      v = MergeHelpers.cell_value(cell, "time", method: method_sym)
      adapter_samples[filename][adapter_name] << v if v && v > 0
    end
  end
end

results_out = {}
all_filenames = version_timings_out.values.flat_map(&:keys).uniq
all_filenames.each do |filename|
  entry = { "_bytes" => adapter_bytes[filename] }
  (adapter_samples[filename] || {}).each do |adapter_name, vals|
    agg = MergeHelpers.aggregate(vals)
    bytes = adapter_bytes[filename]
    entry[adapter_name] = { "time" => agg, "bytes_per_sec" => (agg && bytes ? bytes / agg : nil) } if agg
  end
  results_out[filename] = entry
end

# ── Write output ─────────────────────────────────────────────────────────────

primary = matching.first[1]
max_runs = version_sources.values.map(&:size).max

cpus_seen = matching.map { |_, data| data["cpu"] }.compact.uniq
if cpus_seen.size > 1
  warn "WARNING: comparison mixes runs from different CPUs: #{cpus_seen.join(', ')} — numbers are not directly comparable"
end

output = {
  "ruby"            => primary["ruby"],
  "platform"        => primary["platform"],
  "cpu"             => cpus_seen.size == 1 ? cpus_seen.first : cpus_seen,
  "oj"              => primary["oj"],
  "json"            => primary["json"],
  "yajl"            => primary["yajl"],
  "stats_method"    => stats_method,
  "across_runs"     => max_runs >= 3 ? "median" : (max_runs == 2 ? "mean" : "single"),
  "same_session"    => all_same_sources,
  "warmup"          => primary["warmup"],
  "iterations"      => primary["iterations"],
  "versions"        => versions,
  "version_sources" => version_sources.transform_values { |srcs|
    srcs.map { |path, data| { "source" => File.basename(path), "timestamp" => data["timestamp"] } }
  },
  "merged_from"     => matching.map { |path, data| { "source" => File.basename(path), "timestamp" => data["timestamp"] } },
  "version_timings" => version_timings_out,
  "adapter_labels"  => primary["adapter_labels"] || {},
  "results"         => results_out
}

ts       = Time.now.strftime("%Y-%m-%d_%H%M")
ruby_tag = "ruby#{primary["ruby"] || RUBY_VERSION}"
out_name = "#{ts}_#{ruby_tag}_#{stats_method}.comparison.json"
out_path = File.join(out_dir, out_name)
File.write(out_path, JSON.pretty_generate(output))
puts "  -> #{out_path}"
