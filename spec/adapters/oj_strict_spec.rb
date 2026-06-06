# frozen_string_literal: true

require "spec_helper"

RSpec.describe Adapters::Oj::Strict do
  subject { described_class.new }

  before { skip "Oj not available" unless subject.available? }

  Dir[File.expand_path("../../fixtures/*.json", __FILE__)].sort.each do |fixture|
    it_behaves_like "equivalent to JSON.parse", fixture
  end
end
