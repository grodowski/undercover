# frozen_string_literal: true

require 'open3'
require 'time'

module Undercover
  # The lines a change adds, read from the system `git` executable, which must be on PATH.
  class Changeset # rubocop:disable Metrics/ClassLength
    T_ZERO = Time.strptime('0', '%s').freeze

    # Raised when git is missing, the repository cannot be opened or a ref is unknown
    class GitError < StandardError; end

    # Diff output is parsed, so keep user and system config and Git's environment from
    # changing its format. Repository-local config still applies: the flags below
    # override the settings in it that would.
    GIT_ENV = {
      'GIT_CONFIG_GLOBAL' => File::NULL,
      'GIT_CONFIG_NOSYSTEM' => '1',
      'GIT_DIFF_OPTS' => nil,
      'GIT_EXTERNAL_DIFF' => nil
    }.freeze

    # Plumbing rather than `git diff`, which rewrites the index to refresh its stat data.
    # Plumbing reads only, and skips files whose stat changed but whose content did not.
    DIFF_FLAGS = %w[
      -U0
      --no-renames
      --no-ext-diff
      --no-textconv
      --no-color
      --no-relative
      --inter-hunk-context=0
      --src-prefix=a/
      --dst-prefix=b/
    ].freeze

    # Settings GIT_ENV would drop although they decide whether git may open the
    # repository at all (safe.directory), how the working tree compares to the index
    # (line endings), or whether a sparse index stays sparse instead of expanding across
    # the whole repository (index.sparse). Carried over from user and system config onto
    # the command line.
    FORWARDED_CONFIG = '^(safe\.directory|core\.autocrlf|core\.eol|index\.sparse)$'
    FORWARDED_SCOPES = %w[system global command].freeze

    HUNK_HEADER = /\A@@ -\d+(?:,(?<old_count>\d+))? \+(?<new_start>\d+)(?:,(?<new_count>\d+))? @@/
    DIFF_HEADER = 'diff --git '
    ESCAPES = {'a' => "\a", 'b' => "\b", 't' => "\t", 'n' => "\n", 'v' => "\v", 'f' => "\f", 'r' => "\r"}.freeze

    # @param dir [String, nil] the repository's git dir, or a `.git` file of a linked
    #   worktree. Its parent directory is the working tree. When nil, the repository is
    #   discovered from the current directory, honouring GIT_DIR and GIT_WORK_TREE.
    # @param compare_base [String, nil] ref to report changes since
    # @param filter_set [Undercover::FilterSet, nil]
    # @param commits_only [Boolean] diff compare_base against HEAD, ignoring the index
    #   and working tree
    def initialize(dir, compare_base = nil, filter_set = nil, commits_only: false)
      raise ArgumentError, 'commits_only requires a compare_base' if commits_only && !compare_base
      raise ArgumentError, "invalid compare ref: #{compare_base}" if compare_base.to_s.start_with?('-')

      @repo_args = repo_args_for(dir)
      @compare_base = compare_base
      @filter_set = filter_set
      @commits_only = commits_only
    end

    # @return String absolute path to the repository working directory
    def repo_workdir
      @repo_workdir ||= git!('rev-parse', '--show-toplevel').chomp.force_encoding(Encoding::UTF_8)
    end

    # Answers from HEAD's tree rather than the disk, so it holds for files a sparse
    # checkout left out of the working tree.
    # @param path [String] relative to the repository root
    # @return Boolean whether HEAD has a file or directory at path
    def head_path?(path)
      git('cat-file', '-e', "HEAD:#{path}").last.success?
    end

    # Changes outside the coverage root belong to another project in the same
    # repository, so editing them does not make this project's coverage stale.
    def last_modified
      mod = file_paths.map do |f|
        path = File.join(repo_workdir, f)
        File.exist?(path) ? File.mtime(path) : T_ZERO
      end.max
      mod || T_ZERO
    end

    def file_paths
      full_diff.keys.sort
    end

    def each_changed_line
      full_diff.each do |filepath, lines|
        next if filter_set && !filter_set.include?(filepath)

        lines.each { |line_no| yield filepath, line_no }
      end
    end

    def validate(lcov_report_path)
      return :no_changes if full_diff.empty?

      :stale_coverage if last_modified > File.mtime(lcov_report_path)
    end

    def filter_with(filter_set)
      @full_diff = nil
      @filter_set = filter_set
    end

    private

    attr_reader :compare_base, :filter_set, :commits_only

    # An explicit --git-dir pins both the repository and its working tree, as libgit2
    # did. Git follows a `.git` file given as --git-dir to a linked worktree's gitdir.
    # Without one, ask git where the repository is from here, honouring GIT_DIR,
    # GIT_WORK_TREE and core.worktree, and pin that so later calls do not depend on
    # the working directory.
    def repo_args_for(dir)
      return ["--git-dir=#{File.expand_path(dir)}", "--work-tree=#{File.dirname(File.expand_path(dir))}"] if dir

      @repo_args = []
      git_dir, @repo_workdir = git!('rev-parse', '--absolute-git-dir', '--show-toplevel')
                               .force_encoding(Encoding::UTF_8).split("\n")
      ["--git-dir=#{git_dir}", "--work-tree=#{@repo_workdir}"]
    end

    # Maps each changed path to the line numbers the change adds in it.
    #
    # Diffs the working tree against `compare_base` (or HEAD without one), as it makes
    # sense to run undercover against the most recent file versions; git leaves out
    # files a sparse checkout skips. With `commits_only`, diffs `compare_base` against
    # HEAD instead and ignores the index and working tree.
    def full_diff
      @full_diff ||= begin
        command = commits_only ? ['diff-tree', '-r', base_commit, 'HEAD'] : ['diff-index', base_commit || 'HEAD']
        command.insert(1, '-p', *DIFF_FLAGS)
        parse_diff(git!('-c', 'core.quotePath=false', *command, '--', *pathspec, env: GIT_ENV, forward_config: true))
      end
    end

    def pathspec
      root = filter_set&.coverage_root
      root.nil? || root.empty? ? [] : [":(literal,top)#{root}"]
    end

    # The merge base of compare_base and HEAD. Shallow or grafted clones may hold no
    # common ancestor, so compare against compare_base itself then.
    def base_commit
      return unless compare_base

      out, = git('merge-base', compare_base, 'HEAD')
      out.empty? ? verified_commit(compare_base) : out.chomp
    end

    def verified_commit(ref)
      _, _, status = git('rev-parse', '--verify', '--quiet', "#{ref}^{commit}")
      return ref if status.success?

      raise GitError, "compare ref `#{ref}` was not found in the local repository, " \
                      'fetch it first (e.g. `git fetch origin <branch>`)'
    end

    def parse_diff(output) # rubocop:disable Metrics/MethodLength
      changes = {}
      lines = output.split("\n")
      current = nil
      i = 0
      while i < lines.length
        line = lines[i]
        i += 1
        if line.start_with?(DIFF_HEADER)
          current = changes[diff_header_path(line)] = []
        elsif current && (hunk = HUNK_HEADER.match(line))
          i = read_hunk(lines, i, hunk, current)
        end
      end
      changes
    end

    # Counts through a hunk body by its header, so that a removed line starting with
    # `--- ` or `diff ` cannot be taken for the next header.
    # @return Integer index of the first line after the hunk
    def read_hunk(lines, pos, hunk, added) # rubocop:disable Metrics/MethodLength, Metrics/AbcSize
      old_left = (hunk[:old_count] || 1).to_i
      new_left = (hunk[:new_count] || 1).to_i
      line_no = hunk[:new_start].to_i
      while (old_left.positive? || new_left.positive?) && pos < lines.length
        case lines[pos][0]
        when '+'
          added << line_no
          line_no += 1
          new_left -= 1
        when '-'
          old_left -= 1
        when '\\' then nil # "\ No newline at end of file"
        else # context, empty when diff.suppressBlankEmpty is set
          line_no += 1
          new_left -= 1
          old_left -= 1
        end
        pos += 1
      end
      pos
    end

    # Without renames both sides name the same path, `a/<path> b/<path>`, so the path is
    # the first half. Git quotes paths holding special characters, C-style.
    def diff_header_path(line)
      rest = line.byteslice(DIFF_HEADER.bytesize..)
      path = if rest.start_with?('"')
               unquote(rest)
             else
               rest.byteslice(0, (rest.bytesize - 1) / 2)
             end
      path.delete_prefix('a/').force_encoding(Encoding::UTF_8)
    end

    def unquote(quoted)
      body = quoted[/\A"((?:[^"\\]|\\.)*)"/n, 1].to_s
      body.gsub(/\\([0-7]{3}|.)/n) do
        esc = Regexp.last_match(1)
        esc.length == 3 ? esc.to_i(8).chr : ESCAPES.fetch(esc, esc)
      end
    end

    def git!(*args, **)
      out, err, status = git(*args, **)
      return out if status.success?

      raise GitError, "`git #{args.join(' ')}` failed: #{err.force_encoding(Encoding::UTF_8).strip}"
    end

    # @return [Array(String, String, Process::Status)] binary stdout and stderr, status
    def git(*, env: {}, forward_config: false)
      config = forward_config ? forwarded_config_args : []
      Open3.capture3(env, 'git', *@repo_args, *config, *, binmode: true)
    rescue Errno::ENOENT
      raise GitError, 'undercover requires the `git` executable on PATH'
    end

    def forwarded_config_args
      @forwarded_config_args ||= begin
        # exits 1 with no output when nothing matches
        out, = git('config', '--show-scope', '-z', '--get-regexp', FORWARDED_CONFIG)
        out.split("\0").each_slice(2).flat_map do |scope, pair|
          next [] unless FORWARDED_SCOPES.include?(scope) && pair

          key, value = pair.split("\n", 2)
          ['-c', "#{key}=#{value}"]
        end
      end
    end
  end
end
