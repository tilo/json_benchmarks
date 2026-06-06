# frozen_string_literal: true

require "spec_helper"
require "json"
require "tmpdir"
require "rbconfig"

# End-to-end check of the per-adapter timing worker: hand it a Marshal config,
# run it as its own process (the way run_all.rb will), and confirm it writes one
# samples array per file.
RSpec.describe "benchmarks/adapter_worker.rb" do
  root        = File.expand_path("../..", __dir__)
  worker      = File.join(root, "benchmarks", "adapter_worker.rb")
  fixture     = File.join(root, "spec", "fixtures", "basic.json")

  it "times the adapter on each file and writes a samples array per file" do
    Dir.mktmpdir do |dir|
      out_path    = File.join(dir, "out.json")
      config_path = File.join(dir, "config.bin")
      config = {
        adapter_key: "json/stdlib",
        warmup:      1,
        iterations:  3,
        output_path: out_path,
        files: [{ path: fixture, filename: "basic.json", bytes: File.size(fixture), opts: {} }],
      }
      File.binwrite(config_path, Marshal.dump(config))

      ok = system(RbConfig.ruby, worker, config_path, err: File::NULL)
      expect(ok).to be true

      out = JSON.parse(File.read(out_path))
      expect(out["available"]).to be true
      expect(out["timings"]["basic.json"].size).to eq(3)
      expect(out["timings"]["basic.json"]).to all(be_a(Float).and(be >= 0.0))
    end
  end
end
