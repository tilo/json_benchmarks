# frozen_string_literal: true

require_relative "../base"

module Adapters
  module SmarterJSONAdapter
    # SmarterJSON with C acceleration (default). In `rake bench` this adapter's
    # timings are NOT measured in-process — they are sourced from the per-version
    # subprocess (see benchmarks/run_all.rb), which loads the configured
    # smarter_json version and measures SmarterJSON.process(content) with acceleration on.
    # The in-process `call` here is used by the equivalence specs.
    class Default < Base
      def name  = "SmarterJSON.process (C accelerated)"
      def label = "SmarterJSON/C"

      def available?
        require "smarter_json"
        SmarterJSON::HAS_ACCELERATION
      rescue LoadError
        false
      end

      # process returns an Array of parsed documents (0.9.7+). The equivalence
      # fixtures are single JSON documents, so return that one document to compare
      # against JSON.parse. (Timings use the subprocess, not this method.)
      def call(content, **opts)
        SmarterJSON.process(content, **opts.merge(acceleration: true)).first
      end
    end
  end
end
