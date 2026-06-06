#!/usr/bin/env ruby
# frozen_string_literal: true
#
# benchmarks/format_results.rb — Format a benchmark JSON into Markdown tables.
#
# Output: Markdown tables to STDOUT and results/<basename>.md
#
# Usage:
#   ruby benchmarks/format_results.rb [path/to/results.json] [version1 version2 ...]
#   (defaults to results/latest.json symlink)

require "json"
require_relative "../tools/merge_helpers"
require_relative "../tools/variant_helpers"

root = File.expand_path("..", __dir__)

# ── Parse args ─────────────────────────────────────────────────────────────────

VERSION_RE      = /\A\d+\.\d+\.\d+(\.\w+)?\z/.freeze
json_arg        = ARGV.find { |a| a.end_with?(".json") }
versions_filter = ARGV.select { |a| a.match?(VERSION_RE) }

json_path = json_arg || File.join(root, "results", "latest.json")

unless json_path && File.exist?(json_path.to_s)
  warn "No results JSON found. Run 'rake bench' first, or pass a path as argument."
  exit 1
end

raw = JSON.parse(File.read(json_path))

ruby_version    = raw["ruby"]
platform        = raw["platform"]
smarter_version    = raw["smarter_json"]
oj_version      = raw["oj"]
json_version    = raw["json"]
yajl_version    = raw["yajl"]
warmup          = raw["warmup"]
iterations      = raw["iterations"]
stats_method    = raw["stats_method"] || (ENV["STATS_METHOD"] || "p10")
timestamp       = raw["timestamp"] || File.basename(json_path, ".json")

stats_label = case stats_method.to_s
              when "min"           then "best of #{iterations}"
              when "p5"            then "p5 of #{iterations}"
              when "p10"           then "p10 of #{iterations}"
              when "median", "p50" then "median of #{iterations}"
              when "best_window5"  then "best 5-window mean of #{iterations}"
              else stats_method.to_s
              end
adapter_labels  = raw["adapter_labels"] || {}
results         = raw["results"] || {}
smarter_versions   = raw["versions"] || raw["smarter_json_versions"] ||
                  (raw["smarter_json"] ? [raw["smarter_json"]] : [])
version_timings = raw["version_timings"] || {}
variant_options = raw["variant_options"] || {}
bigdecimal_default = raw["bigdecimal_default"] || {}   # filename => true if default smarter_json output has BigDecimal
enlarged_files     = raw["enlarged_files"] || {}        # filename => {original_bytes, grown_bytes, target_mb}

# The STORED variant key uses each file's own local marker ("canada.json¹").
# For DISPLAY we renumber globally across files (sorted order) so the markers run
# ¹ ² ³ … — purely a formatting step, so it needs no re-measuring.
#   variant_base    : stored key   => base filename (for the speedup borrow)
#   variant_display : stored key   => globally-numbered label shown in tables
variant_base    = {}
variant_display = {}
variant_options.each do |base, opt_lines|
  off = VariantHelpers.global_offset_before(base, variant_options)
  opt_lines.each_index do |i|
    stored = "#{base}#{VariantHelpers.variant_marker(i + 1)}"
    variant_base[stored]    = base
    variant_display[stored] = "#{base}#{VariantHelpers.variant_marker(off + i + 1)}"
  end
end

# Label shown in a table row: the global-display label for a variant row, else
# the filename unchanged.
def row_label(filename, variant_display)
  variant_display[filename] || filename
end

# Size cell: human size plus a "§" mark when the underlying file was enlarged for
# a stable measurement (variant rows inherit their base file's mark).
def size_cell(filename, bytes, enlarged_files, variant_base)
  base = variant_base[filename] || filename
  human_size(bytes) + (enlarged_files.key?(base) ? FOOTNOTE_ENLARGED : "")
end

unless versions_filter.empty?
  available = smarter_versions
  missing   = versions_filter - available
  warn "WARNING: requested version(s) not in this report: #{missing.join(', ')} (available: #{available.join(', ')})" unless missing.empty?
  smarter_versions = versions_filter & available
  if smarter_versions.empty?
    warn "ERROR: no requested versions are present in #{File.basename(json_path)}"
    exit 1
  end
end

smarter_version ||= smarter_versions.max_by { |v| Gem::Version.new(v) rescue Gem::Version.new("0") } if smarter_versions.any?
report_kind = if raw["versions"] then "Cross-version comparison"
              elsif raw["merged_from"] then "Canonical (merged)"
              else "Single run"
              end

# Adapter names in column order (insertion order preserved by JSON parser)
adapter_names = results.values.first&.keys&.reject { |k| k == "_bytes" } || []

ref_c_name  = "SmarterJSON.process (C accelerated)"
ref_rb_name = "SmarterJSON.process (no acceleration)"

# Adapters whose output is deliberately NOT equivalent to the JSON.parse
# reference (documented). Marked with a dagger and footnoted.
FOOTNOTE_DIVERGE = "†"
FOOTNOTE_NOISE   = "‡"
FOOTNOTE_BIGDECIMAL = "≠"
FOOTNOTE_ENLARGED   = "§"
DIVERGENT_NAMES  = ["Oj.load (default)"].freeze

# Parsers that always produce Float (never BigDecimal). On a file whose default
# smarter_json output contains BigDecimal, their speed is an apples-to-oranges
# comparison — they are doing less work — so those cells are marked "≠".
FLOAT_ONLY_NAMES = ["JSON.parse (stdlib)", "Yajl::Parser (yajl-ruby)"].freeze

display_labels = adapter_labels.each_with_object({}) do |(name, lbl), h|
  h[name] = lbl + (DIVERGENT_NAMES.include?(name) ? FOOTNOTE_DIVERGE : "")
end

# ── Helpers ───────────────────────────────────────────────────────────────────

def human_size(bytes)
  return "?" unless bytes
  units = %w[B KB MB GB]
  size  = bytes.to_f
  idx   = 0
  while size >= 1024 && idx < units.size - 1
    size /= 1024
    idx += 1
  end
  idx.zero? ? "#{bytes} B" : format("%.1f %s", size, units[idx])
end

def fmt_time(t)
  format("%.5fs", t)
end

def fmt_mb_per_sec(bytes, t)
  (bytes && t && t > 0) ? format("%8.1f", bytes / t / (1024.0 * 1024)) : "     N/A"
end

# "≠" suffix for a Float-only parser's cell when this file's default smarter_json
# output contained BigDecimal (so the speed comparison is apples-to-oranges).
def bigdecimal_suffix(filename, name, has_value, bigdecimal_default)
  (has_value && bigdecimal_default[filename] && FLOAT_ONLY_NAMES.include?(name)) ? FOOTNOTE_BIGDECIMAL : ""
end

NOISE_THRESHOLD = 0.03  # differences within ±3% displayed as ~1.0×

# Compares `candidate` against `baseline`: a value > 1 means the candidate is
# faster (took less time). "faster"/"slower" always describe the candidate.
#   speedup_label(oldest, newest) → how much faster the newest version is.
#   speedup_label(other_time, smarterjson_time) → SmarterJSON relative to that parser.
def speedup_label(baseline, candidate)
  return "ref" if baseline == candidate

  ratio = baseline / candidate
  noise = (ratio - 1.0).abs < NOISE_THRESHOLD
  suffix = noise ? FOOTNOTE_NOISE : ""
  emphasis = noise ? "*" : ""

  if ratio >= 1.0
    format("#{emphasis}%.2f× faster#{suffix}#{emphasis}", ratio)
  else
    format("#{emphasis}%.2f× slower#{suffix}#{emphasis}", 1.0 / ratio)
  end
end

output_lines = []

def emit(line = "", output_lines)
  puts line
  output_lines << line
end

# ── Column widths ─────────────────────────────────────────────────────────────

name_w = [24, results.keys.map(&:length).max || 0].max
col_w  = [12, adapter_names.map { |n| (display_labels[n] || n).length }.max || 0].max

def table_header(name_w, col_w, adapter_names, display_labels)
  row = "| #{"File".ljust(name_w)} | #{"Size".rjust(9)} |"
  adapter_names.each { |n| row += " #{(display_labels[n] || n).ljust(col_w)} |" }
  row
end

def table_sep(name_w, col_w, adapter_names)
  row = "|#{'-' * (name_w + 2)}|#{'-' * 11}|"
  adapter_names.each { row += "#{'-' * (col_w + 2)}|" }
  row
end

# ── Banner ────────────────────────────────────────────────────────────────────

emit "# JSON Benchmarks", output_lines
emit "", output_lines
emit "- Report kind: #{report_kind}", output_lines
emit "- Date: #{timestamp}", output_lines
emit "- Ruby: #{ruby_version} [#{platform}]", output_lines
emit "- CPU: #{raw["cpu"]}", output_lines if raw["cpu"]
emit "- SmarterJSON: #{smarter_version}", output_lines if smarter_version
emit "- SmarterJSON versions compared: #{smarter_versions.join(', ')}", output_lines if smarter_versions.size > 1
emit "- Oj: #{oj_version}", output_lines if oj_version && oj_version != "n/a"
emit "- JSON (stdlib): #{json_version}", output_lines if json_version
emit "- Yajl: #{yajl_version}", output_lines if yajl_version && yajl_version != "n/a"
emit "- Warmup: #{warmup} iteration(s), Measured: #{stats_label} (stats_method: #{stats_method})", output_lines
emit "- Across-runs aggregation: #{raw["across_runs"]}", output_lines if raw["across_runs"]
emit "- Adapters: #{adapter_names.map { |n| display_labels[n] || n }.join(', ')}", output_lines unless adapter_names.empty?
emit "", output_lines

# ── SmarterJSON version comparison tables ────────────────────────────────────────

if smarter_versions.size >= 1 && version_timings.any?
  versions_sorted = smarter_versions.sort_by { |v| Gem::Version.new(v) rescue Gem::Version.new("0") }
  ver_col_w = [versions_sorted.map { |v| ("v" + v).length }.max, 10].max

  { "Ruby path" => :rb, "C accelerated" => :c }.each do |label, key|
    emit "## SmarterJSON #{label} — version comparison\n", output_lines

    header = "| #{"File".ljust(name_w)} | #{"Size".rjust(9)} |"
    versions_sorted.each { |v| header += " #{("v" + v).rjust(ver_col_w)} |" }
    header += " #{"newest vs oldest".rjust(ver_col_w)} |" if versions_sorted.size > 1
    emit header, output_lines

    sep = "|#{'-' * (name_w + 2)}|#{'-' * 11}|"
    versions_sorted.each { sep += "#{'-' * (ver_col_w + 2)}|" }
    sep += "#{'-' * (ver_col_w + 2)}|" if versions_sorted.size > 1
    emit sep, output_lines

    results.each do |filename, data|
      bytes = data["_bytes"]
      row   = "| #{row_label(filename, variant_display).ljust(name_w)} | #{size_cell(filename, bytes, enlarged_files, variant_base).rjust(9)} |"

      times = versions_sorted.map { |v| MergeHelpers.cell_value(version_timings.dig(v, filename), key.to_s) }
      times.each { |t| row += " #{(t ? format("%.5fs", t) : "N/A").rjust(ver_col_w)} |" }

      if versions_sorted.size > 1
        oldest = times.first
        newest = times.last
        cell = (oldest && newest && oldest > 0) ? speedup_label(oldest, newest) : "N/A"
        row += " #{cell.rjust(ver_col_w)} |"
      end

      emit row, output_lines
    end

    emit "", output_lines
  end
end

# ── Full Results table (seconds) ──────────────────────────────────────────────

unless adapter_names.empty?
  emit "## Full Results (seconds, #{stats_label})\n", output_lines
  emit table_header(name_w, col_w, adapter_names, display_labels), output_lines
  emit table_sep(name_w, col_w, adapter_names), output_lines

  results.each do |filename, data|
    bytes = data["_bytes"]
    row   = "| #{row_label(filename, variant_display).ljust(name_w)} | #{size_cell(filename, bytes, enlarged_files, variant_base).rjust(9)} |"
    adapter_names.each do |name|
      t    = MergeHelpers.cell_value(data[name], "time")
      cell = t ? fmt_time(t) : "N/A"
      cell += bigdecimal_suffix(filename, name, !t.nil?, bigdecimal_default)
      row += " #{cell.rjust(col_w)} |"
    end
    emit row, output_lines
  end

  emit "", output_lines

  # ── Throughput table (MB/s) ─────────────────────────────────────────────────

  emit "## Throughput (MB/second)\nHigher numbers are better\n\n", output_lines
  emit table_header(name_w, col_w, adapter_names, display_labels), output_lines
  emit table_sep(name_w, col_w, adapter_names), output_lines

  results.each do |filename, data|
    bytes = data["_bytes"]
    row   = "| #{row_label(filename, variant_display).ljust(name_w)} | #{size_cell(filename, bytes, enlarged_files, variant_base).rjust(9)} |"
    adapter_names.each do |name|
      t    = MergeHelpers.cell_value(data[name], "time")
      cell = t ? fmt_mb_per_sec(bytes, t) : "N/A"
      cell += bigdecimal_suffix(filename, name, !t.nil?, bigdecimal_default)
      row += " #{cell.rjust(col_w)} |"
    end
    emit row, output_lines
  end

  emit "", output_lines
end

# ── Speedup tables: SmarterJSON (each path) vs the other parsers ─────────────────

[
  ["## SmarterJSON #{smarter_version} (Ruby path) vs other parsers\n",     ref_rb_name, ref_c_name],
  ["## SmarterJSON #{smarter_version} (C accelerated) vs other parsers\n", ref_c_name,  ref_rb_name],
].each do |title, ref_name, excluded_name|
  next unless adapter_names.include?(ref_name)

  table_adapters = adapter_names.reject { |n| n == excluded_name || n == ref_name }
  next if table_adapters.empty?

  emit title, output_lines
  emit "Each cell is the column parser relative to SmarterJSON: “faster” = that parser is faster than SmarterJSON, “slower” = that parser is slower.\n", output_lines
  emit table_header(name_w, col_w, table_adapters, display_labels), output_lines
  emit table_sep(name_w, col_w, table_adapters), output_lines

  results.each do |filename, data|
    bytes    = data["_bytes"]
    ref_time = MergeHelpers.cell_value(data[ref_name], "time")
    # Extra variant rows are smarter_json-only; borrow the other parsers' numbers
    # from the base file's row (they don't depend on the smarter_json option).
    other = variant_base[filename] ? (results[variant_base[filename]] || data) : data
    row      = "| #{row_label(filename, variant_display).ljust(name_w)} | #{size_cell(filename, bytes, enlarged_files, variant_base).rjust(9)} |"

    table_adapters.each do |name|
      # speedup_label(baseline, candidate): "faster" describes the candidate
      # (the column parser) relative to the baseline (SmarterJSON). So under the Oj
      # column, "1.48× faster" means Oj is 1.48× faster than SmarterJSON.
      cell = if ref_time && (t = MergeHelpers.cell_value(other[name], "time"))
               speedup_label(ref_time, t)
             else
               "N/A"
             end
      row += " #{cell.rjust(col_w)} |"
    end

    emit row, output_lines
  end

  emit "", output_lines
end

# ── Footnotes ─────────────────────────────────────────────────────────────────

body = output_lines.join("\n")
used_diverge    = adapter_names.any? { |n| DIVERGENT_NAMES.include?(n) }
used_noise      = body.include?(FOOTNOTE_NOISE)
used_variants   = !variant_options.empty?
used_bigdecimal = bigdecimal_default.any? { |_, v| v } && adapter_names.any? { |n| FLOAT_ONLY_NAMES.include?(n) }
used_enlarged   = !enlarged_files.empty?

if used_diverge || used_noise || used_variants || used_bigdecimal || used_enlarged
  emit "---", output_lines
  emit "", output_lines

  if used_enlarged
    emit "#{FOOTNOTE_ENLARGED} **File enlarged for a stable measurement** — at its original size the fastest", output_lines
    emit "  parser finished in a few ms, where timer and scheduling noise dominate. The file was grown", output_lines
    emit "  (more of its own data, same top-level shape) so the fastest parser clears ~50 ms:", output_lines
    enlarged_files.each do |fn, info|
      o = (info["original_bytes"].to_f / 1e6).round(1)
      g = (info["grown_bytes"].to_f / 1e6).round(1)
      emit "  #{fn}: #{o} MB → #{g} MB", output_lines
    end
    emit "", output_lines
  end

  if used_bigdecimal
    bd_files = bigdecimal_default.select { |_, v| v }.keys
    emit "#{FOOTNOTE_BIGDECIMAL} **Not apples-to-apples** — on this file smarter_json's default", output_lines
    emit "  (`decimal_precision: :auto`) loads high-precision decimals as BigDecimal, while JSON and", output_lines
    emit "  Yajl always produce Float and so do less work — their marked timings are faster for that", output_lines
    emit "  reason, not a like-for-like parse. For an equivalent comparison use the file's `:float`", output_lines
    emit "  variant row (smarter_json producing Float). Affected files: #{bd_files.join(', ')}.", output_lines
    emit "", output_lines
  end

  if used_variants
    emit "**SmarterJSON per-file option variants** — each superscript-marked row above", output_lines
    emit "measured smarter_json on the same file with these options (the other parsers are", output_lines
    emit "measured once on the plain row):", output_lines
    emit "", output_lines
    variant_options.each do |filename, opt_lines|
      off = VariantHelpers.global_offset_before(filename, variant_options)
      opt_lines.each_with_index do |opts, idx|
        emit "#{VariantHelpers.variant_marker(off + idx + 1)} #{filename} — #{opts}", output_lines
      end
    end
    emit "", output_lines
  end

  if used_diverge
    emit "#{FOOTNOTE_DIVERGE} **Not equivalent to JSON.parse** — `Oj.load` with default options uses", output_lines
    emit "  `bigdecimal_load: :auto`, loading high-precision decimals as BigDecimal rather than Float.", output_lines
    emit "  Its output therefore differs from JSON.parse on files with such numbers (e.g. canada.json),", output_lines
    emit "  and BigDecimal allocation makes it slower. The `Oj/strict` and `Oj/compat` adapters are the", output_lines
    emit "  apples-to-apples, JSON.parse-equivalent comparisons.", output_lines
    emit "", output_lines
  end

  if used_noise
    emit "#{FOOTNOTE_NOISE} **Within Noise Threshold** — difference is within ±#{(NOISE_THRESHOLD * 100).to_i}% and likely measurement noise.", output_lines
    emit "  Benchmarks report #{stats_label} with #{warmup} warm-up iteration(s); small variations in OS", output_lines
    emit "  scheduling, CPU cache state, or background activity can produce variation at this scale.", output_lines
    emit "", output_lines
  end
end

# ── Save Markdown ─────────────────────────────────────────────────────────────

if ENV["NO_MD"]
  $stderr.puts "(NO_MD set — markdown file not written)"
else
  md_path = File.realpath(json_path).sub(/\.json$/, ".md")
  File.write(md_path, output_lines.join("\n") + "\n")
  $stderr.puts "Markdown saved to: #{md_path}"
end
