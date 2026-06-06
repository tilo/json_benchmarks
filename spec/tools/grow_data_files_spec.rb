# frozen_string_literal: true

require "spec_helper"
require "json"
require "tools/grow_data_files"

# GrowDataFiles enlarges the small benchmark files shape-preservingly. These cover
# the testable core: cardinality classification, per-field variation, and each
# growth mode (append / parallel / map / textual).
RSpec.describe GrowDataFiles do
  describe ".high_card_paths" do
    it "flags high-cardinality free-text fields but not low-cardinality ones" do
      records = (1..50).map { |i| { "lang" => "en", "text" => "a unique sentence number #{i} here" } }
      paths = described_class.high_card_paths(records)
      expect(paths).to include(".text")     # mostly-distinct, long → vary
      expect(paths).not_to include(".lang") # one repeated value → replicate
    end

    it "does not flag short repeated codes even if somewhat varied" do
      records = (1..50).map { |i| { "code" => %w[AA BB CC].sample } }
      expect(described_class.high_card_paths(records)).not_to include(".code")
    end
  end

  describe ".vary" do
    let(:high) { Set.new([".text"]) }

    it "salts high-cardinality strings and leaves low-card strings and numbers unchanged" do
      out = described_class.vary({ "text" => "hello world", "lang" => "en", "n" => 5 }, "g1", high)
      expect(out["text"]).to eq("hello world-g1")
      expect(out["lang"]).to eq("en")
      expect(out["n"]).to eq(5)
    end

    it "deep-copies without mutating the original" do
      orig = { "text" => "abc", "nested" => { "x" => [1, 2] } }
      described_class.vary(orig, "g1", high)
      expect(orig).to eq({ "text" => "abc", "nested" => { "x" => [1, 2] } })
    end
  end

  describe ".grow_array" do
    it "grows to size × factor, keeps the originals, and produces valid records" do
      arr = (1..10).map { |i| { "id" => i, "note" => "free text value #{i} xyz" } }
      grown = described_class.grow_array(arr, 4)
      expect(grown.size).to eq(40)
      expect(grown.first(10)).to eq(arr)               # originals intact
      expect(grown.last["note"]).to match(/-g\d+\z/)   # appended copies are varied
    end
  end

  describe ".grow_parallel" do
    it "extends every array to factor × length, keeping them equal-length" do
      map = { "time" => %w[t0 t1 t2], "temp" => [1.0, 2.0, 3.0] }
      out = described_class.grow_parallel(map, 3)
      expect(out["time"].size).to eq(9)
      expect(out["temp"].size).to eq(9)
      expect(out["temp"].first(3)).to eq([1.0, 2.0, 3.0])
    end
  end

  describe ".grow_map" do
    it "adds factor × entries with new unique keys" do
      map = { "1" => { "name" => "a long distinct name one" }, "2" => { "name" => "a long distinct name two" } }
      out = described_class.grow_map(map, 3)
      expect(out.size).to eq(6)
      expect(out.keys.uniq.size).to eq(6)
      expect(out).to include("1", "2") # originals kept
    end
  end

  describe ".grow_textual" do
    it "duplicates the array elements as text, preserving exact number text, and parses" do
      raw = '{"type":"X","features":[{"c":-123.123456789012345}]}'
      grown = described_class.grow_textual(raw, "features", 3)
      expect(grown).to include("-123.123456789012345") # byte-faithful, not re-serialized
      parsed = JSON.parse(grown)
      expect(parsed["features"].size).to eq(3)
      expect(parsed["type"]).to eq("X")
    end
  end

  describe ".grow (integration)" do
    it "grows twitter-shaped input to the target, keeping the top-level object and its keys" do
      raw = JSON.generate({
        "statuses" => (1..5).map { |i| { "id" => i, "text" => "a fairly long unique tweet body number #{i}" } },
        "search_metadata" => { "q" => "z" },
      })
      stub_const("GrowDataFiles::TARGET_MB", { "twitter.json" => 1 }) # ~1 MB target from a tiny input
      out = described_class.grow("twitter.json", raw)
      parsed = JSON.parse(out)
      expect(parsed).to be_a(Hash)
      expect(parsed.keys).to contain_exactly("statuses", "search_metadata")
      expect(parsed["statuses"].size).to be > 5
      expect(out.bytesize).to be_within(250_000).of(1_000_000) # ~target (factor is ceil; aims for ~target)
    end

    it "is idempotent: a file already at/over target is returned unchanged" do
      raw = JSON.generate({ "statuses" => [{ "id" => 1 }], "search_metadata" => {} })
      stub_const("GrowDataFiles::TARGET_MB", { "twitter.json" => 0 })
      expect(described_class.grow("twitter.json", raw)).to eq(raw)
    end
  end
end
