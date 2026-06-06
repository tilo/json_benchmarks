#!/usr/bin/env ruby
# frozen_string_literal: true
#
# tools/gen_stress.rb — Generate synthetic JSON files that isolate one parser
# stress each, written to data_files/. These complement the real-world files by
# pinning down *where* a parser spends its time.
#
#   deeply_nested.json   — one deeply nested array/object chain (recursion depth)
#   string_array.json    — millions of unicode strings (string decoding only)
#   big_decimals.json    — high-precision decimals + big integers (number parsing,
#                          and the BigDecimal-vs-Float divergence from the Oj note)
#
# Sizes are tunable via env vars; defaults aim for ~50–80 MB each.
#
# Usage:
#   ruby tools/gen_stress.rb [deeply_nested|string_array|big_decimals|all]

require "json"

DIR   = File.expand_path("../data_files", __dir__)
which = ARGV[0] || "all"

# Deep nesting. DEPTH default 800 — deeper than stdlib JSON's default max_nesting
# of 100, so this file requires max_nesting: false (wired in FILE_OPTIONS).
def gen_deeply_nested
  depth = Integer(ENV.fetch("DEPTH", "800"))
  # Each level: {"d":N,"child": ...}. Build the string directly to avoid building
  # an 800-deep Ruby object just to serialize it.
  head = +""
  tail = +""
  (1..depth).each do |n|
    head << %({"depth":#{n},"payload":"level-#{n}-padding-to-add-some-width","child":)
    tail << "}"
  end
  # Wrap many of these chains in an array to give the file real size.
  copies = Integer(ENV.fetch("COPIES", "4000"))
  leaf   = "null"
  one    = "#{head}#{leaf}#{tail}"
  path = File.join(DIR, "deeply_nested.json")
  File.open(path, "w") do |w|
    w.print("[")
    copies.times do |i|
      w.print(",") if i.positive?
      w.print(one)
    end
    w.print("]")
  end
  report(path, "depth #{depth}, #{copies} chains")
end

# Unicode-heavy string array: mixed scripts + emoji + escapes, no numbers.
def gen_string_array
  count = Integer(ENV.fetch("COUNT", "1500000"))
  samples = [
    "plain ascii string of moderate length",
    "accented: café naïve coöperate Zürich résumé",
    "cyrillic: Москва Санкт-Петербург Новосибирск",
    "cjk: 東京 こんにちは 北京 上海 서울 안녕하세요",
    "emoji: 🌍🚀✨🔥💧🌧️⛈️🌈 weather ahead",
    "escapes: line\\nbreak tab\\there quote\\\"q backslash\\\\b",
    "arabic: مرحبا بالعالم اختبار البيانات",
    "mixed: order #4521 — naïve café 東京 🚀 done",
  ]
  path = File.join(DIR, "string_array.json")
  File.open(path, "w") do |w|
    w.print("[")
    count.times do |i|
      w.print(",") if i.positive?
      w.print(JSON.generate("#{samples[i % samples.size]} ##{i}"))
    end
    w.print("]")
  end
  report(path, "#{count} unicode strings")
end

# High-precision decimals and big integers. Oj's default mode loads the decimals
# as BigDecimal (the Oj† divergence); other parsers load Float. Pure number work.
def gen_big_decimals
  count = Integer(ENV.fetch("COUNT", "1200000"))
  path = File.join(DIR, "big_decimals.json")
  File.open(path, "w") do |w|
    w.print("[")
    count.times do |i|
      w.print(",") if i.positive?
      bigint  = (1234567890123456789 + i)
      decimal = "#{i}.#{format('%027d', i)}123456789012345678901234567890"
      w.print(%({"id":#{bigint},"value":#{decimal},"exp":#{i}.#{i}e-#{(i % 300) + 1}}))
    end
    w.print("]")
  end
  report(path, "#{count} high-precision numbers")
end

def report(path, note)
  size = File.size(path)
  puts "Wrote #{File.basename(path)} — #{note}, #{size} bytes (#{format('%.1f', size / 1048576.0)} MB)"
end

case which
when "deeply_nested" then gen_deeply_nested
when "string_array"  then gen_string_array
when "big_decimals"  then gen_big_decimals
when "all"
  gen_deeply_nested
  gen_string_array
  gen_big_decimals
else
  abort "Unknown target: #{which} (use deeply_nested|string_array|big_decimals|all)"
end
