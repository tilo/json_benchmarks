# json-benchmarks

A standalone benchmark suite for comparing JSON parsing in Ruby — SmarterJSON (C-accelerated and pure-Ruby), Oj (default/strict/compat), the JSON stdlib, and yajl-ruby. It is the JSON sibling of `csv-benchmarks`: parser-agnostic, extensible, and **equivalence-first** — RSpec tests verify that each adapter produces output equal to `JSON.parse` before any timing numbers are trusted.

## Goals

1. **Pluggable adapters** — each parser mechanism lives in one file; adding a parser means adding one file, nothing else changes.
2. **Equivalence-first** — specs prove output equals the `JSON.parse` reference before benchmarks run.
3. **Apples-to-apples timing** — every parser is timed in its own freshly-started subprocess (smarter_json per version × C/Ruby path, every other parser once), loading only that parser, so no parser's heap, allocator, or GC state can skew another's numbers. The version axis tracks smarter_json regressions and improvements across installs.
4. **Reproducible results** — benchmark output written to timestamped JSON + Markdown so results can be compared across runs and machines.
5. **Self-contained data files** — a corpus of strict-JSON, NDJSON, and JSON5 files (the three [nativejson-benchmark](https://github.com/miloyip/nativejson-benchmark) classics plus larger real-world and edge-case files) ships in `data_files.zip`; unzip once with `rake install` and you're ready to go.

---

## Quick Start

> **Git LFS required.** `data_files.zip` (~146 MB) is stored via [Git LFS](https://git-lfs.github.com), since it exceeds GitHub's 100 MB file limit. Install it **before** cloning so the zip comes down for real:
>
> ```bash
> brew install git-lfs   # or your platform's package
> git lfs install        # once per machine
> ```
>
> If you already cloned without it and `data_files.zip` is a ~134-byte text pointer, just run `git lfs install && git lfs pull` to fetch the real file.

```bash
bundle install

# Unzip the benchmark JSON files into data_files/  (data_files.zip comes via Git LFS)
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

The first three are the de-facto standard corpus from Milo Yip's `nativejson-benchmark`; the rest are larger real-world files and edge cases (NDJSON, JSON5, deep nesting, high-precision decimals):

| File | Size | Shape / stresses |
|---|---|---|
| `twitter.json` | ~0.6 MB | Array of tweet objects — Unicode strings, mixed types |
| `citm_catalog.json` | ~1.7 MB | Deep object/array nesting — structure, key handling |
| `canada.json` | ~2.2 MB | One huge GeoJSON polygon — high-precision float coordinates |
| `weather_berlin_2020-2024.json` | ~5.4 MB | Time-series weather data |
| `usgs_earthquakes_month.json` | ~7.2 MB | USGS GeoJSON earthquake feed |
| `config.jsonc` | ~20 MB | Config-style JSON |
| `config.json5` | ~20 MB | JSON5 (comments / trailing commas) — **not strict JSON**, so `JSON.parse` records N/A |
| `string_array.json` | ~98 MB | Large array of strings — string handling |
| `big_decimals.json` | ~143 MB | Many high-precision decimals — BigDecimal vs Float |
| `github_events.json` | ~174 MB | Large array of GitHub event objects |
| `citylots.json` | ~181 MB | Large GeoJSON (SF city lots) — many coordinates |
| `deeply_nested.json` | ~213 MB | Very deep nesting — recursion / stack depth |
| `github_events_100k.ndjson` | ~268 MB | NDJSON — 100k newline-delimited documents (multi-document input) |

They are stored in `data_files.zip` and are **not** checked in as raw `.json` files (the `data_files/` directory is gitignored). `rake install` unzips them. To refresh the zip after changing the set, run `rake zip_data`.

To re-download the three nativejson originals:

```bash
base=https://raw.githubusercontent.com/miloyip/nativejson-benchmark/master/data
for f in canada.json citm_catalog.json twitter.json; do curl -sS -o data_files/$f $base/$f; done
rake zip_data
```

### Enlarging the small files (low-noise measurement)

Several files are too small to time reliably: at their *original* sizes the fastest parser finishes a parse in ~1–4 ms, where timer granularity and OS-scheduling jitter dominate and the cross-parser ratios swing run-to-run. So `data_files.zip` now ships the **already-enlarged** corpus — `rake install` unzips it and you're ready; nothing extra to run. The five small files are grown so the fastest parser clears ~50 ms (twitter/citm → ~50 MB, canada/weather/usgs → ~25 MB). The pristine originals are kept in `data_files.orig.zip` (and `data_files_orig/`).

To regenerate the grown corpus from the originals (e.g. after changing a target size), restore the originals and run `rake grow_data` (`tools/grow_data_files.rb`), which enlarges each file **in place, shape-preserving** (it skips any file already at its target). Re-zip with `rake zip_data`.

Growth keeps each file's original top-level type and grows its own internal data: more `statuses` (twitter), more `features` (usgs), the lone GeoJSON feature replicated (canada), the parallel `hourly` series extended (weather), and every collection grown in proportion (citm). It's cardinality-aware — low-cardinality strings (enums, names, keys) are replicated as-is (their repetition is realistic), high-cardinality free-text strings are varied per copy so duplication doesn't multiply identical strings and flatter dedup/interning parsers, and numbers are replicated. canada uses byte-faithful **textual** replication so its high-precision float text is preserved exactly; the others are re-serialized in their original format (pretty vs minified). A small `config/grown_manifest.json` records what was grown; the report marks every enlarged file's **Size** cell with **§** and footnotes the original → grown sizes.

---

## Adapters

Each parser parses an **in-memory String** (its subprocess reads the file once, then parses that String each iteration), so timings measure parsing, not disk I/O. The parsed Ruby value is compared against `JSON.parse` for equivalence.

| Key | Mechanism | Output | File |
|---|---|---|---|
| `smarter_json/default` | `SmarterJSON.process(s)` (C accelerated) | equivalent | `adapters/smarter_json/default.rb` |
| `smarter_json/ruby_path` | `SmarterJSON.process(s, acceleration: false)` | equivalent | `adapters/smarter_json/ruby_path.rb` |
| `oj/default` | `Oj.load(s)` (default options) | **reference†** | `adapters/oj/default.rb` |
| `oj/strict` | `Oj.load(s, mode: :strict, bigdecimal_load: :float)` | equivalent | `adapters/oj/strict.rb` |
| `oj/compat` | `Oj.load(s, mode: :compat)` | equivalent | `adapters/oj/compat.rb` |
| `json/stdlib` | `JSON.parse(s)` | equivalent (the reference) | `adapters/json/stdlib.rb` |
| `yajl/yajl` | `Yajl::Parser.parse(s)` (opt-in) | equivalent | `adapters/yajl/yajl.rb` |

The **SmarterJSON reference output** for this suite is the JSON stdlib (`JSON.parse`) — the spec-compliant strict-JSON baseline. SmarterJSON's lenient extensions (JSON5/HJSON/Python literals/smart quotes) are out of scope here: the benchmark files and fixtures are all strict JSON, on which SmarterJSON matches `JSON.parse` exactly (verified by the specs).

### Equivalence definition

For strict JSON input, "equivalent" means the parsed Ruby value is deeply equal to `JSON.parse(input)`: same structure, same Hash keys (String keys), same Array order, and the same scalar values with the same classes (Integer stays Integer, Float stays Float).

**smarter_json returns an Array of documents.** As of 0.9.7+, `SmarterJSON.process` always returns an Array — one parsed value per JSON document in the input (it handles NDJSON / concatenated JSON). The equivalence fixtures are single documents, so the smarter_json adapters take the one element (`process(...).first`) to compare against `JSON.parse`. This is an equivalence-spec concern only; the timing path measures `process` directly.

**Known acceptable difference (the `†` adapter):** `Oj.load` with default options uses `bigdecimal_load: :auto`, which loads high-precision decimals as `BigDecimal` rather than `Float`. Its output therefore differs from `JSON.parse` on files with such numbers (e.g. `canada.json`'s coordinates), and BigDecimal allocation makes it slower. `oj/default` is included as a "this is Oj out of the box" data point but is exempt from the equivalence specs. The `oj/strict` (with `:float`) and `oj/compat` adapters are the apples-to-apples, `JSON.parse`-equivalent Oj comparisons.

---

## yajl-ruby setup (optional)

The `yajl/yajl` adapter uses `yajl-ruby`, which is in the Gemfile — run `bundle install`. If `require "yajl"` fails, `available?` returns `false` and the adapter is silently skipped (its equivalence spec is marked pending, not failed).

**Run the suite under `bundle exec`.** There is an unrelated gem literally named `yajl` (a different project) that also answers `require "yajl"` but has no `Yajl::Parser`. Under plain `ruby` it can shadow `yajl-ruby` and make the adapter load but fail to parse; under `bundle exec` the Gemfile's `yajl-ruby` wins. Each parser's timing subprocess inherits the parent's bundler environment, so launching via `bundle exec rake bench` keeps it correct.

---

## SmarterJSON loading and the version axis

For timing, the benchmark measures **installed** smarter_json gems — in an isolated subprocess per version. `SMARTER_JSON_VERSIONS` lists the version(s) to measure; each subprocess activates its specific version (`gem "smarter_json", "= X.Y.Z"`) before loading it, so with several versions installed the loop measures each one rather than just the newest. A preflight check confirms every listed version is installed and **refuses to run if one is missing**, so results are never mislabeled. To measure a version, install it first (`gem install smarter_json -v X.Y.Z`); each version runs in its own subprocess so different installs never collide. (The equivalence *specs* are separate: they load smarter_json from a local checkout at `../smarter_json/lib` if present, so you can verify a work-in-progress parser without installing it.)

The version axis maps onto SmarterJSON's two code paths, selected by `SMARTER_JSON_PATHS` (`[:c]`, `[:rb]`, or both): each version subprocess measures `SmarterJSON.process(content, acceleration: true)` (the `c` samples) and `SmarterJSON.process(content, acceleration: false)` (the `rb` samples). The `smarter_json/default` adapter is sourced from the `c` samples, `smarter_json/ruby_path` from the `rb` samples.

To compare multiple versions, install each one, list them in `SMARTER_JSON_VERSIONS`, and the version loop measures each in its own subprocess. Per-version smarter_json results are cached as canonical files (see the statistics pipeline below), so a version already measured is loaded from cache rather than re-run.

---

## Adding a new adapter

1. Create `adapters/<parser>/<mechanism>.rb` inheriting `Adapters::Base`.
2. Implement `name`, `label`, and `call(content, **opts)`; optionally `available?` (return false if the gem is missing) and `output_type` (`:equivalent` default, or `:reference` for a documented divergence).
3. Add the adapter key to `BenchmarkConfig::ADAPTERS` in `config/benchmark.rb` and a `["adapters/<parser>/<mechanism>", "Adapters::<Module>::<Class>"]` entry to `AdapterSpecs::SPECS` in `tools/adapter_specs.rb` (the single source the in-process registry and the timing worker both build from).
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

Written by `rake bench`: `results/<timestamp>_ruby<X.Y.Z>.raw.json`. Each cell stores the full sample array (one float per iteration) for each `(version, file, c|rb)` and one array per file for every other adapter (each measured in its own subprocess). Carries `cached_versions`, `bench_seed`, and `version_run_order` for reproducibility. Raw JSONs hold no statistics — they are immutable measurement data.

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

- **Process isolation (apples-to-apples).** Every parser is timed in its own freshly-started subprocess that loads only that parser — smarter_json per version × path via the version worker, every other parser via `benchmarks/adapter_worker.rb`. No parser's heap, allocator, or GC state can contaminate another's measurement, and all of them run the *same* timing loop (`tools/measure.rb`), so the numbers are directly comparable.
- **In-memory parsing.** Each parser's subprocess reads the file once, then parses that same in-memory String on every iteration, so disk I/O stays out of the measurement. This is the standard JSON-benchmark methodology (and what nativejson-benchmark does); it's the one intentional difference from `csv-benchmarks`, which re-reads the file each iteration.
- **Warmup.** 2 discarded runs before measurement. C extensions benefit disproportionately from warmup (cold I-cache, branch predictors, object caches), so skipping it understates them.
- **Between iterations.** `GC.start` then `GC.compact` (outside the timed block), applied identically to every parser, to level the heap before each measured parse. GC stays enabled *during* the parse, so any collection a parser's own allocation triggers mid-parse is counted (a real, parser-attributable cost).
- **Provenance.** Every JSON records `cpu`, `ruby`, `cached_versions`, `version_run_order`, and `bench_seed`.

---

## Configuration

All parameters live in `config/benchmark.rb`:

| Constant | Default | Effect |
|---|---|---|
| `WARMUP` | `2` | Discarded warm-up runs before measurement |
| `ITERATIONS` | `40` | Measured runs; all samples stored, reported value via `STATS_METHOD` |
| `ADAPTERS` | all | Which parsers to run (or `ADAPTERS=key1,key2` env) |
| `SMARTER_JSON_VERSIONS` | one version | Installed smarter_json version(s) to measure; preflight refuses to run on a mismatch |
| `SMARTER_JSON_PATHS` | `[:c]` | Which smarter_json paths to time: `:c` (acceleration on), `:rb` (off), or both |
| `SMARTER_JSON_OPTIONS` | `{}` | Extra options merged into every timed `SmarterJSON.process` call |
| `SMARTER_JSON_PER_FILE_OPTIONS` | `{}` | Per-file arrays of extra option-sets — each adds an extra smarter_json-only result row |
| `FILE_OPTIONS` | `{}` | Per-file parse options for the non-smarter adapters (most ignore them) |

---

## Available rake tasks

```
rake install                            # Unzip JSON benchmark files (alias for unzip_data)
rake grow_data                          # Enlarge the small files to a low-noise size (run after install)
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
│   ├── run_all.rb             # orchestrates timing + assembly → *.raw.json
│   ├── adapter_worker.rb      # times ONE adapter in its own subprocess
│   ├── format_results.rb      # JSON → Markdown tables
│   ├── compare_parsers.rb     # quick stdout-only cross-parser table
│   ├── chart_versions.rb      # SVG (versions + adapters)
│   ├── chart_speedup.rb       # SVG bar chart
│   ├── progress.rb / eta.rb
├── tools/
│   ├── measure.rb             # the one shared timing loop (warmup/iterations/GC)
│   ├── adapter_specs.rb       # key → (file, class) for building one adapter
│   ├── variant_helpers.rb     # per-file option variants + superscript markers
│   ├── output_inspect.rb      # detect BigDecimal in parsed output (≠ marker)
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
