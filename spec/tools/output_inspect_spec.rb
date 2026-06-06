# frozen_string_literal: true

require "spec_helper"
require "bigdecimal"
require "tools/output_inspect"

# OutputInspect.contains_bigdecimal? answers: does this parsed JSON value hold a
# BigDecimal anywhere? It is how the benchmark detects that smarter_json's
# default (decimal_precision: :auto) produced BigDecimal for a file, which makes
# the Float-only parsers (JSON, Yajl) an apples-to-oranges speed comparison.
RSpec.describe OutputInspect do
  describe ".contains_bigdecimal?" do
    it "is false for a structure of only Floats, Integers, Strings, and booleans" do
      obj = { "a" => 1.5, "b" => [1, 2, "x"], "c" => { "d" => true, "e" => nil } }
      expect(described_class.contains_bigdecimal?(obj)).to be false
    end

    it "is true when a BigDecimal sits at the top level" do
      expect(described_class.contains_bigdecimal?(BigDecimal("1.5"))).to be true
    end

    it "is true when a BigDecimal is nested in an array" do
      obj = [1.0, [2.0, [BigDecimal("123456789012345.678")]]]
      expect(described_class.contains_bigdecimal?(obj)).to be true
    end

    it "is true when a BigDecimal is nested in a hash value" do
      obj = { "coords" => { "lat" => BigDecimal("45.123"), "lng" => 7.0 } }
      expect(described_class.contains_bigdecimal?(obj)).to be true
    end

    it "does not stack-overflow on a deeply nested structure" do
      deep = leaf = []
      5_000.times { inner = []; leaf << inner; leaf = inner }
      leaf << BigDecimal("1")
      expect(described_class.contains_bigdecimal?(deep)).to be true
    end
  end
end
