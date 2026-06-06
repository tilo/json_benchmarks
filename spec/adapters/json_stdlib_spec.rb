# frozen_string_literal: true

require "spec_helper"

# The stdlib adapter IS the reference, so this is a self-consistency check: it
# confirms the adapter wires JSON.parse correctly and the fixtures are valid
# strict JSON that round-trips.
RSpec.describe Adapters::JSONAdapter::Stdlib do
  subject { described_class.new }

  Dir[File.expand_path("../../fixtures/*.json", __FILE__)].sort.each do |fixture|
    it_behaves_like "equivalent to JSON.parse", fixture
  end
end
