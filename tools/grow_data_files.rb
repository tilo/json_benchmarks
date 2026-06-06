# frozen_string_literal: true
#
# tools/grow_data_files.rb — Enlarge the small benchmark files to a low-noise size.
#
# The sub-20 MB files parse in ~1–4 ms on the fastest parsers, where timer/scheduling
# jitter dominates and ratios wobble run-to-run. This grows each one (shape-preserving:
# the original top-level type is kept, its internal data is enlarged) so the fastest
# parser clears ~50 ms.
#
# Growth modes (one per file, see #grow):
#   :append   — homogeneous Array of records → add cardinality-aware variants
#   :parallel — Map of equal-length Arrays (weather's hourly) → extend each in lockstep
#   :citm     — grow every top-level collection in proportion (arrays + record-maps)
#   :textual  — duplicate an Array's elements as raw TEXT (canada) so high-precision
#               float text is preserved byte-for-byte (no JSON.generate round-trip)
#
# Variation rule (per the data's own cardinality): low-cardinality strings (enums,
# names, keys) are replicated — their repetition is realistic; high-cardinality
# free-text strings are salted per copy so duplication doesn't multiply identical
# strings and flatter dedup/interning parsers. Numbers are replicated (never deduped).

require "json"
require "set"
require "fileutils"

module GrowDataFiles
  module_function

  # filename => target size in MB
  TARGET_MB = {
    "twitter.json"                  => 50,
    "citm_catalog.json"             => 50,
    "canada.json"                   => 25,
    "weather_berlin_2020-2024.json" => 25,
    "usgs_earthquakes_month.json"   => 25,
  }.freeze

  HIGH_CARD_RATIO = 0.5   # distinct/total above this (and text-like) ⇒ free text ⇒ vary
  MIN_VARY_LEN    = 8     # only vary strings at least this long

  # ── cardinality classification ──────────────────────────────────────────────
  # Given a homogeneous collection (array of records, or a map's values), return
  # the set of string-leaf paths that are high-cardinality free text.
  def high_card_paths(records)
    counts = Hash.new { |h, k| h[k] = [] }
    records.first(2000).each { |r| collect_strings(r, "", counts) }
    counts.each_with_object(Set.new) do |(path, vals), set|
      next if vals.size < 5
      distinct = vals.uniq.size
      avg_len  = vals.sum(&:length) / vals.size.to_f
      set << path if distinct.to_f / vals.size > HIGH_CARD_RATIO && avg_len >= MIN_VARY_LEN
    end
  end

  def collect_strings(value, path, counts)
    case value
    when Hash   then value.each { |k, v| collect_strings(v, "#{path}.#{k}", counts) }
    when Array  then value.each { |v| collect_strings(v, "#{path}[]", counts) }
    when String then counts[path] << value
    end
  end

  # ── variation ────────────────────────────────────────────────────────────────
  # Deep-copy `value`, salting only the high-cardinality string leaves so the copy
  # is distinct from the original where it matters (free text) and identical where
  # repetition is realistic (enums, numbers, keys).
  def vary(value, salt, high_card, path = "")
    case value
    when Hash   then value.each_with_object({}) { |(k, v), h| h[k] = vary(v, salt, high_card, "#{path}.#{k}") }
    when Array  then value.map { |v| vary(v, salt, high_card, "#{path}[]") }
    when String then high_card.include?(path) ? "#{value}-#{salt}" : value
    else value
    end
  end

  # ── growth helpers ───────────────────────────────────────────────────────────

  # Append cardinality-aware variants to `array` until it reaches size × factor.
  def grow_array(array, factor)
    return array if array.empty?
    high   = high_card_paths(array)
    target = array.size * factor
    grown  = array.dup
    i = 0
    while grown.size < target
      grown << vary(array[i % array.size], "g#{(i / array.size) + 1}", high)
      i += 1
    end
    grown
  end

  # Extend each Array value of `map` to factor × its length (tiling; string
  # elements salted per tile so repeated free text doesn't pile up identically).
  def grow_parallel(map, factor)
    map.each_with_object({}) do |(k, arr), out|
      unless arr.is_a?(Array)
        out[k] = arr
        next
      end
      tiles = (1...factor).flat_map { |t| arr.map { |x| x.is_a?(String) ? "#{x}-#{t}" : x } }
      out[k] = arr + tiles
    end
  end

  def parallel_arrays?(map)
    vals = map.values
    !vals.empty? && vals.all? { |v| v.is_a?(Array) } && vals.map(&:size).uniq.size == 1
  end

  # Add factor × more key⇒value entries to a record map (new unique keys, varied values).
  def grow_map(map, factor)
    return map if map.empty?
    high    = high_card_paths(map.values)
    entries = map.to_a
    maxnum  = map.keys.filter_map { |k| k.to_s[/\d+/]&.to_i }.max || 0
    target  = map.size * factor
    out = map.dup
    i = 0
    while out.size < target
      _, v = entries[i % entries.size]
      out["#{maxnum + 1 + i}"] = vary(v, "g#{(i / entries.size) + 1}", high)
      i += 1
    end
    out
  end

  # Grow every top-level collection of a citm-style object in proportion.
  def grow_citm(doc, factor)
    doc.each_with_object({}) do |(k, v), out|
      out[k] =
        if v.is_a?(Array)            then grow_array(v, factor)
        elsif v.is_a?(Hash) && !v.empty? && parallel_arrays?(v) then grow_parallel(v, factor)
        elsif v.is_a?(Hash) && !v.empty? then grow_map(v, factor)
        else v
        end
    end
  end

  # Duplicate the elements of a top-level array key as raw text (byte-faithful).
  # Assumes `key`'s array is the last array in the document (true for canada).
  def grow_textual(raw, key, factor)
    open    = raw.index("\"#{key}\"") or raise "key #{key.inspect} not found"
    bracket = raw.index("[", open)    or raise "no array after #{key.inspect}"
    close   = raw.rindex("]")         or raise "no closing bracket"
    inner   = raw[(bracket + 1)...close].strip
    grown   = Array.new(factor, inner).join(",")
    raw[0..bracket] + grown + raw[close..]
  end

  # ── per-file orchestration ───────────────────────────────────────────────────
  def factor_for(bytes, target_bytes)
    [(target_bytes.to_f / bytes).ceil, 1].max
  end

  # Serialize matching the original's formatting (pretty vs minified) so growth
  # doesn't silently change the whitespace the parser has to skip.
  def serialize_like(doc, raw)
    raw.count("\n") > 50 ? JSON.pretty_generate(doc) : JSON.generate(doc)
  end

  def grow(filename, raw)
    target = TARGET_MB.fetch(filename) * 1_000_000
    return raw if raw.bytesize >= target

    # canada: textual replication preserves high-precision float text byte-for-byte
    # (and keeps the original formatting), so size by the raw bytes.
    return grow_textual(raw, "features", factor_for(raw.bytesize, target)) if filename == "canada.json"

    # Other files are parsed and re-serialized; size the factor by the OUTPUT bytes
    # (one re-serialized copy), not the raw bytes, so pretty→minified shrinkage
    # doesn't undershoot the target.
    doc = JSON.parse(raw)
    f   = factor_for(serialize_like(doc, raw).bytesize, target)

    case filename
    when "weather_berlin_2020-2024.json" then doc["hourly"]   = grow_parallel(doc["hourly"], f)
    when "twitter.json"                  then doc["statuses"] = grow_array(doc["statuses"], f)
    when "usgs_earthquakes_month.json"   then doc["features"] = grow_array(doc["features"], f)
    when "citm_catalog.json"             then doc = grow_citm(doc, f)
    else return raw
    end
    serialize_like(doc, raw)
  end

  # ── runner ───────────────────────────────────────────────────────────────────
  def run!(root: Dir.pwd)
    manifest_path = File.join(root, "config", "grown_manifest.json")
    manifest = File.exist?(manifest_path) ? JSON.parse(File.read(manifest_path)) : {}

    TARGET_MB.each do |fname, mb|
      path = File.join(root, "data_files", fname)
      unless File.exist?(path)
        warn "  #{fname}: not found, skipping"
        next
      end
      raw = File.read(path, encoding: "UTF-8")
      if raw.bytesize >= mb * 1_000_000
        warn "  #{fname}: already #{(raw.bytesize / 1e6).round(1)} MB ≥ #{mb} MB target, skipping"
        next
      end
      original = raw.bytesize
      grown    = grow(fname, raw)
      File.write(path, grown)
      manifest[fname] = { "original_bytes" => original, "grown_bytes" => grown.bytesize, "target_mb" => mb }
      warn "  #{fname}: #{(original / 1e6).round(2)} MB → #{(grown.bytesize / 1e6).round(1)} MB"
    end

    FileUtils.mkdir_p(File.dirname(manifest_path))
    File.write(manifest_path, JSON.pretty_generate(manifest))
    warn "Manifest written: #{manifest_path}"
  end
end

GrowDataFiles.run!(root: File.expand_path("..", __dir__)) if __FILE__ == $PROGRAM_NAME
