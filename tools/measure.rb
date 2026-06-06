# frozen_string_literal: true
#
# tools/measure.rb — The ONE timing loop, shared by every benchmark subprocess.
#
# Every parser is timed in its own fresh subprocess (each adapter worker and the
# smarter_json version worker), and they all call Measure.run so the loop is
# defined exactly once. That is what makes the cross-parser comparison
# apples-to-apples: same warmup, same iteration count, same GC policy, byte for
# byte. If this loop were copy-pasted per worker, the parity could silently drift.
#
# GC policy (unchanged from the original harness): before each TIMED iteration we
# GC.start + GC.compact OUTSIDE the timed block, so every iteration starts from a
# comparable heap and that setup cost is not in the number. GC stays ENABLED
# during the parse, so collection that fires mid-parse is counted (it is a real,
# parser-attributable cost). Warmup runs do neither.

require "benchmark"

module Measure
  module_function

  # Warm up, then time `iterations` parses of the given block.
  # Returns an Array of Float seconds (one per iteration).
  #
  #   warmup:     discarded runs before measurement
  #   iterations: measured runs (the returned samples)
  #   on_tick:    optional callable invoked once per run (warmups + iterations),
  #               for progress reporting
  #   &parse:     the work to time (e.g. a single parse of one document)
  def run(warmup:, iterations:, on_tick: nil, &parse)
    raise ArgumentError, "Measure.run requires a parse block" unless block_given?

    warmup.times do
      parse.call
      on_tick&.call
    end

    iterations.times.map do
      GC.start
      GC.compact rescue nil
      t = Benchmark.realtime { parse.call }
      on_tick&.call
      t
    end
  end
end
