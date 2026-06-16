#!/usr/bin/env ruby
# frozen_string_literal: true
#
# benchmarks/run_all.rb — Run all available adapters against all data_files/
#
# The SmarterJSON version used is the highest in BenchmarkConfig::SMARTER_JSON_VERSIONS.
# Gemfile.lock is irrelevant — the version is taken from config/benchmark.rb and
# loaded in an isolated subprocess from its configured lib path.
#
# Each file is read into memory ONCE; every adapter parses the same in-memory
# String, so timings measure JSON parsing, not file I/O. (This is the one
# intentional difference from csv_benchmarks, which re-reads the file each
# iteration — for JSON, in-memory parsing is the standard methodology and
# avoids dominating the measurement with disk reads.)
#
# Saves raw timing results to results/YYYY-MM-DD_HHMM_rubyX.Y.Z.raw.json.
# To format results into Markdown tables, run:
#   ruby benchmarks/format_results.rb
#
# Usage:
#   ruby benchmarks/run_all.rb
#   bundle exec ruby benchmarks/run_all.rb

require "benchmark"
require "fileutils"
require "json"
require "tmpdir"

# ── Ctrl-C handling ──────────────────────────────────────────────────────────
# First Ctrl-C: set $shutdown_requested; loops break at iteration boundaries so
# ensure blocks still run and partial results are saved. Second Ctrl-C: hard exit.
$shutdown_requested = false
Signal.trap("INT") do
  if $shutdown_requested
    $stderr.puts "\n\nSecond interrupt — force exiting."
    Process.exit!(130)
  end
  $shutdown_requested = true
  $stderr.puts "\n\nInterrupt received — finishing current step and saving partial results... (Ctrl-C again to force exit)"
end

root = File.expand_path("..", __dir__)
$LOAD_PATH.unshift(root)

# Files enlarged by `rake grow_data` (filename => {original_bytes, grown_bytes, target_mb}),
# so the report can mark them. Empty/absent if the corpus wasn't grown.
ENLARGED_FILES = begin
  mp = File.join(root, "config", "grown_manifest.json")
  File.exist?(mp) ? JSON.parse(File.read(mp)) : {}
rescue StandardError
  {}
end

require_relative "../config/benchmark"
require_relative "../tools/merge_helpers"
require_relative "../tools/variant_helpers"
require_relative "progress"
require_relative "eta"

# ── Parameters ────────────────────────────────────────────────────────────────

SMARTER_JSON_VERSIONS = BenchmarkConfig::SMARTER_JSON_VERSIONS
HIGHEST_VERSION    = SMARTER_JSON_VERSIONS.max_by { |v| Gem::Version.new(v) }
WARMUP             = BenchmarkConfig::WARMUP
ITERATIONS         = BenchmarkConfig::ITERATIONS
FILE_OPTIONS       = BenchmarkConfig::FILE_OPTIONS
SMARTER_JSON_PATHS    = BenchmarkConfig::SMARTER_JSON_PATHS
SMARTER_JSON_OPTIONS  = BenchmarkConfig::SMARTER_JSON_OPTIONS
SMARTER_JSON_PER_FILE_OPTIONS = BenchmarkConfig::SMARTER_JSON_PER_FILE_OPTIONS

# ── Preflight: every configured smarter_json version must be installed ─
#
# Each per-version subprocess activates a specific version, so all listed
# versions have to exist in this gemset. We check (and install) in the SAME
# unbundled environment the subprocess uses, so `bundle exec` doesn't hide gems.
# A missing version is installed from RubyGems; if that fails, we stop here —
# before measuring anything — rather than silently dropping the version.

unless SMARTER_JSON_VERSIONS.empty?
  unbundled = lambda do |&blk|
    (defined?(Bundler) && Bundler.respond_to?(:with_unbundled_env)) ? Bundler.with_unbundled_env(&blk) : blk.call
  end

  SMARTER_JSON_VERSIONS.each do |v|
    unbundled.call do
      next if system("gem", "list", "-i", "smarter_json", "-v", v, out: File::NULL, err: File::NULL)

      $stderr.puts "smarter_json #{v} is not installed — installing from RubyGems (gem install smarter_json --version #{v})..."
      unless system("gem", "install", "smarter_json", "--version", v)
        $stderr.puts "ERROR: could not install smarter_json #{v} from RubyGems."
        $stderr.puts "Check the version exists (`gem list smarter_json --remote --all`) and your network / install permissions, or remove #{v} from SMARTER_JSON_VERSIONS in config/benchmark.rb."
        exit 1
      end
    end
  end
end

# ── JSON file list ──────────────────────────────────────────────────────────

JSON_FILES = Dir[File.join(root, "data_files", "*.*json*")].sort

if JSON_FILES.empty?
  warn "No JSON files found in data_files/. Run 'rake install' to unzip data_files.zip."
  exit 1
end


SIZE_BYTES = JSON_FILES.each_with_object({}) do |fp, h|
  h[File.basename(fp)] = File.size(fp)
end.freeze

# ── Load adapters ─────────────────────────────────────────────────────────────
#
# Adapters are built in-process ONLY for metadata: names, labels, accepts?,
# availability, equivalence bookkeeping. Timing never happens in this process —
# each non-smarter_json adapter is timed in its own fresh subprocess by
# benchmarks/adapter_worker.rb, and smarter_json by the per-version worker below.
# That gives every parser the same lean, freshly-started measurement context.

require_relative "../tools/adapter_specs"

ADAPTER_REGISTRY = AdapterSpecs::SPECS.keys.to_h { |key| [key, AdapterSpecs.build(key)] }.freeze
ADAPTER_KEY_FOR  = ADAPTER_REGISTRY.invert.freeze   # adapter instance => key

# smarter_json adapters are sourced from the per-version subprocess, never run
# in-process. Used to identify which adapters to skip in the in-process loop.
SMARTER_JSON_ADAPTER_CLASSES = [
  Adapters::SmarterJSONAdapter::Default,
  Adapters::SmarterJSONAdapter::RubyPath,
].freeze

def smarter_json_adapter?(adapter)
  SMARTER_JSON_ADAPTER_CLASSES.any? { |klass| adapter.is_a?(klass) }
end

ALL_ADAPTERS = BenchmarkConfig::ADAPTERS.filter_map { |key| ADAPTER_REGISTRY[key] }.freeze
# smarter_json adapters are "available" by virtue of the version subprocess; the
# in-process availability check only matters for the parsers we run in-process.
ADAPTERS = ALL_ADAPTERS.select { |a| smarter_json_adapter?(a) || a.available? }

ALL_ADAPTERS.reject { |a| smarter_json_adapter?(a) || a.available? }
            .each { |a| warn "SKIP: #{a.name} (not available)" }

# ── Determine cached vs to-be-run versions ───────────────────────────────────
#
# A version is loaded from cache if results/smarter_json_<version>.json exists and
# isn't being force-recomputed.
#   RECOMPUTE_VERSIONS=1.1.0 rake bench
#   RECOMPUTE_VERSIONS=all   rake bench

recompute_env = ENV.fetch("RECOMPUTE_VERSIONS", "").split(",").map(&:strip)
recompute_all = recompute_env.include?("all")

versions_to_run = SMARTER_JSON_VERSIONS.reject do |version|
  canonical_path = File.join(root, "results", "smarter_json_#{version}.json")
  !recompute_all && !recompute_env.include?(version) && File.exist?(canonical_path)
end

# ── Runtime estimate from prior run ──────────────────────────────────────────

in_process_per_file = JSON_FILES.each_with_object({}) do |fp, h|
  filename  = File.basename(fp)
  file_opts = FILE_OPTIONS.fetch(filename, {})
  h[filename] = ADAPTERS.reject { |a| smarter_json_adapter?(a) || !a.accepts?(**file_opts) }.map(&:name)
end

eta = EtaEstimator.new(
  results_dir: File.join(root, "results"),
  warmup:      WARMUP,
  iterations:  ITERATIONS
).estimate(
  in_process_per_file: in_process_per_file,
  versions_to_run:     versions_to_run
)

total_start = Time.now
estimated_end = nil

if eta
  total_str = EtaEstimator.format(eta[:total_seconds])
  ver_str   = EtaEstimator.format(eta[:version_seconds])
  ada_str   = EtaEstimator.format(eta[:adapter_seconds])
  estimated_end = total_start + eta[:total_seconds]
  $stderr.puts "Estimated runtime: ~#{total_str}   (version phase #{ver_str}, adapter phase #{ada_str})   est. end: #{estimated_end.strftime('%Y-%m-%d %H:%M:%S')}"
  eta[:per_version_sources].each { |v, src| $stderr.puts "    #{v.ljust(15)} ← #{src}" }
  eta[:missing_versions].each do |v|
    fb = eta[:fallback_used][v]
    msg = fb ? "estimated from closest available: #{fb}" : "no fallback available"
    $stderr.puts "    #{v.ljust(15)} ← (no historical data; #{msg})"
  end
else
  $stderr.puts "Estimated runtime: (no prior raw runs in results/)"
end

$stderr.puts "Start time: #{total_start.strftime('%Y-%m-%d %H:%M:%S')}"

# ── Multi-version SmarterJSON benchmarking ───────────────────────────────────────
#
# Each version runs in a fresh Ruby subprocess (via system) so that multiple
# smarter_json checkouts can be loaded without conflict. Each subprocess reads each
# file once, then measures SmarterJSON.process(content) (C) and
# SmarterJSON.process(content, acceleration: false) (Ruby). Results are written to a
# temp JSON file and read back by the parent.

version_timings  = {}
version_bigdecimal = {}  # version => { filename => true if DEFAULT options produce BigDecimal }
cached_versions  = []   # versions whose timings were loaded from canonical cache

unless SMARTER_JSON_VERSIONS.empty?
  # BENCH_ORDER=random (default) | fixed | reverse ; BENCH_SEED=N to reproduce.
  order_mode = ENV["BENCH_ORDER"] || (ENV["BENCH_SHUFFLE"] == "0" ? "fixed" : "random")
  iteration_order = SMARTER_JSON_VERSIONS.dup
  bench_seed = nil

  case order_mode
  when "random"
    if iteration_order.size > 1
      bench_seed = (ENV["BENCH_SEED"] || Random.new_seed).to_i
      iteration_order.shuffle!(random: Random.new(bench_seed))
      $stderr.puts "Version order: random (seed: #{bench_seed}; BENCH_SEED=N to reproduce)"
    else
      $stderr.puts "Version order: single version, no shuffling needed"
    end
  when "fixed"
    $stderr.puts "Version order: fixed (config order)"
  when "reverse"
    iteration_order.reverse!
    $stderr.puts "Version order: reversed config order"
  else
    warn "WARNING: unknown BENCH_ORDER=#{order_mode.inspect}; falling back to config order"
  end
  $stderr.puts "  #{iteration_order.join(' → ')}"

  skipped_paths = [:c, :rb] - SMARTER_JSON_PATHS
  path_labels   = { c: "C accelerated (acceleration: true)", rb: "Ruby (acceleration: false)" }
  $stderr.puts "SmarterJSON paths measured: #{SMARTER_JSON_PATHS.map { |p| path_labels[p] }.join(', ')}"
  $stderr.puts "  NOT measured (skipped): #{skipped_paths.map { |p| path_labels[p] }.join(', ')}" unless skipped_paths.empty?

  version_run_order = iteration_order.dup
  progress_path = File.expand_path("progress.rb", __dir__)
  variant_helpers_path = File.expand_path("../tools/variant_helpers.rb", __dir__)
  output_inspect_path  = File.expand_path("../tools/output_inspect.rb", __dir__)
  measure_path         = File.expand_path("../tools/measure.rb", __dir__)

  iteration_order.each do |version|
    break if $shutdown_requested
    canonical_path = File.join(root, "results", "smarter_json_#{version}.json")

    if !recompute_all && !recompute_env.include?(version) && File.exist?(canonical_path)
      cached = JSON.parse(File.read(canonical_path))
      version_timings[version] = cached.dig("version_timings", version) || {}
      cached_versions << version
      $stderr.puts "  SmarterJSON #{version}... loaded from #{File.basename(canonical_path)}"
      next
    end

    tmp_path = File.join(Dir.tmpdir, "json_bench_ver_#{version}_#{Process.pid}.json")

    script = <<~RUBY
      require "benchmark"
      require "json"
      require #{progress_path.inspect}
      require #{variant_helpers_path.inspect}
      require #{output_inspect_path.inspect}
      require #{measure_path.inspect}

      # One-line, length-capped error string so a parser exception never echoes
      # a chunk of the offending file across STDERR.
      def sanitize_error(error, limit: 100)
        msg = error.message.to_s.dup.force_encoding(Encoding::UTF_8).scrub.gsub(/\\s+/, " ").strip
        msg = "\#{msg[0, limit]}…" if msg.length > limit
        "\#{error.class}: \#{msg}"
      end

      # Activate the SPECIFIC requested version, then load it. Several smarter_json
      # versions may be installed; without the explicit `gem` activation, `require`
      # loads the highest one, so every iteration would measure that single version.
      begin
        gem "smarter_json", "= #{version}"
        require "smarter_json"
      rescue Gem::LoadError => e
        File.write(#{tmp_path.inspect}, JSON.generate({ version: #{version.inspect}, error: "smarter_json #{version} is not installed in this Ruby/gemset (\#{e.message}). Install it with `gem install smarter_json -v #{version}`, or remove #{version} from SMARTER_JSON_VERSIONS.", timings: {} }))
        exit 1
      rescue LoadError => e
        File.write(#{tmp_path.inspect}, JSON.generate({ version: #{version.inspect}, error: "could not load smarter_json (\#{e.message}). It must be installed in this Ruby/gemset — run `gem install smarter_json -v #{version}` (`gem env` shows the active GEM_PATH).", timings: {} }))
        exit 1
      end

      # Safety net: confirm the activated version is the one we asked for.
      if SmarterJSON::VERSION != #{version.inspect}
        File.write(#{tmp_path.inspect}, JSON.generate({ version: #{version.inspect}, error: "loaded smarter_json is \#{SmarterJSON::VERSION} but requested #{version} — gem activation did not select the expected version.", timings: {} }))
        exit 1
      end

      # Refuse to record Ruby timings under the :c (C-accelerated) path. If the C
      # extension is not compiled/loaded, SmarterJSON.process(..., acceleration: true)
      # silently runs the pure-Ruby parser — which would mislabel Ruby numbers as
      # C. Fail loud rather than measure the wrong thing.
      if #{SMARTER_JSON_PATHS.include?(:c)} && !SmarterJSON::HAS_ACCELERATION
        File.write(#{tmp_path.inspect}, JSON.generate({ version: #{version.inspect}, acceleration_missing: true, error: "SmarterJSON::HAS_ACCELERATION is false — the installed smarter_json gem (\#{SmarterJSON::VERSION}) has no compiled C extension. SMARTER_JSON_PATHS includes :c, but acceleration: true would silently fall back to the pure-Ruby parser, recording Ruby timings under the C label. Reinstall smarter_json so its C extension compiles on install, or remove :c from SMARTER_JSON_PATHS in config/benchmark.rb.", timings: {} }))
        exit 1
      end

      json_files = JSON.parse(#{JSON.generate(JSON_FILES).inspect})
      size_bytes = JSON.parse(#{JSON.generate(SIZE_BYTES).inspect})
      warmup     = #{WARMUP}
      iterations = #{ITERATIONS}
      smarter_paths    = #{SMARTER_JSON_PATHS.inspect}
      smarter_opts     = #{SMARTER_JSON_OPTIONS.inspect}
      per_file_opts    = #{SMARTER_JSON_PER_FILE_OPTIONS.inspect}
      per_path_iter = warmup + iterations
      timings       = {}
      bigdecimal_default = {}   # filename => true if DEFAULT options produce BigDecimal

      json_files.each_with_index do |filepath, i|
        filename = File.basename(filepath)
        content  = File.read(filepath, encoding: "UTF-8")
        bytes    = size_bytes[filename] || content.bytesize

        size_str = "\#{(bytes / 1024.0 / 1024).round(2)} MB"

        # Detect whether the DEFAULT options (the plain row) yield BigDecimal for
        # this file. If so, JSON/Yajl (always Float) are an apples-to-oranges
        # speed comparison on that row — the report marks them with "≠".
        begin
          default_obj = SmarterJSON.process(content, **smarter_opts, acceleration: smarter_paths.include?(:c))
          bigdecimal_default[filename] = OutputInspect.contains_bigdecimal?(default_obj)
          default_obj = nil
        rescue StandardError
          bigdecimal_default[filename] = false
        end

        # Each option-set for this file is timed as its own labeled run. Files
        # without per-file options yield a single run under the plain filename.
        VariantHelpers.smarter_variants(filename, smarter_opts, per_file_opts).each do |variant|
          label = variant[:label]
          opts  = variant[:options]
          begin
            if smarter_paths.include?(:c)
              cp = BenchmarkProgress.new(
                file_index: i + 1, total_files: json_files.size, filename: label,
                size: size_str, total_iterations: per_path_iter,
                label: "  SmarterJSON #{version} [C  path (acceleration: true) ]"
              )
              cp.start
              c_samples = Measure.run(warmup: warmup, iterations: iterations, on_tick: cp.method(:tick)) do
                SmarterJSON.process(content, **opts, acceleration: true)
              end
              cp.done
            else
              c_samples = []
            end

            if smarter_paths.include?(:rb)
              rp = BenchmarkProgress.new(
                file_index: i + 1, total_files: json_files.size, filename: label,
                size: size_str, total_iterations: per_path_iter,
                label: "  SmarterJSON #{version} [Rb path (acceleration: false)]"
              )
              rp.start
              rb_samples = Measure.run(warmup: warmup, iterations: iterations, on_tick: rp.method(:tick)) do
                SmarterJSON.process(content, **opts, acceleration: false)
              end
              rp.done
            else
              rb_samples = []
            end

            timings[label] = { c_samples: c_samples, rb_samples: rb_samples }
          rescue StandardError => e
            $stderr.puts "\\n    ERROR on \#{label}: \#{sanitize_error(e)}"
            timings[label] = { c_samples: [], rb_samples: [] }
          end
        end
      end

      File.write(#{tmp_path.inspect}, JSON.generate({ version: #{version.inspect}, timings: timings, bigdecimal_default: bigdecimal_default }))
    RUBY

    script_path = File.join(Dir.tmpdir, "json_bench_ver_#{version}_#{Process.pid}.rb")
    File.write(script_path, script)
    exit_ok = if defined?(Bundler)
      Bundler.with_unbundled_env { system(RbConfig.ruby, script_path) }
    else
      system(RbConfig.ruby, script_path)
    end
    exit_status = $?.exitstatus

    begin
      data = JSON.parse(File.read(tmp_path))
      if data["acceleration_missing"]
        # Hard stop: a warning would scroll past and we'd compare against Ruby
        # numbers mislabeled as C. The ensure block below cleans up temp files.
        abort "ERROR: SmarterJSON #{version} — #{data["error"]}"
      elsif data["error"] || !exit_ok
        reason = data["error"] || "subprocess exited with status #{exit_status}"
        warn "  SmarterJSON #{version}... FAILED: #{reason}"
        version_timings[version] = {}
      else
        version_timings[version] = data["timings"] || {}
        version_bigdecimal[version] = data["bigdecimal_default"] || {}
        $stderr.puts "  SmarterJSON #{version}... WARNING: empty timings" if version_timings[version].empty?
      end
    rescue StandardError => e
      warn "  SmarterJSON #{version}... FAILED to read results: #{e.message}"
      version_timings[version] = {}
    ensure
      FileUtils.rm_f(tmp_path)
      FileUtils.rm_f(script_path)
    end
  end
end

# ── Validate timings for SmarterJSON adapters ────────────────────────────────────
#
# The smarter_json/* adapters do NOT execute in-process — that would measure
# whatever Bundler resolved, not the version specified in config. Their timings
# come from version_timings[HIGHEST_VERSION], measured in the subprocess above.

smarter_in_adapters = BenchmarkConfig::ADAPTERS.any? { |k| k.start_with?("smarter_json/") }

if smarter_in_adapters && HIGHEST_VERSION
  hv_timings = version_timings[HIGHEST_VERSION]
  if hv_timings.nil? || hv_timings.empty?
    abort "ERROR: smarter_json adapter benchmarks require version_timings[#{HIGHEST_VERSION.inspect}] " \
          "to be populated. Ensure #{HIGHEST_VERSION} is in SMARTER_JSON_VERSIONS in config/benchmark.rb."
  end
end

# ── Helpers ───────────────────────────────────────────────────────────────────

# Build a smarter_json result cell from a subprocess timings cell, for one path
# ("c" or "rb"). Mirrors the in-process adapter cell shape so format_results
# treats it identically. Returns an N/A-rendering cell when the timings are empty.
def smarter_cell(cell, path, bytes)
  cell ||= {}
  adapter_cell = { bytes_per_sec: nil }
  if cell["#{path}_runs"].is_a?(Array) && !cell["#{path}_runs"].empty?
    adapter_cell[:time_runs] = cell["#{path}_runs"]
  elsif cell["#{path}_samples"].is_a?(Array) && !cell["#{path}_samples"].empty?
    adapter_cell[:time_samples] = cell["#{path}_samples"]
  end
  t = MergeHelpers.cell_value(cell, path)
  adapter_cell[:bytes_per_sec] = t ? bytes / t : nil
  adapter_cell
end

# One-line description of a merged option-set for the variant footnote.
def format_variant_options(opts)
  return "(no options)" if opts.nil? || opts.empty?
  opts.map { |k, v| "#{k}: #{v.inspect}" }.join(", ")
end

# Time one adapter in its own fresh subprocess (benchmarks/adapter_worker.rb),
# so it is measured under the same lean-process conditions as smarter_json.
# Returns { filename => [samples] } (empty hash if the worker failed / the gem
# was unavailable). The worker inherits this process's environment, so it loads
# the same gem versions the report names.
def run_adapter_worker(adapter_key, files)
  worker_path = File.expand_path("adapter_worker.rb", __dir__)
  slug        = adapter_key.tr("/", "_")
  out_path    = File.join(Dir.tmpdir, "json_bench_adapter_#{slug}_#{Process.pid}.json")
  config_path = File.join(Dir.tmpdir, "json_bench_adapter_#{slug}_#{Process.pid}.bin")

  File.binwrite(config_path, Marshal.dump(
    adapter_key: adapter_key, warmup: WARMUP, iterations: ITERATIONS,
    output_path: out_path, files: files
  ))

  ok = system(RbConfig.ruby, worker_path, config_path)
  if ok && File.exist?(out_path)
    data = JSON.parse(File.read(out_path))
    warn "  #{adapter_key}... gem unavailable in worker" if data["available"] == false
    data["timings"] || {}
  else
    warn "  #{adapter_key}... worker failed (exit #{$?&.exitstatus})"
    {}
  end
ensure
  FileUtils.rm_f(out_path) if out_path
  FileUtils.rm_f(config_path) if config_path
end

def format_duration(seconds)
  total = seconds.round
  h, rem = total.divmod(3600)
  m, s = rem.divmod(60)
  if h > 0
    "#{h}h #{m}m #{s}s"
  elsif m > 0
    "#{m}m #{s}s"
  else
    "#{seconds.round(1)}s"
  end
end

# ── Run adapter benchmarks ────────────────────────────────────────────────────

results = {}
variant_options = {}   # filename => ["opts string", ...]; populated only for varied files
adapter_samples = {}   # adapter.name => { filename => [samples] }, from the per-adapter workers

begin
  # ── Time each non-smarter_json adapter in its own fresh subprocess ──────────
  # (smarter_json is timed by the per-version worker above.) Each adapter only
  # measures the files it accepts; the rest are recorded N/A in the assembly below.
  ADAPTERS.reject { |a| smarter_json_adapter?(a) }.each do |adapter|
    break if $shutdown_requested
    files = JSON_FILES.filter_map do |fp|
      fn   = File.basename(fp)
      opts = FILE_OPTIONS.fetch(fn, {})
      next unless adapter.accepts?(**opts)
      { path: fp, filename: fn, bytes: SIZE_BYTES[fn], opts: opts }
    end
    adapter_samples[adapter.name] = run_adapter_worker(ADAPTER_KEY_FOR[adapter], files)
  end

  JSON_FILES.each_with_index do |filepath, i|
    break if $shutdown_requested
    filename = File.basename(filepath)
    bytes    = SIZE_BYTES[filename]
    results[filename] = { _bytes: bytes }

    # Every file is measured once with the default options on its plain row.
    # Files with per-file option-sets get extra smarter_json-only rows below
    # (variants.drop(1)); the other parsers stay on the plain row only.
    variants    = VariantHelpers.smarter_variants(filename, SMARTER_JSON_OPTIONS, SMARTER_JSON_PER_FILE_OPTIONS)
    extra_variants = variants.drop(1)

    file_opts = FILE_OPTIONS.fetch(filename, {})

    ADAPTERS.each do |adapter|
      unless adapter.accepts?(**file_opts)
        results[filename][adapter.name] = { time_samples: [], bytes_per_sec: nil }
        next
      end

      # smarter_json adapters: source samples from version_timings[HIGHEST_VERSION].
      # The plain row is the default-options run (always measured).
      if smarter_json_adapter?(adapter)
        path = adapter.is_a?(Adapters::SmarterJSONAdapter::Default) ? "c" : "rb"
        cell = version_timings.dig(HIGHEST_VERSION, filename)
        results[filename][adapter.name] = smarter_cell(cell, path, bytes)
        next
      end

      # Non-smarter_json adapters: samples come from this adapter's subprocess.
      samples = adapter_samples.dig(adapter.name, filename) || []
      t = MergeHelpers.within_run_stat(samples)
      results[filename][adapter.name] = { time_samples: samples, bytes_per_sec: t ? bytes / t : nil }
    end

    # Files with per-file option-sets: add one smarter_json-only row per extra
    # option-set. The other parsers are already on the plain row above, so they
    # are N/A here.
    unless extra_variants.empty?
      variant_options[filename] = extra_variants.map { |v| format_variant_options(v[:options]) }
      extra_variants.each do |variant|
        label = variant[:label]
        row   = { _bytes: bytes }
        ADAPTERS.each do |adapter|
          if smarter_json_adapter?(adapter)
            path = adapter.is_a?(Adapters::SmarterJSONAdapter::Default) ? "c" : "rb"
            cell = version_timings.dig(HIGHEST_VERSION, label)
            row[adapter.name] = smarter_cell(cell, path, bytes)
          else
            row[adapter.name] = { bytes_per_sec: nil }   # other parsers: N/A on variant rows
          end
        end
        results[label] = row
      end
    end
  end
ensure
  if $shutdown_requested
    $stderr.puts "Interrupted: skipping JSON write and symlink update."
  else
    begin
      oj_version   = (defined?(Oj) ? (Oj::VERSION rescue "?") : (Gem.loaded_specs["oj"]&.version&.to_s || "n/a"))
      json_version = (defined?(JSON) ? (JSON::VERSION rescue "?") : "?")
      yajl_version = (Gem.loaded_specs["yajl-ruby"]&.version&.to_s || "n/a")

      FileUtils.mkdir_p(File.join(root, "results"))
      timestamp = Time.now.strftime("%Y-%m-%d_%H%M")
      ruby_tag  = "ruby#{RUBY_VERSION}"

      json_path = File.join(root, "results", "#{timestamp}_#{ruby_tag}.raw.json")
      File.write(json_path, JSON.pretty_generate(
        ruby:                   RUBY_VERSION,
        platform:               RUBY_PLATFORM,
        cpu:                    (MergeHelpers.cpu_info rescue RUBY_PLATFORM),
        smarter_json:              HIGHEST_VERSION,
        oj:                     oj_version,
        json:                   json_version,
        yajl:                   yajl_version,
        warmup:                 WARMUP,
        iterations:             ITERATIONS,
        stats_method:           MergeHelpers.stats_method.to_s,
        timestamp:              Time.now.strftime("%Y-%m-%d %H:%M:%S"),
        total_elapsed_seconds:  (Time.now - total_start).round(1),
        adapter_labels:         (ADAPTERS rescue []).each_with_object({}) { |a, h| h[a.name] = a.label },
        smarter_json_versions:     SMARTER_JSON_VERSIONS,
        bench_seed:             (bench_seed rescue nil),
        version_run_order:      (version_run_order rescue []),
        cached_versions:        (cached_versions rescue []),
        version_timings:        (version_timings rescue {}),
        variant_options:        (variant_options rescue {}),
        bigdecimal_default:     ((version_bigdecimal[HIGHEST_VERSION] rescue nil) || {}),
        enlarged_files:         ENLARGED_FILES,
        results:                (results rescue {})
      ))
      $stderr.puts "JSON saved to: #{json_path}"

      symlink_path = File.join(root, "results", "latest.json")
      File.delete(symlink_path) if File.symlink?(symlink_path)
      File.symlink(File.basename(json_path), symlink_path)
      $stderr.puts "Symlink updated: results/latest.json -> #{File.basename(json_path)}"
    rescue StandardError => write_err
      warn "ERROR writing results JSON: #{write_err.class}: #{write_err.message}"
      warn write_err.backtrace.first(10).join("\n") if write_err.backtrace
    end
  end

  actual_end = Time.now
  $stderr.puts ""
  $stderr.puts "Start time:     #{total_start.strftime('%Y-%m-%d %H:%M:%S')}"
  $stderr.puts "Est. end time:  #{estimated_end ? estimated_end.strftime('%Y-%m-%d %H:%M:%S') : '(no estimate)'}"
  $stderr.puts "Actual end:     #{actual_end.strftime('%Y-%m-%d %H:%M:%S')}"
  $stderr.puts "Total elapsed:  #{format_duration(actual_end - total_start)}"
end
