#!/usr/bin/env ruby
# frozen_string_literal: true
#
# benchmarks/compare_parsers.rb — quick in-process cross-parser comparison.
#
# A lightweight standalone alternative to the full run_all.rb pipeline: runs
# every available in-process adapter (and SmarterJSON in-process) against all
# data_files/ and prints a single throughput table to STDOUT. No version
# isolation, no caching, no JSON output — just a fast sanity check.
#
# Usage:
#   ruby benchmarks/compare_parsers.rb
#   bundle exec ruby benchmarks/compare_parsers.rb

require "benchmark"

root = File.expand_path("..", __dir__)
$LOAD_PATH.unshift(root)

smarter_lib = File.expand_path("../smarter_json/lib", root)
$LOAD_PATH.unshift(smarter_lib) if Dir.exist?(smarter_lib) && !$LOAD_PATH.include?(smarter_lib)

require_relative "../config/benchmark"
require_relative "../tools/merge_helpers"

require "adapters/smarter_json/default"
require "adapters/smarter_json/ruby_path"
require "adapters/oj/default"
require "adapters/oj/strict"
require "adapters/oj/compat"
require "adapters/json/stdlib"
require "adapters/yajl/yajl"

ADAPTERS = [
  Adapters::SmarterJSONAdapter::Default.new,
  Adapters::SmarterJSONAdapter::RubyPath.new,
  Adapters::Oj::Default.new,
  Adapters::Oj::Strict.new,
  Adapters::Oj::Compat.new,
  Adapters::JSONAdapter::Stdlib.new,
  Adapters::Yajl::Parser.new,
].select(&:available?)

WARMUP     = BenchmarkConfig::WARMUP
ITERATIONS = BenchmarkConfig::ITERATIONS

files = Dir[File.join(root, "data_files", "*.json")].sort
if files.empty?
  warn "No JSON files in data_files/. Run 'rake install' first."
  exit 1
end

printf "%-22s %10s", "File", "Size"
ADAPTERS.each { |a| printf " %14s", a.label }
puts

files.each do |fp|
  content = File.read(fp, encoding: "UTF-8")
  bytes   = content.bytesize
  printf "%-22s %9.1fM", File.basename(fp), bytes / 1024.0 / 1024
  ADAPTERS.each do |adapter|
    WARMUP.times { adapter.call(content) }
    samples = ITERATIONS.times.map do
      GC.start; GC.compact rescue nil
      Benchmark.realtime { adapter.call(content) }
    end
    t = MergeHelpers.within_run_stat(samples)
    printf " %12.1f/s", bytes / t / (1024.0 * 1024)
  end
  puts
end

puts
puts "Throughput in MB/s (p10 of #{ITERATIONS}, #{WARMUP} warmup). Higher is better."
