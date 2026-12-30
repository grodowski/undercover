# frozen_string_literal: true

require 'spec_helper'

require 'undercover'

describe Undercover::SimplecovResultAdapter do
  it 'reports a structure of source files with branch coverage' do
    adapter = simplecov_coverage_fixture('spec/fixtures/nocov.json')

    expect(adapter.simplecov_result['coverage'].count).to eq(1)
    branchful = adapter.coverage('spec/fixtures/nocov.rb')
    expected = [[1, 'ignored'],
                [2, 'ignored'],
                [3, 'ignored'],
                [4, 'ignored'],
                [5, 'ignored'],
                [6, 'ignored'],
                [7, 'ignored'],
                [8, 'ignored'],
                [9, 'ignored'],
                [10, 'ignored'],
                [12, 1],
                [13, 0],
                [14, 0],
                [15, 1],
                [16, 'ignored'],
                [17, 'ignored'],
                [18, 'ignored'],
                [4, 0, 1, 0],
                [6, 0, 2, 1],
                [13, 0, 3, 0],
                [15, 0, 4, 'ignored']]
    expect(branchful).to eq(expected)
  end

  it 'knows whether the report covers ERB templates before filtering with only_files' do
    erb_report = {'coverage' => {'app/views/home.html.erb' => {'lines' => [1]}, 'app/main.rb' => {'lines' => [1]}}}
    adapter = described_class.new(erb_report, nil, only_files: ['app/main.rb'])
    adapter.coverage_root = Undercover::CoverageRoot::NONE

    expect(adapter.coverage_keys).to eq(['app/main.rb'])
    expect(adapter.erb_coverage?).to be(true)
    expect(described_class.new({'coverage' => {'app/main.rb' => {'lines' => [1]}}}).erb_coverage?).to be(false)
  end

  it 'raises an error with a malformed JSON' do
    skip
  end

  it 'includes total coverage data' do
    skip
    # parser = described_class.parse('spec/fixtures/fixtures.lcov')

    # expect(parser.total_coverage).to eq(0.875)
    # expect(parser.total_branch_coverage).to eq(0.833)
  end

  it 'returns 0 total coverage for empty files' do
    skip
    # empty_parser = described_class.parse(Tempfile.new.path)

    # expect(empty_parser.total_coverage).to eq(0)
    # expect(empty_parser.total_branch_coverage).to eq(0)
  end

  describe '.parse' do
    it 'parses JSON file and returns adapter instance' do
      json_content = {
        'coverage' => {
          'test.rb' => {'lines' => [1, 0], 'branches' => []}
        }
      }.to_json
      file = StringIO.new(json_content)

      adapter = described_class.parse(file)
      expect(adapter).to be_a(described_class)
      expect(adapter.simplecov_result['coverage']).to have_key('test.rb')
    end

    it 'parses JSON file with options' do
      json_content = {
        'coverage' => {
          'test.rb' => {'lines' => [1, 0], 'branches' => []}
        }
      }.to_json
      file = StringIO.new(json_content)
      opts = double('options', path: '/test/path')

      adapter = described_class.parse(file, opts)
      expect(adapter).to be_a(described_class)
      expect(adapter.simplecov_result['coverage']).to have_key('test.rb')
      expect(adapter.coverage_root).to eq(Undercover::CoverageRoot::NONE)
    end

    it 'raises error for empty JSON' do
      file = StringIO.new('{}')
      expect { described_class.parse(file) }.to raise_error(ArgumentError, 'empty SimpleCov')
    end

    it 'handles real file parsing with JSON.parse and file.read' do
      json_content = {
        'coverage' => {
          'real_test.rb' => {'lines' => [1, 1, 0], 'branches' => []}
        }
      }.to_json

      file = double('file')
      expect(file).to receive(:read).and_return(json_content)

      adapter = described_class.parse(file)
      expect(adapter).to be_a(described_class)
      expect(adapter.simplecov_result['coverage']).to have_key('real_test.rb')
    end
  end

  describe '#initialize' do
    it 'sets simplecov_result and defaults the coverage root' do
      result = {'coverage' => {}}
      adapter = described_class.new(result, double(path: '/some/path'))

      expect(adapter.simplecov_result).to eq(result)
      expect(adapter.coverage_root).to eq(Undercover::CoverageRoot::NONE)
    end

    it 'filters coverage to only_files once the coverage root is known' do
      result = {'coverage' => {'main.rb' => {}, 'lib/foo.rb' => {}, 'lib/other.rb' => {}}}
      adapter = described_class.new(result, nil, only_files: %w[app/main.rb app/lib/foo.rb])

      # nothing is dropped until the root is set, since only_files is repository-relative
      # while the keys are relative to SimpleCov.root
      expect(adapter.simplecov_result['coverage'].keys).to match_array(%w[main.rb lib/foo.rb lib/other.rb])

      adapter.coverage_root = 'app'
      expect(adapter.simplecov_result['coverage'].keys).to match_array(%w[main.rb lib/foo.rb])
    end

    it 'handles nil opts' do
      result = {'coverage' => {}}
      adapter = described_class.new(result, nil)

      expect(adapter.simplecov_result).to eq(result)
      expect(adapter.instance_variable_get(:@code_dir)).to be_nil
    end

    it 'filters coverage to only_files when provided' do
      result = {
        'coverage' => {
          'included.rb' => {'lines' => [1, 0]},
          'excluded.rb' => {'lines' => [1, 1]}
        }
      }
      adapter = described_class.new(result, nil, only_files: ['included.rb'])
      adapter.coverage_root = Undercover::CoverageRoot::NONE

      expect(adapter.simplecov_result['coverage'].keys).to eq(['included.rb'])
    end

    it 'results in empty coverage when only_files matches nothing' do
      result = {
        'coverage' => {
          'some_file.rb' => {'lines' => [1, 0]}
        }
      }
      adapter = described_class.new(result, nil, only_files: ['other.rb'])
      adapter.coverage_root = Undercover::CoverageRoot::NONE

      expect(adapter.simplecov_result['coverage']).to be_empty
    end
  end

  describe '#coverage' do
    let(:adapter) do
      result = {
        'coverage' => {
          'test.rb' => {
            'lines' => [1, 0, nil, 1],
            'branches' => [
              {'start_line' => 1, 'coverage' => 1},
              {'start_line' => 2, 'coverage' => 0},
            ]
          }
        }
      }
      described_class.new(result, nil)
    end

    it 'returns empty array for non-existent file' do
      expect(adapter.coverage('nonexistent.rb')).to eq([])
    end

    it 'returns lines and branches coverage' do
      coverage = adapter.coverage('test.rb')
      expected = [
        [1, 1],
        [2, 0],
        [4, 1],
        [1, 0, 1, 1],
        [2, 0, 2, 0],
      ]
      expect(coverage).to eq(expected)
    end

    it 'returns only line coverage when branches are not present' do
      result = {
        'coverage' => {
          'test_no_branches.rb' => {
            'lines' => [1, 0, 'ignored', 1]
          }
        }
      }
      adapter = described_class.new(result, nil)
      coverage = adapter.coverage('test_no_branches.rb')
      expected = [
        [1, 1],
        [2, 0],
        [3, 'ignored'],
        [4, 1],
      ]
      expect(coverage).to eq(expected)
    end
  end

  describe '#skipped?' do
    let(:adapter) do
      result = {
        'coverage' => {
          'test.rb' => {
            'lines' => [1, 'ignored', 0]
          }
        }
      }
      described_class.new(result, nil)
    end

    it 'returns false for non-existent file' do
      expect(adapter.skipped?('nonexistent.rb', 1)).to be false
    end

    it 'returns true for ignored lines' do
      expect(adapter.skipped?('test.rb', 2)).to be true
    end

    it 'returns false for non-ignored lines' do
      expect(adapter.skipped?('test.rb', 1)).to be false
      expect(adapter.skipped?('test.rb', 3)).to be false
    end
  end

  describe '#branch_label' do
    let(:adapter) do
      result = {
        'coverage' => {
          'test.rb' => {
            'lines' => [1],
            'branches' => [
              {'start_line' => 1, 'end_line' => 1, 'type' => 'then', 'coverage' => 0},
              {'start_line' => 1, 'end_line' => 1, 'type' => 'else', 'coverage' => 1},
            ]
          }
        }
      }
      described_class.new(result, nil)
    end

    it 'returns the branch type for a 1-based branch index' do
      expect(adapter.branch_label('test.rb', 1)).to eq('then')
      expect(adapter.branch_label('test.rb', 2)).to eq('else')
    end

    it 'returns nil for out-of-range branch index' do
      expect(adapter.branch_label('test.rb', 99)).to be_nil
    end

    it 'returns nil for unknown file' do
      expect(adapter.branch_label('other.rb', 1)).to be_nil
    end

    it 'returns nil when file has no branch data' do
      result = {'coverage' => {'no_branches.rb' => {'lines' => [1]}}}
      adapter = described_class.new(result, nil)
      expect(adapter.branch_label('no_branches.rb', 1)).to be_nil
    end
  end

  describe '#ignored_files' do
    it 'returns ignored files from meta section' do
      adapter = simplecov_coverage_fixture('spec/fixtures/simplecov_with_ignored_files.json')
      expected_ignored = [
        {'string' => 'app/lib/temp/'},
        {'regex' => '/migrate/'},
        {'file' => 'test/factories/user_factory.rb'},
      ]

      expect(adapter.ignored_files).to eq(expected_ignored)
    end

    it 'returns empty array when no ignored files in meta' do
      adapter = simplecov_coverage_fixture('spec/fixtures/nocov.json')
      expect(adapter.ignored_files).to eq([])
    end

    it 'returns empty array when meta section is missing' do
      result = {
        'coverage' => {
          'test.rb' => {'lines' => [1, 0]}
        }
      }
      adapter = described_class.new(result, nil)
      expect(adapter.ignored_files).to eq([])
    end
  end

  describe '#cover_filters' do
    it 'returns cover rules from meta section' do
      result = {'meta' => {'cover_filters' => [{'glob' => 'app/**/*.rb'}]}, 'coverage' => {}}
      expect(described_class.new(result, nil).cover_filters).to eq([{'glob' => 'app/**/*.rb'}])
    end

    it 'returns empty array for reports written without them' do
      expect(described_class.new({'coverage' => {}}, nil).cover_filters).to eq([])
    end
  end

  describe '#method_coverage' do
    it 'returns call counts keyed by the line range and name of each method' do
      adapter = simplecov_coverage_fixture('spec/fixtures/method_coverage.json')

      expect(adapter.method_coverage('spec/fixtures/method_coverage.rb')).to eq(
        [2, 2, 'called_one_liner'] => [3],
        [4, 4, 'never_called_one_liner'] => [0],
        [6, 11, 'never_called'] => [0],
        [13, 15, 'called_with_literal_body'] => [2],
        [17, 17, 'ignored_one_liner'] => ['ignored']
      )
    end

    it 'groups the methods one def defined in several classes' do
      result = {
        'coverage' => {
          'concern.rb' => {
            'lines' => [1, 1, 1],
            'methods' => [
              {'name' => 'Foo#bar', 'start_line' => 2, 'end_line' => 2, 'coverage' => 0},
              {'name' => 'Baz#bar', 'start_line' => 2, 'end_line' => 2, 'coverage' => 4},
            ]
          }
        }
      }

      expect(described_class.new(result).method_coverage('concern.rb')).to eq([2, 2, 'bar'] => [0, 4])
    end

    it 'keeps apart methods defined on one line, singleton ones included' do
      result = {
        'coverage' => {
          'one_line.rb' => {
            'lines' => [1, 1],
            'methods' => [
              {'name' => 'Foo#unused', 'start_line' => 2, 'end_line' => 2, 'coverage' => 0},
              {'name' => 'Foo#used', 'start_line' => 2, 'end_line' => 2, 'coverage' => 1},
              {'name' => '#<Class:Foo>#build', 'start_line' => 2, 'end_line' => 2, 'coverage' => 2},
            ]
          }
        }
      }

      expect(described_class.new(result).method_coverage('one_line.rb')).to eq(
        [2, 2, 'unused'] => [0], [2, 2, 'used'] => [1], [2, 2, 'build'] => [2]
      )
    end

    it 'returns nil without method coverage in the report' do
      adapter = simplecov_coverage_fixture('spec/fixtures/nocov.json')

      expect(adapter.method_coverage('spec/fixtures/nocov.rb')).to be_nil
      expect(adapter.method_coverage('spec/fixtures/unknown.rb')).to be_nil
    end
  end
end
