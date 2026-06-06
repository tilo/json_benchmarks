# frozen_string_literal: true

require_relative "../base"

module Adapters
  module Oj
    # Oj in strict mode with bigdecimal_load: :float. Strict mode parses only
    # plain JSON into Ruby Hash/Array/String/Float/Integer/true/false/nil, and
    # :float forces decimals to Float (not BigDecimal) so the output matches
    # JSON.parse exactly. This is the JSON.parse-equivalent, apples-to-apples
    # Oj adapter.
    class Strict < Base
      def name  = "Oj.load (strict, float)"
      def label = "Oj/strict"

      def available?
        require "oj"
        true
      rescue LoadError
        false
      end

      def call(content, **_opts)
        ::Oj.load(content, mode: :strict, bigdecimal_load: :float)
      end
    end
  end
end
