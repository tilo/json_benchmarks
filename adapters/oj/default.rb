# frozen_string_literal: true

require_relative "../base"

module Adapters
  module Oj
    # Oj out of the box: Oj.load(content) with whatever Oj.default_options are.
    #
    # output_type :reference — Oj's default bigdecimal_load (:auto) loads
    # high-precision decimals as BigDecimal rather than Float, so the parsed
    # output is NOT byte-equivalent to JSON.parse on files with such numbers
    # (e.g. canada.json). It is measured for interest only and exempt from the
    # equivalence specs. Use the oj/strict or oj/compat adapters for the
    # apples-to-apples, JSON.parse-equivalent comparison.
    class Default < Base
      def name        = "Oj.load (default)"
      def label       = "Oj"
      def output_type = :reference

      def available?
        require "oj"
        true
      rescue LoadError
        false
      end

      def call(content, **_opts)
        ::Oj.load(content)
      end
    end
  end
end
