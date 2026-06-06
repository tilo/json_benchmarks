#!/usr/bin/env ruby
# frozen_string_literal: true
#
# tools/json_profile.rb — structural profiler for a JSON file.
#
# Reports the metrics that explain why a file parses fast or slow: byte size,
# encoding, maximum nesting depth, and counts of each node type (objects,
# arrays, strings, numbers, booleans, nulls) plus total/unique object keys and
# the longest string. Useful for understanding what each benchmark file
# stresses in a parser.
#
# Usage:
#   ruby tools/json_profile.rb data_files/twitter.json

require "json"

path = ARGV[0]
unless path && File.exist?(path)
  warn "Usage: ruby tools/json_profile.rb path/to/file.json"
  exit 1
end

content = File.read(path, encoding: "UTF-8")
data    = JSON.parse(content)

stats = Hash.new(0)
stats_depth = 0
total_keys  = 0
unique_keys = {}
longest_str = 0

walk = lambda do |node, depth|
  stats_depth = depth if depth > stats_depth
  case node
  when Hash
    stats[:objects] += 1
    node.each do |k, v|
      total_keys += 1
      unique_keys[k] = true
      walk.call(v, depth + 1)
    end
  when Array
    stats[:arrays] += 1
    node.each { |v| walk.call(v, depth + 1) }
  when String
    stats[:strings] += 1
    longest_str = node.length if node.length > longest_str
  when Integer
    stats[:integers] += 1
  when Float
    stats[:floats] += 1
  when true, false
    stats[:booleans] += 1
  when nil
    stats[:nulls] += 1
  end
end
walk.call(data, 0)

def human_size(bytes)
  units = %w[B KB MB GB]
  size  = bytes.to_f
  idx   = 0
  while size >= 1024 && idx < units.size - 1
    size /= 1024
    idx += 1
  end
  idx.zero? ? "#{bytes} B" : format("%.1f %s", size, units[idx])
end

total_nodes = stats.values.sum

puts "File:           #{File.basename(path)}"
puts "Size:           #{human_size(content.bytesize)} (#{content.bytesize} bytes)"
puts "Encoding:       #{content.encoding} (valid: #{content.valid_encoding?})"
puts "Top-level type: #{data.class}"
puts "Max depth:      #{stats_depth}"
puts "Total nodes:    #{total_nodes}"
puts "  objects:      #{stats[:objects]}"
puts "  arrays:       #{stats[:arrays]}"
puts "  strings:      #{stats[:strings]}  (longest: #{longest_str} chars)"
puts "  integers:     #{stats[:integers]}"
puts "  floats:       #{stats[:floats]}"
puts "  booleans:     #{stats[:booleans]}"
puts "  nulls:        #{stats[:nulls]}"
puts "Object keys:    #{total_keys} total, #{unique_keys.size} unique"
