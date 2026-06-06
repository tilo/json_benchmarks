# frozen_string_literal: true

require_relative "../base"

module Adapters
  module SmarterJSONAdapter
    # SmarterJSON with the C acceleration disabled. Measures the pure-Ruby parsing
    # path so you can quantify the C extension's contribution. Like the C
    # adapter, its `rake bench` timings come from the per-version subprocess;
    # the in-process `call` is used by the equivalence specs.
    class RubyPath < Base
      def name  = "SmarterJSON.process (no acceleration)"
      def label = "SmarterJSON/Rb"

      def available?
        require "smarter_json"
        true
      rescue LoadError
        false
      end

      # process returns an Array of parsed documents (0.9.7+). The equivalence
      # fixtures are single JSON documents, so return that one document to compare
      # against JSON.parse. (Timings use the subprocess, not this method.)
      def call(content, **opts)
        SmarterJSON.process(content, **opts.merge(acceleration: false)).first
      end
    end
  end
end
