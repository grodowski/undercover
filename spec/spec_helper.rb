# frozen_string_literal: true

require 'timecop'
require 'pry'

require 'simplecov'

SimpleCov.start do
  enable_coverage(:branch, :method)
  skip(/^\/spec\//)
  skip('lib/undercover/version.rb')
end

# Load undercover files AFTER SimpleCov starts
require 'undercover/simplecov_formatter'
require 'undercover/simplecov_result_adapter'
require 'undercover'

# Now configure SimpleCov formatter to include our formatter
SimpleCov::Formatter::Undercover.output_filename = 'undercover_coverage.json'
SimpleCov.formatter = SimpleCov::Formatter::MultiFormatter.new(
  [SimpleCov::Formatter::HTMLFormatter, SimpleCov::Formatter::Undercover]
)

RSpec.configure do |config|
  # Enable flags like --only-failures and --next-failure
  config.example_status_persistence_file_path = '.rspec_status'

  config.expect_with :rspec do |c|
    c.syntax = :expect
  end

  # SimpleCov.filter_definitions is global and accumulates as files are filtered out.
  # Specs that exercise the filter tracking reset it, so restore it afterwards or the
  # report this very suite generates is built from whatever the last one left behind.
  config.around do |example|
    original_filter_definitions = SimpleCov.filter_definitions
    example.run
  ensure
    SimpleCov.filter_definitions = original_filter_definitions
  end
end

RSpec::Matchers.define :undercover_options do |opts_hash|
  match do |actual|
    opts_hash.all? do |opt_key, opt_value|
      actual_value = actual.send(opt_key)
      if opt_value.is_a?(RSpec::Matchers::BuiltIn::BaseMatcher)
        opt_value.matches?(actual_value)
      else
        actual_value == opt_value
      end
    end
  end
end

def stub_stdout
  allow($stdout).to receive(:puts)
end

# All nodes of a parsed file, nested ones after their parent
def all_nodes(path, source = File.read(path))
  Undercover::Node.parse(source, path).flat_map { |root| root.find_all(->(_) { true }) }
end

def with_name(name)
  ->(node) { node.name == name }
end

def simplecov_coverage_fixture(path)
  opts = Undercover::Options.new.tap { _1.path = Dir.pwd }
  Undercover::SimplecovResultAdapter.parse(File.open(path), opts)
end
