# frozen_string_literal: true

require "spec_helper"

# SmarterJSON is exercised on BOTH paths in a single [true, false] loop (the same
# parity style smarter_json's own suite uses): the C-accelerated adapter and the
# pure-Ruby adapter must each produce output equivalent to the JSON stdlib
# reference. No duplicated path-specific contexts.
RSpec.describe "SmarterJSON equivalence to JSON.parse" do
  fixtures = Dir[File.expand_path("../../fixtures/*.json", __FILE__)].sort

  {
    "C accelerated"     => Adapters::SmarterJSONAdapter::Default,
    "no acceleration"   => Adapters::SmarterJSONAdapter::RubyPath,
  }.each do |path_label, klass|
    describe "SmarterJSON.process (#{path_label})" do
      subject { klass.new }

      before { skip "SmarterJSON adapter not available" unless subject.available? }

      fixtures.each do |fixture|
        it_behaves_like "equivalent to JSON.parse", fixture
      end
    end
  end
end
