# frozen_string_literal: true
#
# tools/output_inspect.rb — Inspect a parsed JSON value's Ruby types.
#
# Used by the per-version subprocess (benchmarks/run_all.rb) to detect whether
# smarter_json's DEFAULT options produced any BigDecimal for a file. When they
# did, the file has high-precision decimals that smarter_json's default
# (decimal_precision: :auto) loads as BigDecimal, while JSON.parse and Yajl
# always produce Float — so their speed on that file is not an apples-to-apples
# comparison. The report marks those Float-parser cells with a "≠" footnote.

require "bigdecimal"

module OutputInspect
  module_function

  # True if obj (a parsed JSON value) holds a BigDecimal anywhere within it.
  # Iterative depth-first walk with early exit on the first BigDecimal, so it is
  # cheap on values that contain one and safe on deeply nested structures (no
  # recursion, so no stack overflow on pathological nesting).
  def contains_bigdecimal?(obj)
    stack = [obj]
    until stack.empty?
      x = stack.pop
      case x
      when BigDecimal then return true
      when Array      then x.each { |e| stack << e }
      when Hash       then x.each_value { |v| stack << v }
      end
    end
    false
  end
end
