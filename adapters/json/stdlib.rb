# frozen_string_literal: true

require_relative "../base"
require "json"

module Adapters
  module JSONAdapter
    # Ruby's standard-library JSON parser. This is the equivalence REFERENCE:
    # every :equivalent adapter must produce output equal to JSON.parse(content).
    class Stdlib < Base
      def name  = "JSON.parse (stdlib)"
      def label = "JSON"

      def call(content, **_opts)
        ::JSON.parse(content)
      end
    end
  end
end
