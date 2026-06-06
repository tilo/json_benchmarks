# frozen_string_literal: true
#
# tools/variant_helpers.rb — Expand a filename into the smarter_json runs to time.
#
# Every file is measured once with the global ("default") options on its plain
# row. A file can ALSO be benchmarked with extra smarter_json runs using
# different options (e.g. canada.json with decimal_precision: :auto AND :float);
# each extra option-set becomes its own labeled result row. The other parsers
# (Oj/JSON/yajl) are measured once on the underlying file, never per-variant.
#
# Two config knobs drive this (see config/benchmark.rb):
#   SMARTER_JSON_OPTIONS          — general options applied to every file.
#   SMARTER_JSON_PER_FILE_OPTIONS — { filename => [opts1, opts2, ...] }; each
#                                   opts-hash layers ON TOP of the general
#                                   options (per-file wins on key conflicts).
#
# This logic is shared by run_all.rb (the in-process results assembly) and by
# the per-version subprocess (which requires this file by absolute path), so
# the labels and merged options match exactly on both sides.

module VariantHelpers
  module_function

  # Superscript markers for the per-file variant rows: single superscript digit
  # for 1–9 (¹…⁹), then superscript uppercase letters past 9 (ᴬ ᴮ ᴰ …). Digits
  # are used first because the superscript digit set is complete and renders as a
  # single glyph (multi-digit superscripts like "¹⁰" space out badly). The letter
  # set skips the capitals Unicode never encoded as superscripts (C F Q S X Y Z).
  # The numbering resets per file, so in practice only ¹ (and rarely ²) appear.
  SUPERSCRIPT_DIGITS = %w[¹ ² ³ ⁴ ⁵ ⁶ ⁷ ⁸ ⁹].freeze
  SUPERSCRIPT_ALPHA  = %w[ᴬ ᴮ ᴰ ᴱ ᴳ ᴴ ᴵ ᴶ ᴷ ᴸ ᴹ ᴺ ᴼ ᴾ ᴿ ᵀ ᵁ ⱽ ᵂ].freeze

  # Marker for the n-th variant of a file (n is 1-based).
  def variant_marker(n)
    return SUPERSCRIPT_DIGITS[n - 1] if n.between?(1, 9)
    SUPERSCRIPT_ALPHA[n - 10] || "(#{n})"   # extreme fallback past the alpha set
  end

  # Expand one filename into the list of smarter_json runs to measure.
  #
  # Returns an Array of { label:, options: } hashes. The first entry is ALWAYS
  # the plain-filename "default" run using global_opts unchanged:
  #   - File with no per-file entry (or an empty array) → just that one run.
  #   - File with an array of option-sets → the default run, then one run per
  #     element, labeled "<filename>" + the file's own LOCAL superscript marker
  #     (variant_marker, 1-based within the file: ¹ ² …), options =
  #     global_opts.merge(element).
  #
  # The label is the STORED key (in version_timings and results). It uses the
  # per-file LOCAL index so it is stable: "canada.json¹" is always canada's first
  # variant, independent of any other file. The report turns this into a GLOBALLY
  # sequential display marker at format time (see global_offset_before) — so the
  # display numbering can change without re-measuring anything.
  #
  # The merge is additive: keys the element does not set are inherited from
  # global_opts; keys it does set override. global_opts is never mutated.
  def smarter_variants(filename, global_opts, per_file_map)
    runs = [{ label: filename, options: global_opts }]
    entries = per_file_map[filename]
    return runs if entries.nil? || entries.empty?

    entries.each_with_index.each_with_object(runs) do |(opts, i), acc|
      acc << { label: "#{filename}#{variant_marker(i + 1)}", options: global_opts.merge(opts) }
    end
  end

  # Count the variant runs belonging to files that sort BEFORE `filename`. The
  # FORMATTER adds this to a variant's local index to get its GLOBALLY sequential
  # display marker (¹ ² ³ … across files) in sorted-filename order — which
  # matches the order rows appear in the report. Pure function of the map, so the
  # formatter computes it without any stored state or running counter.
  def global_offset_before(filename, per_file_map)
    per_file_map.sum { |k, v| (k < filename && v && !v.empty?) ? v.size : 0 }
  end
end
