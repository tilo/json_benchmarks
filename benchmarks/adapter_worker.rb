#!/usr/bin/env ruby
# frozen_string_literal: true
#
# benchmarks/adapter_worker.rb — Time ONE adapter, in its own fresh process.
#
# run_all.rb spawns this once per non-smarter_json adapter so that every parser
# is measured the same way smarter_json already is: a freshly started, lean
# process with only that one parser loaded, using the shared Measure.run loop.
# That symmetry is what makes the cross-parser numbers apples-to-apples.
#
# Input: a single ARGV path to a Marshal-dumped config (Marshal so per-file
# option hashes keep their symbol keys):
#   { adapter_key:, warmup:, iterations:, output_path:,
#     files: [ { path:, filename:, bytes:, opts: }, ... ] }
#
# Output (JSON at output_path): { "available" => bool, "timings" => { filename => [samples] } }

require "json"

root = File.expand_path("..", __dir__)
$LOAD_PATH.unshift(root) unless $LOAD_PATH.include?(root)

require_relative "../tools/measure"
require_relative "../tools/adapter_specs"
require_relative "progress"

config      = Marshal.load(File.binread(ARGV.fetch(0)))
adapter_key = config.fetch(:adapter_key)
warmup      = config.fetch(:warmup)
iterations  = config.fetch(:iterations)
files       = config.fetch(:files)
output_path = config.fetch(:output_path)

adapter = AdapterSpecs.build(adapter_key)

# The gem may be absent in this environment; report it and let the parent record
# the adapter as unavailable rather than erroring the whole run.
unless adapter.available?
  File.write(output_path, JSON.generate("available" => false, "timings" => {}))
  exit 0
end

timings       = {}
per_file_iter = warmup + iterations

files.each_with_index do |f, i|
  filename = f.fetch(:filename)
  opts     = f.fetch(:opts, {})
  content  = File.read(f.fetch(:path), encoding: "UTF-8")
  bytes    = f.fetch(:bytes) { content.bytesize }
  size_str = "#{(bytes / 1024.0 / 1024).round(2)} MB"

  progress = BenchmarkProgress.new(
    file_index: i + 1, total_files: files.size, filename: filename,
    size: size_str, total_iterations: per_file_iter, label: "  #{adapter.label}"
  )
  progress.start
  begin
    timings[filename] = Measure.run(warmup: warmup, iterations: iterations, on_tick: progress.method(:tick)) do
      adapter.call(content, **opts)
    end
  rescue StandardError => e
    timings[filename] = []
    msg = e.message.to_s.gsub(/\s+/, " ").strip[0, 100]
    $stderr.puts "\n    ERROR #{adapter_key} on #{filename}: #{e.class}: #{msg}"
  end
  progress.done
end

File.write(output_path, JSON.generate("available" => true, "timings" => timings))
