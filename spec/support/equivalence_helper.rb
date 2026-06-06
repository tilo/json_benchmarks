# frozen_string_literal: true

# Custom matcher: deep-compares a parsed JSON value against the JSON stdlib
# reference, reporting the path of the first mismatch rather than dumping the
# whole structure. Ruby's `==` already deep-compares Hash/Array; this matcher
# adds a readable mismatch path for failures.
module JSONEquivalence
  module_function

  # Returns nil if equivalent, otherwise a String describing the first mismatch.
  def first_mismatch(got, ref, path = "$")
    if ref.is_a?(Hash)
      return "#{path}: expected Hash, got #{got.class}" unless got.is_a?(Hash)
      if got.keys.sort != ref.keys.sort
        only_ref = ref.keys - got.keys
        only_got = got.keys - ref.keys
        return "#{path}: key mismatch (missing: #{only_ref.first(5).inspect}, extra: #{only_got.first(5).inspect})"
      end
      ref.each do |k, v|
        m = first_mismatch(got[k], v, "#{path}[#{k.inspect}]")
        return m if m
      end
      nil
    elsif ref.is_a?(Array)
      return "#{path}: expected Array, got #{got.class}" unless got.is_a?(Array)
      return "#{path}: size mismatch (expected #{ref.size}, got #{got.size})" if got.size != ref.size
      ref.each_index do |i|
        m = first_mismatch(got[i], ref[i], "#{path}[#{i}]")
        return m if m
      end
      nil
    else
      return nil if got == ref && got.class == ref.class
      "#{path}: expected #{ref.inspect} (#{ref.class}), got #{got.inspect} (#{got.class})"
    end
  end
end

RSpec::Matchers.define :be_equivalent_to_json do |reference|
  match do |result|
    @mismatch = JSONEquivalence.first_mismatch(result, reference)
    @mismatch.nil?
  end

  failure_message do
    "Output not equivalent to JSON.parse reference:\n  - #{@mismatch}"
  end
end

# Shared examples used by each :equivalent adapter spec. The adapter must be set
# as `subject` in the describe block. The JSON stdlib (JSON.parse) is the
# reference output that every :equivalent adapter must match.
shared_examples "equivalent to JSON.parse" do |fixture_path|
  let(:content)   { File.read(fixture_path, encoding: "UTF-8") }
  let(:reference) { ::JSON.parse(content) }
  let(:result)    { subject.call(content) }

  it "produces output equivalent to JSON.parse for #{File.basename(fixture_path)}" do
    expect(result).to be_equivalent_to_json(reference)
  end
end
