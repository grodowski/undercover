# frozen_string_literal: true

require 'spec_helper'
require 'json'

RSpec.describe 'SimpleCov::Formatter::Undercover' do
  let(:lines12) { Array.new(12) { [0, 1, nil].sample } }
  let(:lines7) { Array.new(7) { [0, 1, nil].sample } }
  let(:result) do
    SimpleCov::Result.from_hash(
      'rspec' => {
        'coverage' => {
          'spec/fixtures/file_one' => {'lines' => lines7},
          'spec/fixtures/file_two' => {'lines' => lines12}
        },
        'timestamp' => Time.now.to_i
      }
    ).first
  end
  let(:formatter) { SimpleCov::Formatter::Undercover.new }
  let(:formatted_result) { formatter.format_result(result) }

  before do
    allow(SimpleCov).to receive(:filters).and_return([])
  end

  it 'includes SimpleCov.root in meta' do
    expect(formatted_result[:meta][:simplecov_root]).to eq(SimpleCov.root)
  end

  it 'uses relative paths as keys' do
    expect(formatted_result[:coverage].keys).to match_array(
      ['spec/fixtures/file_one', 'spec/fixtures/file_two']
    )
  end

  it 'formats coverage data correctly' do
    expect(formatted_result[:coverage]['spec/fixtures/file_one']).to eq(branches: [], methods: [], lines: lines7)
    expect(formatted_result[:coverage]['spec/fixtures/file_two']).to eq(branches: [], methods: [], lines: lines12)
  end

  it 'executes formatter in practice' do
    result = SimpleCov::Result.from_hash(
      'rspec' => {
        'coverage' => {
          'test.rb' => {'lines' => [1, 0]}
        },
        'timestamp' => Time.now.to_i
      }
    ).first

    allow(SimpleCov).to receive(:filters).and_return([])

    formatted = SimpleCov::Formatter::Undercover.new.format_result(result)
    expect(formatted).to be_a(Hash)
    expect(formatted).to have_key(:meta)
    expect(formatted).to have_key(:coverage)
  end

  context 'with method coverage' do
    let(:result) do
      SimpleCov::Result.from_hash(
        'rspec' => {
          'coverage' => {
            'spec/fixtures/method_coverage.rb' => {
              'lines' => [1, 1, nil, 1, nil, 1, nil, nil, nil, 0, nil, nil, 1, nil, nil, nil, 1, nil],
              'methods' => {
                '["MethodCoverage", :called_one_liner, 2, 2, 2, 32]' => 3,
                '["MethodCoverage", :never_called, 6, 2, 11, 5]' => 0,
                '["MethodCoverage", :ignored_one_liner, 17, 2, 17, 34]' => 0
              }
            }
          },
          'timestamp' => Time.now.to_i
        }
      ).first
    end

    it 'writes the methods, ignored ones marked like lines' do
      allow(SimpleCov).to receive(:method_coverage?).and_return(true)

      expect(formatted_result[:coverage]['spec/fixtures/method_coverage.rb'][:methods]).to contain_exactly(
        {name: 'MethodCoverage#called_one_liner', start_line: 2, end_line: 2, coverage: 3},
        {name: 'MethodCoverage#never_called', start_line: 6, end_line: 11, coverage: 0},
        {name: 'MethodCoverage#ignored_one_liner', start_line: 17, end_line: 17, coverage: 'ignored'}
      )
    end

    it 'writes what SimplecovResultAdapter reads' do
      allow(SimpleCov).to receive(:method_coverage?).and_return(true)
      adapter = Undercover::SimplecovResultAdapter.new(JSON.parse(JSON.generate(formatted_result)))

      expect(adapter.method_coverage('spec/fixtures/method_coverage.rb')).to eq(
        [2, 2, 'called_one_liner'] => [3], [6, 11, 'never_called'] => [0], [17, 17, 'ignored_one_liner'] => ['ignored']
      )
    end

    it 'writes no methods when SimpleCov does not collect them' do
      allow(SimpleCov).to receive(:method_coverage?).and_return(false)

      expect(formatted_result[:coverage]['spec/fixtures/method_coverage.rb']).not_to have_key(:methods)
    end
  end
end

RSpec.describe 'Undercover::ResultHashFormatterWithRoot' do
  let(:lines) { [1, 0, nil, 1] }
  let(:source_file) do
    double('source_file', project_filename: '/absolute/path/file.rb', filename: '/absolute/path/file.rb')
  end
  let(:result) do
    result = SimpleCov::Result.from_hash(
      'rspec' => {
        'coverage' => {
          '/absolute/path/file.rb' => {'lines' => lines}
        },
        'timestamp' => Time.now.to_i
      }
    ).first
    allow(result).to receive(:files).and_return([source_file])
    result
  end
  let(:formatter) { Undercover::ResultHashFormatterWithRoot.new(result) }

  before do
    allow(SimpleCov).to receive(:filters).and_return([])
    allow(formatter).to receive(:format_source_file).and_return({lines: lines, branches: []})
  end

  describe '#format' do
    it 'includes timestamp in meta' do
      formatted = formatter.format
      expect(formatted[:meta][:timestamp]).to be_a(Integer)
    end

    it 'includes SimpleCov.root in meta' do
      formatted = formatter.format
      expect(formatted[:meta][:simplecov_root]).to eq(SimpleCov.root)
    end

    it 'formats files with relative paths' do
      formatted = formatter.format
      expect(formatted[:coverage]).to have_key('absolute/path/file.rb')
      expect(formatted[:coverage]).not_to have_key('/absolute/path/file.rb')
    end

    it 'includes ignored files in meta' do
      # Mock the filter definitions to return a mix of filter types
      allow(SimpleCov).to receive(:filter_definitions).and_return([
                                                                    {string: 'spec/'},
                                                                    {regex: '\/test\/'},
                                                                    {file: 'path/custom_ignored.rb'},
                                                                  ])

      formatted = formatter.format

      expect(formatted[:meta][:ignored_files]).to eq([
                                                       {string: 'spec/'},
                                                       {regex: '\/test\/'},
                                                       {file: 'path/custom_ignored.rb'},
                                                     ])
    end

    it 'handles case with no ignored files' do
      # Mock empty filter definitions
      allow(SimpleCov).to receive(:filter_definitions).and_return([])

      formatted = formatter.format

      expect(formatted[:meta][:ignored_files]).to eq([])
    end

    it 'handles mixed filter types' do
      # Mock filter definitions with various types
      allow(SimpleCov).to receive(:filter_definitions).and_return([
                                                                    {string: 'app/models/'},
                                                                    {regex: '\/fixtures\/'},
                                                                    {file: 'specific_ignored.rb'},
                                                                    {string: 'vendor/'},
                                                                  ])

      formatted = formatter.format

      expect(formatted[:meta][:ignored_files]).to eq([
                                                       {string: 'app/models/'},
                                                       {regex: '\/fixtures\/'},
                                                       {file: 'specific_ignored.rb'},
                                                       {string: 'vendor/'},
                                                     ])
    end

    it 'does not add file entries for paths covered by serializable filters' do
      SimpleCov.filter_definitions = nil
      string_filter = SimpleCov::StringFilter.new('spec/')
      allow(SimpleCov).to receive(:filters).and_return([string_filter])

      filtered_file = double('filtered_file', filename: '/absolute/spec/example_spec.rb')
      kept_file = double('kept_file', filename: '/absolute/app/model.rb')

      allow(SimpleCov).to receive(:root).and_return('/absolute')

      SimpleCov.track_filtered_out([kept_file, filtered_file], [kept_file])
      formatted = formatter.format

      expect(formatted[:meta][:ignored_files]).to eq([{string: 'spec/'}])
    end

    it 'adds file entries for paths not covered by serializable filters' do
      SimpleCov.filter_definitions = nil
      string_filter = SimpleCov::StringFilter.new('vendor/')
      allow(SimpleCov).to receive(:filters).and_return([string_filter])

      filtered_file = double('filtered_file', filename: '/absolute/custom/special.rb')
      kept_file = double('kept_file', filename: '/absolute/app/model.rb')

      allow(SimpleCov).to receive(:root).and_return('/absolute')

      SimpleCov.track_filtered_out([kept_file, filtered_file], [kept_file])
      formatted = formatter.format

      expect(formatted[:meta][:ignored_files]).to eq([
                                                       {string: 'vendor/'},
                                                       {file: 'custom/special.rb'},
                                                     ])
    end

    it 'handles regex filters that do not match in covered_by_serializable_filters' do
      SimpleCov.filter_definitions = nil
      regex_filter = SimpleCov::RegexFilter.new(/\/nonexistent\//)
      allow(SimpleCov).to receive(:filters).and_return([regex_filter])

      filtered_file = double('filtered_file', filename: '/absolute/app/model.rb')
      kept_file = double('kept_file', filename: '/absolute/app/other.rb')

      allow(SimpleCov).to receive(:root).and_return('/absolute')

      SimpleCov.track_filtered_out([kept_file, filtered_file], [kept_file])
      formatted = formatter.format

      expect(formatted[:meta][:ignored_files]).to eq([
                                                       {regex: '/nonexistent/'},
                                                       {file: 'app/model.rb'},
                                                     ])
    end

    it 'handles unknown filter types in extract_filter_definitions' do
      SimpleCov.filter_definitions = nil

      custom_filter_class = Class.new(SimpleCov::Filter) do
        def matches?(_source_file)
          true
        end
      end

      string_filter = SimpleCov::StringFilter.new('spec/')
      custom_filter = custom_filter_class.new('custom_argument')
      allow(SimpleCov).to receive(:filters).and_return([string_filter, custom_filter])

      filtered_file = double('filtered_file', filename: '/absolute/custom/file.rb')
      kept_file = double('kept_file', filename: '/absolute/app/model.rb')

      allow(SimpleCov).to receive(:root).and_return('/absolute')

      SimpleCov.track_filtered_out([kept_file, filtered_file], [kept_file])
      formatted = formatter.format

      expect(formatted[:meta][:ignored_files]).to eq([
                                                       {string: 'spec/'},
                                                       {file: 'custom/file.rb'},
                                                     ])
    end
  end

  describe '#add_undercover_meta_fields' do
    it 'adds the undercover version to meta' do
      formatter.instance_variable_set(:@formatted_result, {meta: {}})
      result = formatter.send(:add_undercover_meta_fields)
      expect(result[:meta][:undercover_version]).to eq(Undercover::VERSION)
    end

    it 'adds simplecov_root to meta' do
      formatter.instance_variable_set(:@formatted_result, {meta: {}})
      result = formatter.send(:add_undercover_meta_fields)
      expect(result[:meta][:simplecov_root]).to eq(SimpleCov.root)
    end
  end

  describe '#format_files' do
    it 'uses relative paths as keys' do
      formatter.instance_variable_set(:@formatted_result, {coverage: {}})
      formatter.send(:format_files)
      coverage = formatter.instance_variable_get(:@formatted_result)[:coverage]
      expect(coverage).to have_key('absolute/path/file.rb')
    end
  end
end

# Integration coverage for the real SimpleCov filtering path (skip) via
# SimpleCov::Result#apply_filters!, without stubbing -- this is what populates
# ignored_files.
RSpec.describe 'ignored_files through the real SimpleCov filtering path' do
  let(:kept_file) { File.expand_path('lib/undercover.rb', SimpleCov.root) }
  let(:string_filtered) { File.expand_path('lib/undercover/version.rb', SimpleCov.root) }
  let(:block_filtered) { File.expand_path('lib/undercover/options.rb', SimpleCov.root) }

  around do |example|
    original_filters = SimpleCov.filters.dup
    SimpleCov.filter_definitions = nil
    SimpleCov.filters.clear
    example.run
  ensure
    SimpleCov.filters.replace(original_filters)
    SimpleCov.filter_definitions = nil
  end

  def build_ignored_files
    result = SimpleCov::Result.new({
                                     kept_file => {'lines' => [1, 1]},
                                     string_filtered => {'lines' => [1, 1]},
                                     block_filtered => {'lines' => [1, 1]}
                                   })
    Undercover::ResultHashFormatterWithRoot.new(result).format.dig(:meta, :ignored_files)
  end

  it 'serializes string and regex filters declaratively' do
    SimpleCov.skip 'undercover/version'
    SimpleCov.skip(/options/)

    ignored = build_ignored_files

    expect(ignored).to include({string: 'undercover/version'}, {regex: 'options'})
  end

  it 'records files dropped by block filters that cannot be serialized' do
    SimpleCov.skip { |src| src.filename.end_with?('lib/undercover/options.rb') }

    ignored = build_ignored_files

    expect(ignored).to include({file: 'lib/undercover/options.rb'})
  end

  it 'leaves the kept file out of ignored_files' do
    SimpleCov.skip 'undercover/version'

    ignored = build_ignored_files

    expect(ignored).not_to include({file: 'lib/undercover.rb'})
  end

  it 'does not duplicate a block-filtered file recorded across multiple results' do
    SimpleCov.skip { |src| src.filename.end_with?('lib/undercover/options.rb') }

    build_ignored_files
    ignored = build_ignored_files

    expect(ignored.count { |entry| entry == {file: 'lib/undercover/options.rb'} }).to eq(1)
  end
end

RSpec.describe 'cover_filters through the real SimpleCov filtering path' do
  let(:kept_file) { File.expand_path('lib/undercover.rb', SimpleCov.root) }
  let(:dropped_file) { File.expand_path('lib/undercover/options.rb', SimpleCov.root) }

  around do |example|
    original_cover_filters = SimpleCov.cover_filters.dup
    SimpleCov.filter_definitions = nil
    SimpleCov.cover_filters.clear
    example.run
  ensure
    SimpleCov.cover_filters.replace(original_cover_filters)
  end

  def build_meta
    result = SimpleCov::Result.new({kept_file => {'lines' => [1, 1]}, dropped_file => {'lines' => [1, 1]}})
    Undercover::ResultHashFormatterWithRoot.new(result).format[:meta]
  end

  it 'serializes globs and regexes, nested ones included, without listing dropped files' do
    SimpleCov.cover 'lib/*.rb', [/^app\//i, 'script/*.rb']

    meta = build_meta

    expect(meta[:cover_filters]).to eq([{glob: 'lib/*.rb'}, {regex: '(?i-mx:^app\/)'}, {glob: 'script/*.rb'}])
    expect(meta[:ignored_files]).not_to include({file: 'lib/undercover/options.rb'})
  end

  it 'records dropped files instead when a block cannot be serialized' do
    SimpleCov.cover('app/**/*.rb') { |src| src.filename == kept_file }

    meta = build_meta

    expect(meta).not_to have_key(:cover_filters)
    expect(meta[:ignored_files]).to include({file: 'lib/undercover/options.rb'})
    expect(meta[:ignored_files]).not_to include({file: 'lib/undercover.rb'})
  end

  [SimpleCov::GlobFilter, SimpleCov::RegexFilter, SimpleCov::ArrayFilter].each do |filter_class|
    it "records dropped files instead for a subclass of #{filter_class}" do
      subclass = Class.new(filter_class) { def matches?(src) = src.project_filename.end_with?('undercover.rb') }
      argument = {SimpleCov::GlobFilter => 'lib/**/*.rb', SimpleCov::RegexFilter => /lib/}.fetch(filter_class, [/lib/])
      SimpleCov.cover subclass.new(argument)

      meta = build_meta

      expect(meta).not_to have_key(:cover_filters)
      expect(meta[:ignored_files]).to include({file: 'lib/undercover/options.rb'})
      expect(meta[:ignored_files]).not_to include({file: 'lib/undercover.rb'})
    end
  end

  [[], [[], []]].each do |argument|
    it "writes a rule that matches nothing for #{argument}" do
      SimpleCov.cover argument

      cover_filters = JSON.parse(build_meta.to_json)['cover_filters']
      filter_set = Undercover::FilterSet.new(['**/*.rb'], [], [], cover_filters:)

      expect(cover_filters).to eq([{'regex' => '(?-mix:(?!))'}])
      expect(filter_set.include?('lib/undercover.rb')).to be false
    end
  end

  it 'leaves empty arrays out when other rules are given' do
    SimpleCov.cover [], ['lib/*.rb', []]

    expect(build_meta[:cover_filters]).to eq([{glob: 'lib/*.rb'}])
  end

  it 'writes no cover_filters when cover is not used' do
    expect(build_meta).not_to have_key(:cover_filters)
  end
end

RSpec.describe 'Undercover::UndercoverSimplecovFormatter' do
  let(:result) do
    SimpleCov::Result.from_hash(
      'rspec' => {
        'coverage' => {
          'file.rb' => {'lines' => [1, 0]}
        },
        'timestamp' => Time.now.to_i
      }
    ).first
  end
  let(:formatter) { Undercover::UndercoverSimplecovFormatter.new }

  before do
    allow(SimpleCov).to receive(:filters).and_return([])
  end

  describe '#format_result' do
    it 'returns formatted result using ResultHashFormatterWithRoot' do
      formatted = formatter.format_result(result)
      expect(formatted).to be_a(Hash)
      expect(formatted).to have_key(:meta)
      expect(formatted).to have_key(:coverage)
    end
  end

  describe '.output_filename' do
    it 'allows setting and getting custom output filename' do
      original = Undercover::UndercoverSimplecovFormatter.output_filename

      Undercover::UndercoverSimplecovFormatter.output_filename = 'custom_coverage.json'
      expect(Undercover::UndercoverSimplecovFormatter.output_filename).to eq('custom_coverage.json')

      Undercover::UndercoverSimplecovFormatter.output_filename = original
    end

    it 'defaults to nil when not set' do
      original = Undercover::UndercoverSimplecovFormatter.output_filename
      Undercover::UndercoverSimplecovFormatter.output_filename = nil

      expect(Undercover::UndercoverSimplecovFormatter.output_filename).to be_nil

      Undercover::UndercoverSimplecovFormatter.output_filename = original
    end
  end
end
