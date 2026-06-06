#!/usr/bin/env ruby
# frozen_string_literal: true
#
# tools/gen_lenient.rb — Generate JSON5 and JSONC files written to data_files/.
#
# These exercise SmarterJSON's lenient features, which the strict parsers (Oj,
# stdlib JSON, yajl) cannot read at all — so in the benchmark they are SmarterJSON
# (and the json5 gem, if installed) vs N/A for everyone else.
#
#   config.json5 — unquoted keys, single-quoted strings, trailing commas, hex,
#                  and line/block comments interspersed throughout.
#   config.jsonc — standard JSON plus line/block comments only (like tsconfig).
#
# Same record shape in both, so JSON5 vs JSONC isolates "lenient syntax" from
# "comments only". Size tunable via COUNT (default ~40 MB each).
#
# Usage: ruby tools/gen_lenient.rb [json5|jsonc|all]

require "json"

DIR   = File.expand_path("../data_files", __dir__)
which = ARGV[0] || "all"
COUNT = Integer(ENV.fetch("COUNT", "180000"))

NAMES = %w[alpha bravo charlie delta echo foxtrot golf hotel india juliet]

def gen_json5
  path = File.join(DIR, "config.json5")
  File.open(path, "w") do |w|
    w.print("// JSON5 config sample — lenient syntax: unquoted keys, single quotes,\n")
    w.print("/* trailing commas, hex numbers, and comments. Strict parsers reject this. */\n")
    w.print("[\n")
    COUNT.times do |i|
      w.print("  // record #{i}\n") if i % 50 == 0
      name = NAMES[i % NAMES.size]
      w.print("  { id: #{i}, name: '#{name}-#{i}', mask: 0x#{format('%04X', i & 0xFFFF)}, ")
      w.print("ratio: #{(i % 1000) / 1000.0}, enabled: #{i.even?}, note: 'line #{i} \\u2014 ok', },\n")
    end
    w.print("]\n")
  end
  report(path)
end

def gen_jsonc
  path = File.join(DIR, "config.jsonc")
  File.open(path, "w") do |w|
    w.print("// JSONC config sample — standard JSON with comments (like tsconfig.json).\n")
    w.print("/* Strict JSON.parse rejects the comments; SmarterJSON skips them. */\n")
    w.print("[\n")
    COUNT.times do |i|
      w.print("  // record #{i}\n") if i % 50 == 0
      name = NAMES[i % NAMES.size]
      w.print("  { \"id\": #{i}, \"name\": \"#{name}-#{i}\", \"mask\": #{i & 0xFFFF}, ")
      w.print("\"ratio\": #{(i % 1000) / 1000.0}, \"enabled\": #{i.even?}, \"note\": \"line #{i}\" }")
      w.print(",") unless i == COUNT - 1
      w.print("\n")
    end
    w.print("]\n")
  end
  report(path)
end

def report(path)
  size = File.size(path)
  puts "Wrote #{File.basename(path)} — #{size} bytes (#{format('%.1f', size / 1048576.0)} MB)"
end

case which
when "json5" then gen_json5
when "jsonc" then gen_jsonc
when "all"   then gen_json5; gen_jsonc
else abort "Unknown target: #{which} (use json5|jsonc|all)"
end
