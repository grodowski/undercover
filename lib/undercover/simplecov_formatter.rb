# frozen_string_literal: true

require 'simplecov'
require 'json'
require 'undercover/version'

# SimpleCov ships its own simplecov_json_formatter.rb shim that can shadow the
# standalone gem on $LOAD_PATH. Require the gem's classes by subpath (which the
# shim does not define) so the SimpleCovJSONFormatter::* constants are present.
require 'simplecov_json_formatter/result_hash_formatter'
require 'simplecov_json_formatter/result_exporter'

# Patch ResultExporter to allow setting a custom export_path
module SimpleCovJSONFormatter
  class ResultExporter
    def export_path
      # simplecov:disable
      File.join(SimpleCov.coverage_path, SimpleCov::Formatter::Undercover.output_filename || FILENAME)
      # simplecov:enable
    end
  end
end

module SimpleCov # rubocop:disable Style/OneClassPerFile
  class << self
    attr_accessor :filter_definitions

    # Records the filters undercover needs to reproduce SimpleCov's ignore
    # decisions. String/regex filters are serialized declaratively; files
    # dropped by block/array/custom filters (which can't be serialized) are
    # recorded by their project-relative path.
    def track_filtered_out(original_files, filtered_files)
      @filter_definitions ||= extract_filter_definitions
      filtered_file_paths = (original_files.map(&:filename) - filtered_files.map(&:filename))
      filtered_file_paths.each do |file|
        relative_path = file.delete_prefix("#{SimpleCov.root}/")
        next if covered_by_serializable_filters?(relative_path)

        entry = {file: relative_path}
        @filter_definitions << entry unless @filter_definitions.include?(entry)
      end
    end

    # @return Array rules passed to SimpleCov.cover, nil when one of them (a block or
    #   custom filter) can't be serialized and the rest would be too narrow an allow-list
    def cover_filter_definitions
      definitions = extract_cover_filter_definitions(cover_filters)
      return if definitions.include?(nil)
      # Only empty arrays were given, which SimpleCov never matches
      return [{regex: Regexp.union.to_s}] if definitions.empty? && cover_filters.any?

      definitions
    end

    private

    def extract_cover_filter_definitions(filter_list)
      filter_list.flat_map do |filter|
        # Subclasses can override matches?, so only the exact classes are serialized
        if filter.instance_of?(SimpleCov::GlobFilter) then {glob: filter.filter_argument}
        elsif filter.instance_of?(SimpleCov::RegexFilter) then {regex: filter.filter_argument.to_s}
        elsif filter.instance_of?(SimpleCov::ArrayFilter) then extract_cover_filter_definitions(filter.filter_argument)
        else [nil]
        end
      end
    end

    def extract_filter_definitions
      filter_array = []

      filters.each do |filter|
        case filter
        when SimpleCov::StringFilter
          filter_array << {string: filter.filter_argument}
        when SimpleCov::RegexFilter
          filter_array << {regex: filter.filter_argument.source}
        end
      end

      filter_array
    end

    def covered_by_serializable_filters?(relative_path)
      (@filter_definitions || []).any? do |filter_def|
        if filter_def[:string]
          relative_path.include?(filter_def[:string])
        elsif filter_def[:regex]
          relative_path.match?(Regexp.new(filter_def[:regex]))
        end
      end
    end
  end
end

# SimpleCov applies filters inside the private SimpleCov::Result#apply_filters! and
# #apply_cover_filters!, so hook them to populate filter_definitions as files are dropped.
module Undercover # rubocop:disable Style/OneClassPerFile
  module SimplecovResultFilterTracking
    def apply_cover_filters!(_cover_filters)
      files_before = @files.to_a
      super
      SimpleCov.track_filtered_out(files_before, @files) unless SimpleCov.cover_filter_definitions
    end

    def apply_filters!(_filters)
      files_before = @files.to_a
      super
      SimpleCov.track_filtered_out(files_before, @files)
    end
  end
end
SimpleCov::Result.prepend(Undercover::SimplecovResultFilterTracking)

module Undercover # rubocop:disable Style/OneClassPerFile
  class ResultHashFormatterWithRoot < SimpleCovJSONFormatter::ResultHashFormatter
    def format
      formatted_result[:meta] = {timestamp: @result.created_at.to_i}
      format_files
      add_undercover_meta_fields
      add_ignored_files
      add_cover_filters
      formatted_result
    end

    private

    def add_undercover_meta_fields
      formatted_result.tap do |result|
        result[:meta].merge!(simplecov_root: SimpleCov.root, undercover_version: Undercover::VERSION)
      end
    end

    def add_ignored_files
      formatted_result[:meta][:ignored_files] = SimpleCov.filter_definitions || []
    end

    def add_cover_filters
      cover_filters = SimpleCov.cover_filter_definitions || []
      formatted_result[:meta][:cover_filters] = cover_filters if cover_filters.any?
    end

    # format_files uses relative path as keys, as opposed to the superclass method
    def format_files
      formatted_result[:coverage] ||= {}
      @result.files.each do |source_file|
        path = source_file.project_filename.delete_prefix('/')
        formatted_result[:coverage][path] = format_source_file(source_file)
      end
    end

    # SimpleCovJSONFormatter (the simplecov_json_formatter gem) predates method coverage:
    # its per-file hash has only lines and branches
    def format_source_file(source_file)
      super.tap { _1[:methods] = format_methods(source_file) if SimpleCov.method_coverage? }
    end

    def format_methods(source_file)
      source_file.methods.map do |method|
        {
          name: method.to_s,
          start_line: method.start_line,
          end_line: method.end_line,
          coverage: method.skipped? ? 'ignored' : method.coverage
        }
      end
    end
  end

  class UndercoverSimplecovFormatter
    class << self
      attr_accessor :output_filename
    end

    # Own #format instead of inheriting SimpleCov::Formatter::JSONFormatter's,
    # which bypasses #format_result and always writes coverage.json, dropping
    # undercover's meta and custom filename.
    def format(result)
      result_hash = format_result(result)
      SimpleCovJSONFormatter::ResultExporter.new(result_hash).export
      result_hash
    end

    def format_result(result)
      result_hash_formater = ResultHashFormatterWithRoot.new(result)
      result_hash_formater.format
    end
  end
end

module SimpleCov # rubocop:disable Style/OneClassPerFile
  module Formatter
    Undercover = ::Undercover::UndercoverSimplecovFormatter
  end
end
