# frozen_string_literal: true

require 'spec_helper'
require 'undercover'

describe Undercover::Formatter do
  context 'without warnings' do
    let(:results) { {} }

    it 'returns a message' do
      formatted = described_class.new(results).to_s
      expect(formatted).to include('No coverage is missing in latest changes')
    end
  end

  let(:simplecov) do
    simplecov_coverage_fixture('spec/fixtures/fixtures.json')
  end
  let(:results) { [result] }

  context 'with warnings from module.rb' do
    let(:ast) { all_nodes('spec/fixtures/module.rb') }
    let(:coverage) { simplecov }
    let(:node) { ast.find(&with_name('BaconModule')) }
    let(:result) { Undercover::Result.new(node, coverage, 'module.rb') }

    it 'returns a useful message with branch coverage for module.rb' do
      formatted = described_class.new(results).to_s
      expect(formatted).to include('some methods have no test coverage')
      expect(formatted).to include('node `BaconModule`')
      expect(formatted).to include('type: module')
      expect(formatted).to include('loc: module.rb:3:31')
      expect(formatted).to include('coverage: 87.5%')
      expect(formatted).to match(/branches:.*1\/2.*$/)
      expect(formatted).to match(/branches:.*2\/2.*$/)
    end
  end

  context 'with warnings from class.rb' do
    let(:ast) { all_nodes('spec/fixtures/class.rb') }
    let(:coverage) { simplecov }
    let(:node) { ast.find(&with_name('BaconClass')) }
    let(:result) { Undercover::Result.new(node, coverage, 'class.rb') }

    it 'returns a useful message with branch coverage for class.rb' do
      formatted = described_class.new(results).to_s
      expect(formatted).to include('some methods have no test coverage')
      expect(formatted).to include('node `BaconClass`')
      expect(formatted).to include('type: class')
      expect(formatted).to include('loc: class.rb:3:18')
      expect(formatted).to include('coverage: 83.33%')
    end
  end
end
