# frozen_string_literal: true

require 'spec_helper'
require 'undercover'
require 'tmpdir'

describe Undercover::Report do
  let(:options) do
    Undercover::Options.new.tap do |opt|
      opt.lcov = 'spec/fixtures/fixtures.lcov'
      opt.path = 'spec/fixtures'
      opt.git_dir = 'test.git'
    end
  end

  let(:changeset) do
    git_dir = File.join(options.path, options.git_dir)
    Undercover::Changeset.new(git_dir, options.compare)
  end
  subject(:report) { described_class.new(changeset, options, lcov_from_options(options)) }

  context 'with SimpleCov resultset' do
    let(:options_with_simplecov) do
      Undercover::Options.new.tap do |opt|
        opt.path = 'spec/fixtures'
        opt.git_dir = 'test.git'
        opt.simplecov_resultset = 'spec/fixtures/nocov.json'
      end
    end

    it 'initializes with SimpleCov resultset adapter' do
      simplecov_adapter = double('SimpleCov adapter', coverage: [], ignored_files: [], cover_filters: [],
                                                      coverage_keys: [],
                                                      simplecov_root: nil,
                                                      coverage_root: '', :coverage_root= => nil)

      expect(Undercover::LcovParser).not_to receive(:parse)

      described_class.new(changeset, options_with_simplecov, simplecov_adapter)
    end

    context 'with ignored files' do
      let(:options_with_simplecov) do
        Undercover::Options.new.tap do |opt|
          opt.path = 'spec/fixtures'
          opt.git_dir = 'test.git'
          opt.simplecov_resultset = 'spec/fixtures/simplecov_with_ignored_files.json'
        end
      end

      subject(:report) do
        described_class.new(changeset, options_with_simplecov, simplecov_from_options(options_with_simplecov))
      end

      it 'creates FilterSet with expected ignored files' do
        expected_simplecov_filters = [
          {'string' => 'app/lib/temp/'},
          {'regex' => '/migrate/'},
          {'file' => 'test/factories/user_factory.rb'},
        ]
        expect(report.filter_set.simplecov_filters).to match_array(expected_simplecov_filters)
      end

      it 'uses simplecov filters to ignore files' do
        expect(report.filter_set.include?('class.rb')).to be true
        expect(report.filter_set.include?('app/lib/temp/temp_file.rb')).to be false
      end
    end
  end

  it 'builds a report with coverage metrics' do
    report.build

    expect(report.results.size).to eq(3)
    all = report.all_results
    expect(all[0]).to be_an(Undercover::Result)
    expect(all[0].coverage_f).to eq(0.8333)

    # does not duplicate namespaces
    expect(
      all.select { |res| res.node.name == 'BaconClass' }.size
    ).to eq(1)

    module_results = report.results['module.rb']
    # only includes changed methods
    expect(module_results.map(&:name))
      .to eq(%w[BaconModule bar baz branch_missed branch_hit foobar lonely_method])

    # includes flagged blocks
    module_flagged = module_results.select(&:flagged?)
    expect(module_flagged.size).to eq(3)
    expect(module_flagged[0].node.name).to eq('bar')
    expect(module_flagged[0].coverage_f).to eq(0.0)

    # includes flagged blocks with incomplete branch coverage
    expect(module_flagged[1].node.name).to eq('branch_missed')
    expect(module_flagged[1].coverage_f).to eq(0.0)

    # includes method at top-level
    expect(module_flagged[2].node.name).to eq('lonely_method')
    expect(module_flagged[2].coverage_f).to eq(0.0)

    # includes unflagged blocks
    unflagged = (module_results - report.flagged_results).to_a.sort_by(&:name)
    expect(unflagged.size).to eq(4)
    expect(unflagged.map(&:name)).to eq(%w[BaconModule baz branch_hit foobar])
    expect(unflagged[0].name).to eq('BaconModule')
    expect(unflagged[0].coverage_f).to eq(0.875)
    expect(unflagged[1].name).to eq('baz')
    expect(unflagged[1].coverage_f).to eq(1.0)

    # includes blocks at top-level (reproduce https://github.com/grodowski/undercover/issues/135)
    top_level_results = report.results['sinatra.rb'].to_a
    expect(top_level_results.size).to eq(1)
    expect(top_level_results[0].name).to eq('block')
    expect(top_level_results[0].coverage_f).to eq(0.0)
    expect(top_level_results[0].flagged?).to eq(true)
    expect(top_level_results[0].first_line).to eq(2)
    expect(top_level_results[0].last_line).to eq(4)
  end

  it 'does not parse files outside of the lcov report' do
    allow(Undercover::Node).to receive(:parse_file).and_call_original
    expect(Undercover::Node)
      .not_to receive(:parse_file).with('spec/fixtures/no_lcov.rb')

    report.build
  end

  it 'builds pathnames relative to --path' do
    report.build

    expect(report.results.keys.sort).to eq(%w[class.rb module.rb sinatra.rb])
  end

  it 'builds does not mess up with result keys' do
    report.build

    expect(report.results.keys.sort).to eq(%w[class.rb module.rb sinatra.rb])
  end

  context 'with mock changeset' do
    let(:changeset) do
      mock_changeset = instance_double(Undercover::Changeset)
      allow(mock_changeset)
        .to receive(:each_changed_line)
        .and_yield('test_two_patches.rb', 6)
        .and_yield('test_two_patches.rb', 21)
        .and_yield('Rakefile', 1)
        .and_yield('.undercover_config', 1) # unparsable, won't appear in the report
      allow(mock_changeset).to receive(:filter_with)
      allow(mock_changeset).to receive(:repo_workdir).and_return('spec/fixtures')
      allow(mock_changeset).to receive(:head_path?).and_return(false)
      allow(mock_changeset).to receive(:file_paths).and_return([])
      mock_changeset
    end

    it 'deprecated build_warnings still works' do
      options.glob_allow_filters = ['*.rb']
      options.lcov = 'spec/fixtures/test_two_patches.lcov'
      report.build
      warnings = report.build_warnings.to_a
      expect(warnings.size).to eq(3)
      expect(warnings[0].file_path).to eq('test_two_patches.rb')
      expect(warnings[0].first_line).to eq(3)
      expect(warnings[1].file_path).to eq('test_two_patches.rb')
      expect(warnings[1].first_line).to eq(15)
    end

    it 'respects max_warnings_limit' do
      options.glob_reject_filters = ['Rakefile']
      options.lcov = 'spec/fixtures/test_two_patches.lcov'
      options.max_warnings_limit = 1
      report.build
      flagged = report.flagged_results
      expect(flagged.size).to eq(1)
      expect(flagged[0].file_path).to eq('test_two_patches.rb')
      expect(flagged[0].first_line).to eq(3)
    end

    it 'stops processing when max_warnings_limit is reached' do
      # Use a changeset that would yield more than 1 flaggable result
      options.glob_allow_filters = ['*.rb']
      options.lcov = 'spec/fixtures/test_two_patches.lcov'
      options.max_warnings_limit = 1

      # Track how many times each_changed_line yields by counting calls
      call_count = 0
      allow(changeset).to receive(:each_changed_line) do |&block|
        [
          ['test_two_patches.rb', 6],
          ['test_two_patches.rb', 21],
          ['test_two_patches.rb', 25], # This should not be processed due to limit
        ].each do |filepath, line_no|
          call_count += 1
          block.call(filepath, line_no)
          # The break should happen after first flag, so this shouldn't reach 3
        end
      end

      report.build
      flagged = report.flagged_results
      expect(flagged.size).to eq(1)
      expect(call_count).to eq(2)
    end

    it 'reports changed files that were not in the lcov report' do
      options.lcov = 'spec/fixtures/test_empty.lcov'
      report.build
      warnings = report.build_warnings.to_a
      expect(warnings.size).to eq(3)

      expect(warnings[0].file_path).to eq('test_two_patches.rb')
      expect(warnings[0].first_line).to eq(3)
      expect(warnings[1].file_path).to eq('test_two_patches.rb')
      expect(warnings[1].first_line).to eq(15)
      expect(warnings[2].file_path).to eq('Rakefile')
      expect(warnings[2].first_line).to eq(7)

      expect(warnings[0].coverage_f).to eq(0.0)
      expect(warnings[1].coverage_f).to eq(0.0)
    end
  end

  context 'with monorepo-like LCOV fixtures' do
    let(:options) do
      Undercover::Options.new.tap do |opt|
        opt.lcov = 'spec/fixtures/monorepo/app/coverage/app.lcov'
        opt.git_dir = 'spec/fixtures/monorepo/monorepo.git'
        opt.glob_allow_filters = ['*.rb']
      end
    end

    let(:changeset) { Undercover::Changeset.new(options.git_dir, options.compare) }
    subject(:report) { described_class.new(changeset, options, lcov_from_options(options)) }

    it 'matches coverage recorded in a subdirectory of the repository' do
      # LCOV carries no SimpleCov.root, so undercover falls back to where it is invoked,
      # which for a CLI user is the directory SimpleCov ran in
      allow(Dir).to receive(:pwd).and_return(File.expand_path('fixtures/monorepo/app', __dir__))

      report.build

      expect(report.coverage_root).to eq('app')
      expect(report.results.keys.sort).to eq(%w[app/lib/foo_lib.rb app/main.rb])

      warnings = report.flagged_results
      expect(warnings.size).to eq(1)
      expect(warnings[0].file_path).to eq('app/lib/foo_lib.rb')
      expect(warnings[0].first_line).to eq(10)
      expect(warnings[0].coverage_f).to eq(0.6)
    end
  end

  context 'when a sparse checkout left the covered files out of the working tree' do
    around do |example|
      Dir.mktmpdir do |dir|
        @repo_dir = dir
        example.run
      end
    end

    # isolated from the developer's git config, which may sign commits or run hooks
    def git(*args)
      system('git', '-C', @repo_dir, '-c', 'user.name=spec', '-c', 'user.email=spec@example.com',
             '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null', *args,
             exception: true, out: File::NULL, err: File::NULL)
    end

    it 'derives the coverage root from HEAD' do
      FileUtils.mkdir_p(File.join(@repo_dir, 'apps/dash'))
      File.write(File.join(@repo_dir, 'apps/dash/main.rb'), "def main\nend\n")
      File.write(File.join(@repo_dir, 'README.md'), "readme\n")
      git('init', '-q')
      git('add', '.')
      git('commit', '-qm', 'init')
      git('sparse-checkout', 'set', '--no-cone', '/README.md')
      expect(File.exist?(File.join(@repo_dir, 'apps'))).to be(false)

      adapter = Undercover::SimplecovResultAdapter.new(
        {'meta' => {'simplecov_root' => '/ci/build/apps/dash'}, 'coverage' => {'main.rb' => {'lines' => [1, nil]}}}
      )
      changeset = Undercover::Changeset.new(File.join(@repo_dir, '.git'))

      expect(described_class.new(changeset, Undercover::Options.new, adapter).coverage_root).to eq('apps/dash')
    end
  end

  context 'with monorepo-like JSON fixtures' do
    let(:options) do
      Undercover::Options.new.tap do |opt|
        opt.simplecov_resultset = 'spec/fixtures/monorepo/app/coverage/app.json'
        opt.git_dir = 'spec/fixtures/monorepo/monorepo.git'
        opt.glob_allow_filters = ['*.rb']
        opt.glob_reject_filters = []
      end
    end

    let(:changeset) { Undercover::Changeset.new(options.git_dir, options.compare) }
    subject(:report) { described_class.new(changeset, options, simplecov_from_options(options)) }

    it 'derives the coverage root without being told where it is' do
      report.build
      expect(report.coverage_root).to eq('app')
    end

    it 'applies SimpleCov string and regex filters relative to the coverage root' do
      report.build

      # ignored by {"regex" => "^/db/"} and {"string" => "/vendor/bundle/"}, which SimpleCov
      # writes relative to its own root, not the repository root
      expect(report.results.keys).not_to include('app/db/migrate/202511251234567_create_foos.rb')
      expect(report.results.keys).not_to include('app/vendor/bundle/gem.rb')
    end

    it 'ignores changes outside the coverage root' do
      expect(changeset.file_paths).to include('admin_app/app.rb')

      report.build

      expect(changeset.file_paths).not_to include('admin_app/app.rb')
      expect(report.results.keys).not_to include('admin_app/app.rb')
      expect(report.results.keys.sort).to eq(%w[app/lib/foo_lib.rb app/main.rb])
    end

    it 'reports paths relative to the repository root' do
      report.build

      warnings = report.flagged_results
      expect(warnings.size).to eq(1)
      expect(warnings[0].file_path).to eq('app/lib/foo_lib.rb')
      expect(warnings[0].first_line).to eq(10)
      expect(warnings[0].coverage_f).to eq(0.6)
    end

    context 'with file globs' do
      it 'matches globs relative to the coverage root' do
        options.glob_allow_filters = ['lib/*.rb']
        report.build

        expect(report.results.keys).to eq(%w[app/lib/foo_lib.rb])
      end

      it 'does not match globs written relative to the repository root' do
        # scoping to the coverage root makes such a prefix unnecessary, and it no longer matches
        options.glob_allow_filters = ['app/**/*.rb']
        report.build

        expect(report.results.keys).to be_empty
      end

      it 'reports the files those globs skipped, so the run is not silently empty' do
        options.glob_allow_filters = ['app/**/*.rb']
        report.build

        expect(report.results.keys).to be_empty
        expect(report.globbed_out_files).to include('app/main.rb', 'app/lib/foo_lib.rb')
        # files SimpleCov itself ignored are not blamed on the globs
        expect(report.globbed_out_files).not_to include('app/db/migrate/202511251234567_create_foos.rb')
        # nor is the sibling app, which is outside the coverage root entirely
        expect(report.globbed_out_files).not_to include('admin_app/app.rb')
      end

      it 'still reports results when the globs are written correctly' do
        report.build

        # non-Ruby files sit outside the globs in any healthy run, so what marks a
        # misconfiguration is everything being skipped and nothing being reported
        expect(report.results.keys).not_to be_empty
        expect(report.globbed_out_files).not_to include('app/main.rb', 'app/lib/foo_lib.rb')
      end
    end

    context 'when the adapter filtered coverage with only_files' do
      subject(:report) do
        adapter = Undercover::SimplecovResultAdapter.parse(
          File.open(options.simplecov_resultset), options, only_files: changeset.file_paths
        )
        described_class.new(changeset, options, adapter)
      end

      it 'derives the coverage root before filtering, so coverage survives' do
        report.build

        expect(report.coverage_root).to eq('app')
        expect(report.results.keys.sort).to eq(%w[app/lib/foo_lib.rb app/main.rb])
      end
    end
  end

  context 'when mapping changed lines to results' do
    let(:lcov) { Undercover::LcovParser.parse('spec/fixtures/fixtures.lcov', nil) }

    def results_for_lines(*lines, file: 'class.rb')
      changeset = instance_double(Undercover::Changeset, filter_with: nil, repo_workdir: 'spec/fixtures',
                                                         file_paths: [file], head_path?: false)
      allow(changeset).to receive(:each_changed_line) { |&blk| lines.each { blk.call(file, _1) } }
      described_class.new(changeset, options, lcov).build.results[file].map(&:name)
    end

    it 'picks the innermost result covering the line' do
      expect(results_for_lines(9)).to eq(['foo'])
      expect(results_for_lines(14)).to eq(['foo_child'])
      expect(results_for_lines(17)).to eq(['BaconClass'])
    end

    it 'picks the first listed result when several start on the same line' do
      expect(results_for_lines(4, file: 'same_line_nodes.rb')).to eq(['pick'])
    end

    it 'falls back to the first result for lines outside every result' do
      expect(results_for_lines(1)).to eq(['BaconClass'])
    end

    it 'warns once about a Ruby file that does not parse, and skips it' do
      changeset = instance_double(Undercover::Changeset, filter_with: nil, repo_workdir: 'spec/fixtures',
                                                         file_paths: [], head_path?: false)
      allow(changeset).to receive(:each_changed_line)
        .and_yield('unparseable.rb', 1).and_yield('unparseable.rb', 2).and_yield('class.rb', 9)
      expect(Undercover::Node).to receive(:parse_file).twice.and_call_original

      report = described_class.new(changeset, options, lcov)
      expect { report.build }.to output(/\Aunparseable.rb: Ruby parsing failed \(.+ on line \d\)\n\z/).to_stderr
      expect(report.results.keys).to eq(['class.rb'])
    end

    it "reads each file's coverage once, however many results and changed lines it has" do
      expect(lcov).to receive(:coverage).with('class.rb').once.and_call_original

      expect(results_for_lines(*1..18)).to contain_exactly('BaconClass', 'bar', 'foo', 'BaconChildClass', 'foo_child')
    end
  end

  context 'with method coverage' do
    let(:file) { 'spec/fixtures/method_coverage.rb' }

    def flagged_for_lines(*lines)
      changeset = instance_double(Undercover::Changeset, filter_with: nil, repo_workdir: '.',
                                                         file_paths: [file], head_path?: false)
      allow(changeset).to receive(:each_changed_line) { |&blk| lines.each { blk.call(file, _1) } }
      adapter = simplecov_coverage_fixture('spec/fixtures/method_coverage.json')
      described_class.new(changeset, options, adapter).build.flagged_results.map(&:name)
    end

    it 'flags a changed one-line method that was never called' do
      expect(flagged_for_lines(4)).to eq(['never_called_one_liner'])
    end

    it 'does not flag a changed one-line method that was called' do
      expect(flagged_for_lines(2)).to be_empty
    end

    it 'flags a changed signature of a method that was never called' do
      expect(flagged_for_lines(7)).to eq(['never_called'])
    end

    it 'flags a changed comment in a method that was never called' do
      expect(flagged_for_lines(9)).to eq(['never_called'])
    end

    it 'does not flag a called method whose body has no line coverage' do
      expect(flagged_for_lines(14)).to be_empty
    end
  end

  context 'without SimpleCov resultset' do
    let(:options_without_simplecov) do
      Undercover::Options.new.tap do |opt|
        opt.lcov = 'spec/fixtures/fixtures.lcov'
        opt.path = 'spec/fixtures'
        opt.git_dir = 'test.git'
      end
    end
    subject(:report) do
      described_class.new(changeset, options_without_simplecov, lcov_from_options(options_without_simplecov))
    end

    it 'creates FilterSet with empty ignored files' do
      expect(report.filter_set.simplecov_filters).to eq([])
    end

    it 'behaves like the original implementation' do
      expect(report.filter_set.include?('class.rb')).to be true
      expect(report.filter_set.include?('app/lib/temp/temp_file.rb')).to be true
    end
  end

  context 'with ERB view files' do
    let(:options_with_erb) do
      Undercover::Options.new.tap do |opt|
        opt.git_dir = 'spec/fixtures/test.git'
        opt.simplecov_resultset = 'spec/fixtures/erb_coverage.json'
      end
    end

    let(:changeset) do
      mock_changeset = instance_double(Undercover::Changeset)
      allow(mock_changeset)
        .to receive(:each_changed_line)
        .and_yield('spec/fixtures/test.html.erb', 8)
      allow(mock_changeset).to receive(:filter_with)
      allow(mock_changeset).to receive(:repo_workdir).and_return('.')
      allow(mock_changeset).to receive(:head_path?).and_return(false)
      allow(mock_changeset).to receive(:file_paths).and_return(['spec/fixtures/test.html.erb'])
      mock_changeset
    end

    subject(:report) do
      described_class.new(changeset, options_with_erb, simplecov_from_options(options_with_erb))
    end

    it 'loads ERB files as ERB-aware nodes' do
      report.build
      expect(report.results.keys).to include('spec/fixtures/test.html.erb')

      erb_results = report.results['spec/fixtures/test.html.erb'].to_a
      expect(erb_results.size).to eq(1)
      expect(erb_results.first.node).to be_a(Undercover::ErbNode)
    end

    it 'computes coverage for ERB files' do
      report.build
      erb_result = report.results['spec/fixtures/test.html.erb'].first

      expect(erb_result.coverage_f).to be < 1.0
      expect(erb_result.coverage_f).to be > 0.0
    end

    it 'flags uncovered lines in ERB files' do
      report.build
      erb_result = report.results['spec/fixtures/test.html.erb'].first

      # line 8 is in the else branch which has 0 coverage
      expect(erb_result.uncovered?(8)).to be_truthy
    end

    it 'returns ERB node properties correctly' do
      report.build
      erb_result = report.results['spec/fixtures/test.html.erb'].first

      expect(erb_result.node.name).to eq('if')
      expect(erb_result.node.human_name).to eq('if block')
      expect(erb_result.first_line).to eq(6)
      expect(erb_result.last_line).to eq(10)
    end

    it 'has no ERB files without coverage when the report covers ERB' do
      expect(report.erb_files_without_coverage).to be_empty
    end

    context 'when the report has no ERB coverage' do
      let(:options_with_erb) do
        Undercover::Options.new.tap do |opt|
          opt.git_dir = 'spec/fixtures/test.git'
          opt.glob_allow_filters = ['*.rb', '*.erb']
          opt.glob_reject_filters = []
        end
      end

      subject(:report) do
        adapter = Undercover::SimplecovResultAdapter.new({'coverage' => {'lib/undercover.rb' => {'lines' => [1]}}})
        described_class.new(changeset, options_with_erb, adapter)
      end

      it 'skips ERB files instead of flagging them' do
        report.build
        expect(report.results).to be_empty
        expect(report.erb_files_without_coverage).to eq(['spec/fixtures/test.html.erb'])
      end
    end

    context 'with an if nested in a block helper' do
      let(:template) { 'spec/fixtures/block_helper.html.erb' }
      let(:changeset) do
        mock_changeset = instance_double(Undercover::Changeset)
        allow(mock_changeset).to receive(:each_changed_line).and_yield(template, 4)
        allow(mock_changeset).to receive(:filter_with)
        allow(mock_changeset).to receive(:repo_workdir).and_return('.')
        allow(mock_changeset).to receive(:head_path?).and_return(false)
        allow(mock_changeset).to receive(:file_paths).and_return([template])
        mock_changeset
      end

      subject(:report) do
        adapter = Undercover::SimplecovResultAdapter.new(
          {'coverage' => {template => {'lines' => [1, 1, 1, 0, nil, nil]}}}
        )
        described_class.new(changeset, options_with_erb, adapter)
      end

      it 'flags the if on its own lines' do
        report.build
        flagged = report.flagged_results
        expect(flagged.map { [_1.node.name, _1.first_line, _1.last_line] }).to eq([['if', 3, 5]])
      end
    end

    context 'with empty ERB file' do
      let(:changeset) do
        mock_changeset = instance_double(Undercover::Changeset)
        allow(mock_changeset)
          .to receive(:each_changed_line)
          .and_yield('spec/fixtures/empty.html.erb', 1)
        allow(mock_changeset).to receive(:filter_with)
        allow(mock_changeset).to receive(:repo_workdir).and_return('.')
        allow(mock_changeset).to receive(:head_path?).and_return(false)
        allow(mock_changeset).to receive(:file_paths).and_return(['spec/fixtures/empty.html.erb'])
        mock_changeset
      end

      it 'skips empty ERB files' do
        report.build
        expect(report.results.keys).not_to include('spec/fixtures/empty.html.erb')
      end
    end
  end

  def lcov_from_options(opts)
    Undercover::LcovParser.parse(File.open(opts.lcov), opts)
  end

  def simplecov_from_options(opts)
    Undercover::SimplecovResultAdapter.parse(File.open(opts.simplecov_resultset), opts)
  end
end
