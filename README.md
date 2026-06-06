# json-benchmarks

A standalone benchmark suite for comparing JSON parsing in Ruby — SmarterJSON (C-accelerated and pure-Ruby), Oj (default/strict/compat), the JSON stdlib, and yajl-ruby. It is the JSON sibling of `csv-benchmarks`: parser-agnostic, extensible, and **equivalence-first** — RSpec tests verify that each adapter produces output equal to `JSON.parse` before any timing numbers are trusted.

## Goals

1. **Pluggable adapters** — each parser mechanism lives in one file; adding a parser means adding one file, nothing else changes.
2. **Equivalence-first** — specs prove output equals the `JSON.parse` reference before benchmarks run.
3. **Multi-version SmarterJSON** — side-by-side C-vs-Ruby comparison across smarter_json versions, run in isolated subprocesses (so different checkouts never collide), to track regressions and improvements.
4. **Reproducible results** — benchmark output written to timestamped JSON + Markdown so results can be compared across runs and machines.
5. **Self-contained data files** — the three canonical [nativejson-benchmark](https://github.com/miloyip/nativejson-benchmark) files are shipped in `data_files.zip`; unzip once with `rake install` and you're ready to go.

---

## Quick Start

```bash
bundle install

# Unzip the benchmark JSON files (canada.json, citm_catalog.json, twitter.json)
rake install

# Run equivalence specs (must pass before benchmarking)
bundle exec rspec

# One full benchmark run (all adapters, all data files)
rake bench

# Format the latest run as a Markdown report
rake report

# Quick in-process throughput table (no JSON written)
rake compare

# SVG charts
rake chart_speedup        # SmarterJSON/C vs JSON stdlib, per file (bar chart)
rake chart_adapters       # all parsers vs SmarterJSON/C (log-scale dot chart)
```

---

## Benchmark data files

The three files are the de-facto standard JSON parser benchmark corpus from Milo Yip's `nativejson-benchmark`:

| File | Size | Shape | Stresses |
|---|---|---|---|
| `canada.json` | ~2.2 MB | One huge GeoJSON polygon | High-precision float parsing (coordinates) |
| `citm_catalog.json` | ~1.7 MB | Deep object/array nesting | Object/key handling, structure |
| `twitter.json` | ~0.6 MB | Array of tweet objects | Unicode strings, mixed types |

They are stored in `data_files.zip` and are **not** checked in as raw `.json` files (the `data_files/` directory is gitignored). `rake install` unzips them. To refresh the zip after changing the set, run `rake zip_data`.

To re-download the originals:

```bash
base=https://raw.githubusercontent.com/miloyip/nativejson-benchmark/master/data
for f in canada.json citm_catalog.json twitter.json; do curl -sS -o data_files/$f $base/$f; done
rake zip_data
```

---

## Adapters

All adapters parse an **in-memory String** (the harness reads each file once and hands the same bytes to every adapter), so timings measure parsing, not disk I/O. The parsed Ruby value is compared against `JSON.parse` for equivalence.

| Key | Mechanism | Output | File |
|---|---|---|---|
| `smarter_json/default` | `SmarterJSON.parse(s)` (C accelerated) | equivalent | `adapters/smarter_json/default.rb` |
| `smarter_json/ruby_path` | `SmarterJSON.parse(s, acceleration: false)` | equivalent | `adapters/smarter_json/ruby_path.rb` |
| `oj/default` | `Oj.load(s)` (default options) | **reference†** | `adapters/oj/default.rb` |
| `oj/strict` | `Oj.load(s, mode: :strict, bigdecimal_load: :float)` | equivalent | `adapters/oj/strict.rb` |
| `oj/compat` | `Oj.load(s, mode: :compat)` | equivalent | `adapters/oj/compat.rb` |
| `json/stdlib` | `JSON.parse(s)` | equivalent (the reference) | `adapters/json/stdlib.rb` |
| `yajl/yajl` | `Yajl::Parser.parse(s)` (opt-in) | equivalent | `adapters/yajl/yajl.rb` |

The **SmarterJSON reference output** for this suite is the JSON stdlib (`JSON.parse`) — the spec-compliant strict-JSON baseline. SmarterJSON's lenient extensions (JSON5/HJSON/Python literals/smart quotes) are out of scope here: the benchmark files and fixtures are all strict JSON, on which SmarterJSON matches `JSON.parse` exactly (verified by the specs).

### Equivalence definition

For strict JSON input, "equivalent" means the parsed Ruby value is deeply equal to `JSON.parse(input)`: same structure, same Hash keys (String keys), same Array order, and the same scalar values with the same classes (Integer stays Integer, Float stays Float).

**Known acceptable difference (the `†` adapter):** `Oj.load` with default options uses `bigdecimal_load: :auto`, which loads high-precision decimals as `BigDecimal` rather than `Float`. Its output therefore differs from `JSON.parse` on files with such numbers (e.g. `canada.json`'s coordinates), and BigDecimal allocation makes it slower. `oj/default` is included as a "this is Oj out of the box" data point but is exempt from the equivalence specs. The `oj/strict` (with `:float`) and `oj/compat` adapters are the apples-to-apples, `JSON.parse`-equivalent Oj comparisons.

---

## yajl-ruby setup (optional)

The `yajl/yajl` adapter is opt-in. If `require "yajl"` fails, `available?` returns `false` and the adapter is silently skipped (the equivalence spec for it is marked pending, not failed). To enable it, add `gem "yajl-ruby"` to the Gemfile (it is present but commented) and `bundle install`, or `gem install yajl-ruby`.

---

## SmarterJSON loading and the version axis

SmarterJSON is **not** a Gemfile dependency. It is loaded from a local checkout via `$LOAD_PATH` (default `../smarter_json/lib`; override with `SMARTER_JSON_LIB`). This mirrors how `csv-benchmarks` loads ZSV from a local build, and it lets the version loop in `benchmarks/run_all.rb` load a *specific* smarter_json checkout in an isolated subprocess.

The version axis maps directly onto SmarterJSON's two code paths — exactly as `csv-benchmarks` measures SmarterCSV's C path and Ruby path: each version subprocess measures `SmarterJSON.parse(content, acceleration: true)` (the `c` samples) and `SmarterJSON.parse(content, acceleration: false)` (the `rb` samples). The `smarter_json/default` adapter is sourced from the `c` samples and `smarter_json/ruby_path` from the `rb` samples; the other parsers run in-process.

smarter_json is currently a single local, unreleased gem, so `SMARTER_JSON_VERSIONS` defaults to one version. To compare multiple versions, check each one out into its own directory and add a `"version" => "/path/to/that/lib"` entry to `SMARTER_JSON_VERSION_LIBS` in `config/benchmark.rb`, then list the versions in `SMARTER_JSON_VERSIONS`.

---

## Adding a new adapter

1. Create `adapters/<parser>/<mechanism>.rb` inheriting `Adapters::Base`.
2. Implement `name`, `label`, and `call(content, **opts)`; optionally `available?` (return false if the gem is missing) and `output_type` (`:equivalent` default, or `:reference` for a documented divergence).
3. Add the adapter key to `BenchmarkConfig::ADAPTERS` in `config/benchmark.rb` and a matching entry in `ADAPTER_REGISTRY` in `benchmarks/run_all.rb`.
4. If `:equivalent`, add a spec in `spec/adapters/` using the `"equivalent to JSON.parse"` shared example.

```ruby
# adapters/my_parser/my_parser.rb
require_relative "../base"

module Adapters
  module MyParser
    class Default < Base
      def name  = "MyParser.parse"
      def label = "MyParser"

      def available?
        require "my_gem"
        true
      rescue LoadError
        false
      end

      def call(content, **_opts)
        MyGem.parse(content)   # must return JSON.parse-equivalent Ruby objects
      end
    end
  end
end
```

---

## Statistics pipeline

Designed for apples-to-apples comparison across runs and machines. Three tiers of JSON output, identical in shape to `csv-benchmarks`:

### Tier 1 — raw per-run JSONs

Written by `rake bench`: `results/<timestamp>_ruby<X.Y.Z>.raw.json`. Each cell stores the full sample array (one float per iteration) for each `(version, file, c|rb)` and for each in-process adapter. Carries `cached_versions`, `bench_seed`, and `version_run_order` for reproducibility. Raw JSONs hold no statistics — they are immutable measurement data.

### Tier 2 — comparison JSONs (apples-to-apples)

Written by `rake compare_versions <stats_method> <v1> [<v2>...]`: aggregates the most recent fresh raw runs that contain all requested versions. Within-run: applies the chosen stats method to each sample array. Across-runs: median for 3+, mean for 2, identity for 1. Records `same_session: true/false` so cross-session bias is visible. This is what charts and reports consume for cross-version analysis.

### Tier 3 — canonical per-version cache files

Written by `rake merge_results <v1> [<v2>...]`: `results/smarter_json_<version>.json`, storing per-run sample arrays with full provenance. Canonicals serve as the speed cache for future `rake bench` runs (a version listed in a canonical is skipped during measurement and loaded from cache). Any stats method can be re-derived from a canonical without re-merging.

### Stats methods (tunable)

`STATS_METHOD` env var, default `:p10`. Supported: `min`, `p5`, `p10`, `median`, `best_window5`. `p10` of 40 samples = the 4th-lowest — robust to a few timer flukes while still rewarding fast-path execution.

### Version ordering (reduces ordering bias)

`BENCH_ORDER` env var, default `random` (within a run, versions are measured in random order so thermal/cache state doesn't systematically advantage a version). `BENCH_SEED=N` reproduces a shuffle; `BENCH_ORDER=fixed|reverse` for deterministic orders.

---

## Methodology

- **In-memory parsing.** Each file is read once; every adapter parses the same String. This is the standard JSON-benchmark methodology (and what nativejson-benchmark does) and keeps disk I/O out of the measurement. This is the one intentional difference from `csv-benchmarks`, which re-reads the file each iteration.
- **Warmup.** 2 discarded runs before measurement. C extensions benefit disproportionately from warmup (cold I-cache, branch predictors, object caches), so skipping it understates them.
- **Between iterations.** `GC.start` (and `GC.compact` where supported) to level the playing field across adapters.
- **Provenance.** Every JSON records `cpu`, `ruby`, `cached_versions`, `version_run_order`, and `bench_seed`.

---

## Configuration

All parameters live in `config/benchmark.rb`:

| Constant | Default | Effect |
|---|---|---|
| `WARMUP` | `2` | Discarded warm-up runs before measurement |
| `ITERATIONS` | `40` | Measured runs; all samples stored, reported value via `STATS_METHOD` |
| `ADAPTERS` | all | Comment in/out keys to enable/disable adapters (or `ADAPTERS=...` env) |
| `FILE_OPTIONS` | `{}` | Per-file parse options (most JSON adapters ignore them) |
| `SMARTER_JSON_VERSIONS` | one local version | Versions compared by the version loop (or `VERSIONS=...` env) |
| `SMARTER_JSON_LIB` | `../smarter_json/lib` | smarter_json checkout location (or `SMARTER_JSON_LIB=...` env) |
| `SMARTER_JSON_VERSION_LIBS` | `{}` | Per-version lib-path overrides for multi-version comparison |

---

## Available rake tasks

```
rake install                            # Unzip JSON benchmark files (alias for unzip_data)
rake unzip_data / rake zip_data         # Unzip / re-zip data_files.zip
rake spec                               # Run equivalence specs
rake bench                              # Full benchmark suite → results/<timestamp>_ruby<X.Y.Z>.raw.json
rake report [f.json] [v1 v2 ...]        # Format results/comparison as Markdown (NO_MD=1 to skip writing .md)
rake compare                            # Quick in-process cross-parser throughput table (stdout only)
rake compare_versions <stats> <v1> ...  # Apples-to-apples cross-version comparison JSON
rake merge_results <v1> [v2 ...]        # Refresh canonical per-version cache files (Tier 3)
rake backfill_cached_versions           # Add cached_versions marker to legacy raw JSONs (DRY=1 to preview)
rake chart_versions [f]                 # SVG version-speedup chart (needs ≥2 versions)
rake chart_adapters [f]                 # SVG adapter-comparison chart (parsers vs SmarterJSON/C)
rake chart_speedup [f]                  # SVG bar chart (SmarterJSON/C vs JSON stdlib)
rake profile[data_files/twitter.json]   # Structural profile of one JSON file
```

Helper script: `bin/run_bench <N> [<stats_method> <v1> ...]` runs `rake bench` N times, then optionally `compare_versions` + `report`.

---

## Project structure

```
json-benchmarks/
├── adapters/                  # one file per parser mechanism
│   ├── base.rb
│   ├── smarter_json/{default,ruby_path}.rb
│   ├── oj/{default,strict,compat}.rb
│   ├── json/stdlib.rb
│   └── yajl/yajl.rb
├── config/{benchmark,chart}.rb
├── benchmarks/
│   ├── run_all.rb             # all adapters × all data_files → *.raw.json
│   ├── format_results.rb      # JSON → Markdown tables
│   ├── compare_parsers.rb     # quick stdout-only cross-parser table
│   ├── chart_versions.rb      # SVG (versions + adapters)
│   ├── chart_speedup.rb       # SVG bar chart
│   ├── progress.rb / eta.rb
├── tools/
│   ├── merge_helpers.rb       # stats: cell_value, within_run_stat, aggregate, collect_runs
│   ├── merge_results.rb       # canonical per-version cache (Tier 3)
│   ├── compare_versions.rb    # apples-to-apples comparison (Tier 2)
│   ├── backfill_cached_versions.rb
│   └── json_profile.rb        # structural JSON profiler
├── bin/run_bench
├── spec/{spec_helper.rb, support/equivalence_helper.rb, adapters/, fixtures/}
├── data_files.zip             # committed — source of truth for data_files/
├── data_files/                # gitignored — populated by rake install
└── results/                   # raw/comparison/canonical JSONs + .md + .svg
```
