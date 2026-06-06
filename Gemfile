# frozen_string_literal: true

source "https://rubygems.org"

gem "json"          # stdlib JSON parser (equivalence reference)
gem "oj"            # fast C-extension JSON parser
gem "rspec"
gem "rake"
gem "benchmark"
gem "benchmark-ips" # optional — main harness uses Benchmark.realtime

# yajl-ruby: optional. Uncomment and `bundle install` to enable the Yajl adapter.
gem "yajl-ruby"

# SmarterJSON is NOT a Gemfile dependency. It is loaded from a local checkout via
# $LOAD_PATH (default ../smarter_json/lib; override with SMARTER_JSON_LIB). This mirrors
# how csv_benchmarks loads ZSV from a local build, and lets the version loop in
# benchmarks/run_all.rb load a specific smarter_json checkout in an isolated
# subprocess. See config/benchmark.rb (SMARTER_JSON_LIB / SMARTER_JSON_VERSION_LIBS).
