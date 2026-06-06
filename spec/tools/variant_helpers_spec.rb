# frozen_string_literal: true

require "spec_helper"
require "tools/variant_helpers"

# VariantHelpers.smarter_variants expands one filename into the list of
# smarter_json runs to measure. The FIRST run is always the plain filename with
# the global ("default") options. A file with per-file option-sets gets one
# ADDITIONAL run per set, labeled "<filename> <n>", each layering ON TOP of the
# global options (per-file wins on key conflicts).
RSpec.describe VariantHelpers do
  describe ".smarter_variants" do
    let(:global) { { decimal_precision: :float } }

    context "when the file has no per-file entry" do
      it "returns a single run under the plain filename, using the global options" do
        result = described_class.smarter_variants("twitter.json", global, {})
        expect(result).to eq([{ label: "twitter.json", options: { decimal_precision: :float } }])
      end
    end

    context "when the file maps to an empty array" do
      it "falls back to the single plain-filename run (empty array == no variants)" do
        per_file = { "twitter.json" => [] }
        result = described_class.smarter_variants("twitter.json", global, per_file)
        expect(result).to eq([{ label: "twitter.json", options: { decimal_precision: :float } }])
      end
    end

    context "when the file maps to an array of option-sets" do
      let(:per_file) do
        { "canada.json" => [{ decimal_precision: :auto }, { decimal_precision: :float }] }
      end

      it "keeps the plain-filename default run first, then one run per option-set (superscript labels)" do
        result = described_class.smarter_variants("canada.json", global, per_file)
        expect(result.map { |v| v[:label] }).to eq(["canada.json", "canada.json¹", "canada.json²"])
      end

      it "uses the global options for the default run and merges each set on top (per-file wins)" do
        result = described_class.smarter_variants("canada.json", global, per_file)
        expect(result.map { |v| v[:options] }).to eq([
          { decimal_precision: :float }, # plain row: global defaults
          { decimal_precision: :auto },  # variant 1
          { decimal_precision: :float }, # variant 2
        ])
      end

      it "keeps global keys that the option-set does not override (additive)" do
        per_file = { "canada.json" => [{ symbolize_keys: true }] }
        result = described_class.smarter_variants("canada.json", global, per_file)
        expect(result.last[:options]).to eq({ decimal_precision: :float, symbolize_keys: true })
      end

      it "does not mutate the global options hash" do
        per_file = { "canada.json" => [{ symbolize_keys: true }] }
        described_class.smarter_variants("canada.json", global, per_file)
        expect(global).to eq({ decimal_precision: :float })
      end
    end
  end

  context "with variants across multiple files (STORED labels are per-file/local)" do
    # The stored label is stable per file: every file's own first variant is ¹,
    # regardless of other files. Global display numbering is a formatter concern,
    # tested via .global_offset_before below.
    let(:global) { { decimal_precision: :float } }
    let(:per_file) do
      {
        "canada.json"       => [{ decimal_precision: :float }],
        "citylots.json"     => [{ decimal_precision: :float }],
        "big_decimals.json" => [{ decimal_precision: :float }],
      }
    end

    it "labels each file's single variant with its own local ¹ (not a global number)" do
      %w[big_decimals.json canada.json citylots.json].each do |f|
        labels = described_class.smarter_variants(f, global, per_file).map { |v| v[:label] }
        expect(labels).to eq([f, "#{f}¹"])
      end
    end
  end

  describe ".global_offset_before" do
    let(:per_file) do
      {
        "canada.json"       => [{ decimal_precision: :float }],
        "citylots.json"     => [{ decimal_precision: :float }],
        "big_decimals.json" => [{ decimal_precision: :float }],
      }
    end

    it "counts variants of files sorting before the given file (sorted order, map order ignored)" do
      expect(described_class.global_offset_before("big_decimals.json", per_file)).to eq(0)
      expect(described_class.global_offset_before("canada.json", per_file)).to eq(1)
      expect(described_class.global_offset_before("citylots.json", per_file)).to eq(2)
    end

    it "sums multi-variant files so global display markers stay consecutive" do
      per_file = { "a.json" => [{ x: 1 }, { x: 2 }], "b.json" => [{ y: 1 }] }
      # a's locals ¹ ² → display 1,2 (offset 0); b's local ¹ → display 3 (offset 2)
      expect(described_class.global_offset_before("a.json", per_file)).to eq(0)
      expect(described_class.global_offset_before("b.json", per_file)).to eq(2)
    end
  end

  describe ".variant_marker" do
    it "uses single superscript digits for 1–9" do
      expect((1..9).map { |n| described_class.variant_marker(n) }).to eq(%w[¹ ² ³ ⁴ ⁵ ⁶ ⁷ ⁸ ⁹])
    end

    it "falls back to superscript uppercase letters past 9 (skipping the un-encoded C)" do
      expect(described_class.variant_marker(10)).to eq("ᴬ")
      expect(described_class.variant_marker(11)).to eq("ᴮ")
      expect(described_class.variant_marker(12)).to eq("ᴰ") # C has no superscript form, so it is skipped
    end
  end
end
