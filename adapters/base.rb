# frozen_string_literal: true

module Adapters
  class Base
    # Human-readable label used in tables and output.
    def name
      raise NotImplementedError, "#{self.class}#name not implemented"
    end

    # Short label for table column headers. Override for a compact display name.
    def label = name

    # Parse a JSON document held in `content` (a String of bytes).
    # Returns the parsed Ruby value (Hash / Array / String / Numeric / true /
    # false / nil). The harness reads each file into memory once and passes the
    # same String to every adapter, so timings measure parsing, not file I/O.
    def call(content, **opts)
      raise NotImplementedError, "#{self.class}#call not implemented"
    end

    # Return false if this adapter cannot handle the given per-file options.
    # Benchmarks record N/A for that file rather than erroring.
    def accepts?(**opts)
      true
    end

    # Return false if the required gem/library is not installed.
    # Benchmarks skip unavailable adapters with a warning, not an error.
    def available?
      true
    end

    # :equivalent → output should match the JSON stdlib reference (JSON.parse)
    # :reference  → measured for interest only; output deliberately differs from
    #               the reference (documented), so it is exempt from equivalence
    #               specs. (e.g. Oj's default mode loads high-precision decimals
    #               as BigDecimal, not Float.)
    def output_type
      :equivalent
    end
  end
end
