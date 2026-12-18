# frozen_string_literal: true

require 'spec_helper'
require 'tempfile'

describe Undercover::Options do
  subject(:options) { described_class.new }

  describe '#parse' do
    it 'handles help option' do
      expect { options.parse(['--help']) }
        .to output(/Usage: undercover/).to_stdout
        .and raise_error(SystemExit) { |error| expect(error.status).to eq(0) }
    end

    it 'shows the default include and exclude globs in help' do
      expect { options.parse(['--help']) }
        .to output(a_string_including("Defaults to '*.rb,*.rake,*.ru,Rakefile'")
          .and(a_string_including("Defaults to 'test/*,spec/*,db/*,config/*,*_test.rb,*_spec.rb,vendor/*'")))
        .to_stdout
        .and raise_error(SystemExit)
    end

    it 'handles version option' do
      expect { options.parse(['--version']) }
        .to output(/\d+\.\d+\.\d+/).to_stdout
        .and raise_error(SystemExit) { |error| expect(error.status).to eq(0) }
    end

    it 'sets commits_only from --commits-only' do
      expect(options.parse([]).commits_only).to be_nil
      expect(described_class.new.parse(['--commits-only']).commits_only).to be(true)
    end

    it 'sets include_untracked from --include-untracked' do
      expect(options.parse([]).include_untracked).to be_nil
      expect(described_class.new.parse(['--include-untracked']).include_untracked).to be(true)
    end

    it 'sets no_hint from --no-hint' do
      expect(options.parse([]).no_hint).to be_nil
      expect(described_class.new.parse(['--no-hint']).no_hint).to be(true)
    end

    it 'reads --no-hint from the .undercover file' do
      Tempfile.create('undercover_config') do |file|
        file.write("--no-hint\n")
        file.close
        allow(options).to receive(:project_options_file).and_return(file.path)

        expect(options.parse([]).no_hint).to be(true)
      end
    end

    it 'warns that --path is deprecated and does not use it' do
      expect { options.parse(['--path', 'some/project']) }
        .to output(/--path is deprecated and ignored/).to_stderr

      # parsed for compatibility with existing .undercover config files, but the
      # project root now comes from the repository --git-dir points at
      expect(options.path).to eq('some/project')
      expect(options.git_dir).to be_nil
    end

    it 'accepts --ruby-syntax, warns once and ignores it' do
      expect { options.parse(['-r', 'ruby23', '--ruby-syntax', 'ruby26']) }
        .to output("--ruby-syntax is ignored, undercover parses with Prism; remove it from your config\n").to_stderr
      expect(options).not_to respond_to(:syntax_version)
    end

    it 'guesses lcov path' do
      project_name = Pathname.new(File.expand_path('.')).split.last
      default_path = "coverage/lcov/#{project_name}.lcov"
      options.parse([])
      expect(options.lcov).to be_nil

      FileUtils.mkdir_p('coverage/lcov')
      File.write(default_path, nil)
      options.parse([])
      expect(options.lcov).to end_with(default_path)
    ensure
      FileUtils.rm(default_path)
    end

    it 'sets simplecov_resultset from -s option' do
      options.parse(['-s', 'test.json'])
      expect(options.simplecov_resultset).to eq('test.json')
    end

    it 'calls guess_resultset_path when no simplecov_resultset provided' do
      expect(options).to receive(:guess_resultset_path)
      options.parse([])
    end
  end

  describe '#guess_resultset_path' do
    before { allow(Dir).to receive(:pwd).and_return('/test/path') }

    it 'sets simplecov_resultset when coverage.json exists' do
      expect(File).to receive(:exist?).with('/test/path/coverage/coverage.json').and_return(true)
      options.send(:guess_resultset_path)
      expect(options.simplecov_resultset).to eq('/test/path/coverage/coverage.json')
    end

    it 'does not set simplecov_resultset when coverage.json does not exist' do
      expect(File).to receive(:exist?).with('/test/path/coverage/coverage.json').and_return(false)
      options.send(:guess_resultset_path)
      expect(options.simplecov_resultset).to be_nil
    end
  end

  describe '#args_from_options_file' do
    let(:temp_file) { Tempfile.new('undercover_config') }

    after { temp_file.unlink }

    it 'parses simple arguments without quotes' do
      temp_file.write("-l sample.lcov\n-p /path/to/project")
      temp_file.close

      args = options.send(:args_from_options_file, temp_file.path)
      expect(args).to eq(['-l', 'sample.lcov', '-p', '/path/to/project'])
    end

    it 'parses arguments with single quotes' do
      temp_file.write("-f '*.rb,*.rake'\n-x 'spec/*,test/*'")
      temp_file.close

      args = options.send(:args_from_options_file, temp_file.path)
      expect(args).to eq(['-f', '*.rb,*.rake', '-x', 'spec/*,test/*'])
    end

    it 'parses arguments with double quotes' do
      temp_file.write('-f "*.rb,*.rake"')
      temp_file.close

      args = options.send(:args_from_options_file, temp_file.path)
      expect(args).to eq(['-f', '*.rb,*.rake'])
    end

    it 'handles mixed quotes' do
      temp_file.write('-f "*.rb" -x \'spec/*\'')
      temp_file.close

      args = options.send(:args_from_options_file, temp_file.path)
      expect(args).to eq(['-f', '*.rb', '-x', 'spec/*'])
    end

    it 'handles quotes with spaces' do
      temp_file.write('-f "*.rb,lib/**/*.rb" -x "spec with spaces/*"')
      temp_file.close

      args = options.send(:args_from_options_file, temp_file.path)
      expect(args).to eq(['-f', '*.rb,lib/**/*.rb', '-x', 'spec with spaces/*'])
    end

    it 'ignores empty lines and comments' do
      temp_file.write("# This is a comment\n-l sample.lcov\n\n-p /path")
      temp_file.close

      args = options.send(:args_from_options_file, temp_file.path)
      expect(args).to eq(['-l', 'sample.lcov', '-p', '/path'])
    end

    it 'handles multiple arguments on one line' do
      temp_file.write('-l sample.lcov -p /path -f "*.rb"')
      temp_file.close

      args = options.send(:args_from_options_file, temp_file.path)
      expect(args).to eq(['-l', 'sample.lcov', '-p', '/path', '-f', '*.rb'])
    end

    it 'ensures parsed values from quoted glob lists have quotes removed' do
      temp_file.write('-f "*.rb,lib/**/*.rb" -x "spec/*,test/*"')
      temp_file.close

      args = options.send(:args_from_options_file, temp_file.path)
      expect(args).to eq(['-f', '*.rb,lib/**/*.rb', '-x', 'spec/*,test/*'])

      options.parse(args)
      expect(options.glob_allow_filters).to eq(['*.rb', 'lib/**/*.rb'])
      expect(options.glob_reject_filters).to eq(['spec/*', 'test/*'])
    end
  end

  describe 'file filter options with quotes' do
    it 'parses include-files with comma-separated values' do
      options.parse(['-f', '*.rb,lib/**/*.rb'])
      expect(options.glob_allow_filters).to eq(['*.rb', 'lib/**/*.rb'])
    end

    it 'parses exclude-files with comma-separated values' do
      options.parse(['-x', 'spec/*,test/*'])
      expect(options.glob_reject_filters).to eq(['spec/*', 'test/*'])
    end

    it 'handles complex glob patterns' do
      options.parse(['-f', '*.rb,app/**/*.rb,lib/**/*.{rb,rake}'])
      expect(options.glob_allow_filters).to eq(['*.rb', 'app/**/*.rb', 'lib/**/*.{rb,rake}'])
    end

    it 'handles multiple brace patterns' do
      options.parse(['-f', '*.{rb,rake},lib/**/*.{rb,rake,ru}'])
      expect(options.glob_allow_filters).to eq(['*.{rb,rake}', 'lib/**/*.{rb,rake,ru}'])
    end
  end
end
