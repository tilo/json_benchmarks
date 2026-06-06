# frozen_string_literal: true

require "json"

# Add project root to load path so `require "adapters/..."` works.
root = File.expand_path("..", __dir__)
$LOAD_PATH.unshift(root) unless $LOAD_PATH.include?(root)

# SmarterJSON: load from the local checkout if Bundler hasn't already put it on the
# path (so specs run with or without `bundle exec`).
smarter_lib = File.expand_path("../smarter_json/lib", root)
$LOAD_PATH.unshift(smarter_lib) if Dir.exist?(smarter_lib) && !$LOAD_PATH.include?(smarter_lib)

require "adapters/smarter_json/default"
require "adapters/smarter_json/ruby_path"
require "adapters/oj/default"
require "adapters/oj/strict"
require "adapters/oj/compat"
require "adapters/json/stdlib"
require "adapters/yajl/yajl"

require "support/equivalence_helper"

RSpec.configure do |config|
  config.expect_with :rspec do |c|
    c.syntax = :expect
  end

  config.order = :random
  config.seed  = rand(0xFFFF)
end
