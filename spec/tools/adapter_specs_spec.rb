# frozen_string_literal: true

require "spec_helper"
require "tools/adapter_specs"

# AdapterSpecs maps an adapter key to the file + class needed to build JUST that
# adapter, without loading the others. The per-adapter timing worker uses this so
# its process stays lean (only the parser under test loaded) — which is what
# keeps each parser's measurement context identical.
RSpec.describe AdapterSpecs do
  it "has a spec for every benchmark adapter key" do
    expect(described_class::SPECS.keys).to contain_exactly(
      "smarter_json/default", "smarter_json/ruby_path",
      "oj/default", "oj/strict", "oj/compat",
      "json/stdlib", "yajl/yajl"
    )
  end

  it "maps each key to a [require_path, class_name] pair of Strings" do
    described_class::SPECS.each_value do |path, class_name|
      expect(path).to be_a(String)
      expect(class_name).to be_a(String)
    end
  end

  describe ".build" do
    it "requires and instantiates a single adapter by key" do
      adapter = described_class.build("json/stdlib")
      expect(adapter).to respond_to(:call)
      expect(adapter.name).to be_a(String)
    end

    it "raises for an unknown key" do
      expect { described_class.build("nope/nope") }.to raise_error(KeyError)
    end
  end
end
