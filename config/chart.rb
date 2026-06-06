# frozen_string_literal: true
#
# config/chart.rb — Chart configuration for benchmarks/chart_versions.rb
#
# Two mutually exclusive chart types:
#
#   type: :versions  — compares SmarterJSON versions C-to-C and/or Ruby-to-Ruby.
#                      baseline = oldest version in the list.
#                      paths: [:c]       — C-accelerated only
#                      paths: [:rb]      — Ruby path only
#                      paths: [:c, :rb]  — both (default)
#
#   type: :adapters  — compares adapters against a specific SmarterJSON version
#                      (C accelerated). baseline_version + baseline_path must
#                      be present in version_timings of the results JSON.
#
# Usage:
#   ruby benchmarks/chart_versions.rb versions
#   ruby benchmarks/chart_versions.rb adapters results/2026-05-29_1430_ruby3.4.7.raw.json
#   rake chart_versions
#   rake chart_adapters results/2026-05-29_1430_ruby3.4.7.raw.json

module ChartConfig
  # Colors assigned to series in order (C-accelerated, Ruby path, additional versions…)
  SERIES_COLORS = %w[#1565C0 #BF360C #2E7D32 #6A1B9A #E65100 #00838F].freeze

  CHARTS = {
    "versions" => {
      title:    "SmarterJSON improvements",
      type:     :versions,
      paths:    [:c, :rb],    # :c, :rb, or both [:c, :rb]
      versions: %w[
        1.1.0
      ],
    },

    "adapters" => {
      title:            "JSON parser comparison",
      type:             :adapters,
      # Baseline: SmarterJSON C-accelerated for this version
      baseline_version: "1.1.0",
      baseline_path:    :c,
      # Adapter names must match adapter #name in the results JSON
      adapters: [
        "Oj.load (strict, float)",
        "Oj.load (compat)",
        "JSON.parse (stdlib)",
        "Yajl::Parser (yajl-ruby)",
        "SmarterJSON.process (no acceleration)",
      ],
    },
  }.freeze
end
