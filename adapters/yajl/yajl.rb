# frozen_string_literal: true

require_relative "../base"

module Adapters
  module Yajl
    # yajl-ruby (Lloyd Hilaiel's YAJL C streaming parser). Opt-in: if the gem
    # isn't installed, available? returns false and the adapter is silently
    # skipped (the equivalence spec skips too). Install with:
    #   gem install yajl-ruby
    class Parser < Base
      def name  = "Yajl::Parser (yajl-ruby)"
      def label = "Yajl"

      def available?
        require "yajl"
        true
      rescue LoadError
        false
      end

      def call(content, **_opts)
        ::Yajl::Parser.parse(content)
      end
    end
  end
end
