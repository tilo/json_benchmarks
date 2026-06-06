# frozen_string_literal: true
#
# config/benchmark.rb — Single source of truth for all benchmark configuration.
#
# Edit this file to tune parameters, select adapters, or change the SmarterJSON
# versions compared by the version loop in benchmarks/run_all.rb.
#
# Runtime overrides via environment variables:
#   ADAPTERS=oj/strict,json/stdlib ruby benchmarks/run_all.rb
#   VERSIONS=1.1.0,1.2.0           ruby benchmarks/run_all.rb

module BenchmarkConfig
  # ── Timing parameters ───────────────────────────────────────────────────────

  WARMUP     = 2   # discarded warm-up runs before measurement
  ITERATIONS = 40 # number of measured runs; all samples stored, reported value
                   # is computed via STATS_METHOD env var (default: :p10).
                   # Supported: min, p5, p10, median, best_window5.

  # ── SmarterJSON paths measured ──────────────────────────────────────────────────
  #
  # The per-version subprocess (benchmarks/run_all.rb) can measure SmarterJSON on
  # two code paths: :c (acceleration: true) and :rb (acceleration: false).
  # List the paths to measure — every other adapter (Oj, JSON, yajl) always runs
  # regardless. A path not listed is left empty (N/A) in its column.
  #
  #   [:c, :rb] — measure both (default)
  #   [:c]      — only the C-accelerated path (skips the slow Ruby-path timing)
  #   [:rb]     — only the pure-Ruby path
  SMARTER_JSON_PATHS = [:c]

  # ── Custom SmarterJSON options (timed) ──────────────────────────────────────
  #
  # Extra options merged into every timed SmarterJSON.process call, on BOTH the
  # C and Ruby paths, for ALL files. This is the only knob that changes what the
  # smarter_json *speed* numbers actually measure — FILE_OPTIONS below does NOT
  # reach smarter_json's timing (it only affects the in-process adapters such as
  # Oj/JSON/yajl, since smarter_json is timed in a separate subprocess).
  #
  # Values are embedded into the per-version subprocess source via .inspect, so
  # they must be simple literals that round-trip: symbols, booleans, strings,
  # numbers, and arrays/hashes of those. No procs, lambdas, or live objects.
  #
  #   {}                       — no extra options (default)
  #   { symbolize_keys: true } — example: parse with symbol keys on both paths
  SMARTER_JSON_OPTIONS = {}.freeze

  # ── Per-file SmarterJSON option variants (timed) ─────────────────────────────
  #
  # Run smarter_json with EXTRA option-sets on a single file, on top of the
  # default measurement — e.g. to compare a non-default decimal_precision mode
  # against the default on the same file. Keyed by filename; the value is an
  # ARRAY of option-hashes, one extra timed run per entry. Each entry layers ON
  # TOP of SMARTER_JSON_OPTIONS above (per-file wins on key conflicts), additive.
  #
  # Every file always gets its plain "<filename>" row, measured with the default
  # options (SMARTER_JSON_OPTIONS) and compared against the other parsers as
  # usual. Each per-file entry adds an EXTRA smarter_json-only row, labeled
  # "<filename> 1", "<filename> 2", …, with the full merged options listed in a
  # footnote. The other parsers (Oj/JSON/yajl) are measured once, on the plain
  # row; the extra rows borrow those numbers for their speedup comparison.
  #
  # The numbering is POSITIONAL — "<filename> 1" is the first array entry. If
  # you reorder a file's array after banking results you intend to merge across
  # runs, the same label would mean different options in different runs. Don't
  # reorder a file's variant array once you've started merging its results.
  #
  # Embedded into the per-version subprocess via .inspect, so the same
  # simple-literal rule as SMARTER_JSON_OPTIONS applies.
  #
  #   {}  — no per-file variants (default); every file gets one plain row.
  #   { "canada.json" => [{ decimal_precision: :auto }, { decimal_precision: :float }] }

  SMARTER_JSON_PER_FILE_OPTIONS = {
    "canada.json"       => [{ decimal_precision: :float }],
    "citylots.json"     => [{ decimal_precision: :float }],
    "big_decimals.json" => [{ decimal_precision: :float }],
    "usgs_earthquakes_month.json" => [{ decimal_precision: :float }],
  }.freeze

  # ── Per-file options ────────────────────────────────────────────────────────
  #
  # Options passed to each adapter when parsing a specific file. Most JSON
  # adapters ignore options; left empty by default. Adapters that cannot handle
  # the options declare accepts?(**opts) = false and are recorded as N/A.

  FILE_OPTIONS = {}.freeze

  # ── Adapter list ────────────────────────────────────────────────────────────
  #
  # Default: all adapters. Override at runtime with ADAPTERS=key1,key2.
  # Keys must match ADAPTER_REGISTRY in benchmarks/run_all.rb.
  # Comment out any line below to permanently disable an adapter.
  #
  # smarter_json/* are sourced from the per-version subprocess (see run_all.rb);
  # the rest run in-process.

  ADAPTERS = (
    ENV["ADAPTERS"]&.split(",")&.map(&:strip) || %w[
      smarter_json/default
      smarter_json/ruby_path
      oj/default
      oj/strict
      oj/compat
      json/stdlib
      yajl/yajl
    ]
  ).freeze

  # ── SmarterJSON version ─────────────────────────────────────────────────────────
  #
  # The benchmark measures the INSTALLED smarter_json gem — loaded with
  # `require "smarter_json"` like any other parser, never a local source checkout.
  # List the version you expect to be installed; the harness reads the actual
  # installed gem's version and refuses to run if it doesn't match (so results
  # are never mislabeled). Install the version you want to measure first.
  SMARTER_JSON_VERSIONS = %w[
    0.9.8
  ].freeze
end
