# frozen_string_literal: true

require 'undercover/coverage_root'

module Undercover
  class LcovParseError < StandardError
  end

  class LcovParser
    attr_reader :io, :source_files
    attr_accessor :coverage_root

    def initialize(lcov_io, _opts = nil, only_files: nil)
      @io = lcov_io
      @source_files = {}
      @only_files = only_files&.to_set
      @coverage_root = CoverageRoot::NONE
    end

    def self.parse(lcov_report_path, opts = nil, only_files: nil)
      File.open(lcov_report_path) do |lcov_io|
        return new(lcov_io, opts, only_files: only_files).parse
      end
    end

    def parse
      io.each(&method(:parse_line))
      io.close
      self
    end

    # @return Array paths relative to SimpleCov.root
    def coverage_keys
      source_files.keys
    end

    # @return Boolean whether the report covers any ERB template, before only_files filtering
    def erb_coverage?
      @erb_coverage || false
    end

    # LCOV carries no SimpleCov.root, so coverage is always taken to sit at the repository
    # root. Reports covering a subdirectory need the SimpleCov JSON format.
    def simplecov_root
      nil
    end

    def coverage(filepath)
      source_files[CoverageRoot.strip(filepath, coverage_root)] || []
    end

    def total_coverage
      all_lines = source_files.values.flatten(1)
      return 0 if all_lines.empty?

      all_lines = all_lines.select { _1.size == 2 }
      total_f = all_lines.select { |_line_no, hits| hits.positive? }.size.to_f / all_lines.size
      total_f.round(3)
    end

    def total_branch_coverage
      all_lines = source_files.values.flatten(1)
      return 0 if all_lines.empty?

      all_branches = all_lines.select { _1.size == 4 }
      total_f = all_branches.select { |_l_no, _block_no, _br_no, hits| hits.positive? }.size.to_f / all_branches.size
      total_f.round(3)
    end

    def skipped?(_filepath, _line_no)
      # this is why lcov parser will be deprecated
      false
    end

    def branch_label(_filepath, _branch_no)
      nil
    end

    # supported by SimplecovResultAdapter only
    def method_coverage(_filepath); end

    def ignored_files
      # supported by SimplecovResultAdapter only
      []
    end

    def cover_filters
      # supported by SimplecovResultAdapter only
      []
    end

    private

    # rubocop:disable-next Metrics/MethodLength, Metrics/CyclomaticComplexity, Style/SpecialGlobalVars, Metrics/AbcSize
    def parse_line(line)
      case line
      when /^SF:(.+)/
        filename = $~[1].gsub(/^\.\//, '')
        @erb_coverage ||= filename.end_with?('.erb')
        @current_filename = @only_files.nil? || @only_files.include?(filename) ? filename : nil
        source_files[@current_filename] = [] if @current_filename
      when /^DA:(\d+),(\d+)/
        return unless @current_filename

        line_no = $~[1]
        covered = $~[2]
        source_files[@current_filename] << [line_no.to_i, covered.to_i]
      when /^(BRF|BRH):(\d+)/
        # branches found/hit; no-op
      when /^BRDA:(\d+),(\d+),(\d+),(-|\d+)/
        return unless @current_filename

        line_no = $~[1]
        block_no = $~[2]
        branch_no = $~[3]
        covered = ($~[4] == '-' ? '0' : $~[4])
        source_files[@current_filename] << [line_no.to_i, block_no.to_i, branch_no.to_i, covered.to_i]
      when /^end_of_record$/, /^$/
        @current_filename = nil
      when /^LF:(\d+)|LH:(\d+)/ # lines found, lines hit; no-op
      else
        raise LcovParseError, "could not recognise '#{line}' as valid LCOV"
      end
    end
  end
end
