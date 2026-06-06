# frozen_string_literal: true

require_relative "../base"

module Adapters
  module Oj
    # Oj in compat mode: deliberately mimics the JSON stdlib gem's parsing
    # behavior (including Float decimals), so its output matches JSON.parse
    # out of the box. This is the adapter most directly comparable to the
    # json/stdlib adapter.
    class Compat < Base
      def name  = "Oj.load (compat)"
      def label = "Oj/compat"

      def available?
        require "oj"
        true
      rescue LoadError
        false
      end

      def call(content, **_opts)
        ::Oj.load(content, mode: :compat)
      end
    end
  end
end
