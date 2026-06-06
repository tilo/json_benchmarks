# frozen_string_literal: true

require "spec_helper"
require "tools/measure"

# Measure.run is the SINGLE definition of the timing loop, shared by every
# subprocess (each adapter worker and the smarter_json version worker) so that
# all parsers are timed identically — same warmup, same iteration count, same GC
# policy. Sharing exactly this loop (and nothing more) is what keeps the
# cross-parser comparison apples-to-apples.
RSpec.describe Measure do
  describe ".run" do
    it "returns one timing sample per measured iteration" do
      samples = described_class.run(warmup: 2, iterations: 5) { 1 + 1 }
      expect(samples.size).to eq(5)
      expect(samples).to all(be_a(Float))
    end

    it "runs the parse block warmup + iterations times" do
      calls = 0
      described_class.run(warmup: 3, iterations: 4) { calls += 1 }
      expect(calls).to eq(7)
    end

    it "calls on_tick once per run (warmups + iterations) for progress" do
      ticks = 0
      described_class.run(warmup: 2, iterations: 5, on_tick: -> { ticks += 1 }) { :parsed }
      expect(ticks).to eq(7)
    end

    it "works with no on_tick callback" do
      expect { described_class.run(warmup: 1, iterations: 2) { :ok } }.not_to raise_error
    end

    it "returns non-negative wall-clock timings" do
      samples = described_class.run(warmup: 0, iterations: 3) { 1000.times.map { |i| i * 2 } }
      expect(samples).to all(be >= 0.0)
    end

    it "supports zero warmup and zero iterations" do
      expect(described_class.run(warmup: 0, iterations: 0) { :x }).to eq([])
    end

    it "raises if no parse block is given" do
      expect { described_class.run(warmup: 1, iterations: 1) }.to raise_error(ArgumentError)
    end
  end
end
