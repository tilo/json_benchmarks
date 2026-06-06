#!/usr/bin/env ruby
# frozen_string_literal: true
#
# tools/slice_ndjson.rb — Cut a smaller sample out of a large NDJSON source file.
#
# The full github_events.ndjson (~5 GB, one JSON object per line) is the source;
# this tool slices the first N lines and writes either NDJSON or a JSON array.
#
# Usage:
#   ruby tools/slice_ndjson.rb SOURCE.ndjson LINES [--array] [-o OUT]
#
# Examples:
#   ruby tools/slice_ndjson.rb data_files/github_events.ndjson 20000
#       -> data_files/github_events_20000.ndjson           (NDJSON, 20k events)
#   ruby tools/slice_ndjson.rb data_files/github_events.ndjson 20000 --array
#       -> data_files/github_events_20000.json             (one JSON array)
#
# Reads/writes line-by-line, so it never loads the whole source into memory.

source = ARGV[0]
lines  = ARGV[1]&.to_i
array  = ARGV.include?("--array")
out    = (idx = ARGV.index("-o")) ? ARGV[idx + 1] : nil

abort "Usage: ruby tools/slice_ndjson.rb SOURCE.ndjson LINES [--array] [-o OUT]" if source.nil? || lines.nil? || lines <= 0
abort "Source not found: #{source}" unless File.exist?(source)

unless out
  dir  = File.dirname(source)
  base = File.basename(source, ".*").sub(/_\d+$/, "")
  out  = File.join(dir, "#{base}_#{lines}#{array ? '.json' : '.ndjson'}")
end

written = 0
File.open(out, "w") do |w|
  w.print("[") if array
  File.foreach(source).with_index do |line, i|
    break if i >= lines
    line = line.chomp
    next if line.empty?
    w.print(",") if array && written.positive?
    w.print(line)
    w.print("\n") unless array
    written += 1
  end
  w.print("]") if array
end

puts "Wrote #{out} — #{written} events, #{File.size(out)} bytes (#{format('%.1f', File.size(out) / 1048576.0)} MB)"
