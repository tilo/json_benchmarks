# frozen_string_literal: true
#
# tools/adapter_specs.rb — Adapter key → (file, class) lookup, as DATA only.
#
# Requiring this file loads no adapter and no parser gem; it is just the map. A
# timing worker can therefore call AdapterSpecs.build(key) to load exactly ONE
# adapter (and only that parser's gem), keeping the worker process lean so every
# parser is measured in an identical, uncontaminated context.
#
# This is the single source of the key → class wiring; run_all.rb builds its full
# in-process registry from the same map, so the two can never drift.

module AdapterSpecs
  # key => [require_path, fully-qualified class name]
  SPECS = {
    "smarter_json/default"   => ["adapters/smarter_json/default",   "Adapters::SmarterJSONAdapter::Default"],
    "smarter_json/ruby_path" => ["adapters/smarter_json/ruby_path", "Adapters::SmarterJSONAdapter::RubyPath"],
    "oj/default"             => ["adapters/oj/default",             "Adapters::Oj::Default"],
    "oj/strict"              => ["adapters/oj/strict",              "Adapters::Oj::Strict"],
    "oj/compat"              => ["adapters/oj/compat",              "Adapters::Oj::Compat"],
    "json/stdlib"            => ["adapters/json/stdlib",            "Adapters::JSONAdapter::Stdlib"],
    "yajl/yajl"              => ["adapters/yajl/yajl",              "Adapters::Yajl::Parser"],
  }.freeze

  module_function

  # Require and instantiate a single adapter by key. Loads only that adapter's
  # file (and, via the adapter, only that parser's gem). Raises KeyError on an
  # unknown key.
  def build(key)
    path, class_name = SPECS.fetch(key)
    require path
    class_name.split("::").inject(Object) { |mod, name| mod.const_get(name) }.new
  end
end
