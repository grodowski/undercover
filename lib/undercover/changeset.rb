# frozen_string_literal: true

require 'open3'
require 'time'

module Undercover
  # The lines a change adds, read from the system `git` executable, which must be on PATH.
  class Changeset # rubocop:disable Metrics/ClassLength
    T_ZERO = Time.strptime('0', '%s').freeze

    # Raised when git is missing, the repository cannot be opened or a ref is unknown
    class GitError < StandardError; end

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
    # Plumbing (diff-index, diff-tree) rather than `git diff`: it never rewrites the index,
    # and it ignores the diff settings in git config (prefixes, renames, textconv, external
    # diffs, colour, context), so the output is plain to parse. The rest of the user's config
    # still applies, such as filter drivers (Git LFS) and line endings.
    #
    # Diffs the working tree against `compare_base` (or HEAD without one), as it makes
    # sense to run undercover against the most recent file versions; git leaves out
    # files a sparse checkout skips. With `commits_only`, diffs `compare_base` against
    # HEAD instead and ignores the index and working tree.
    def full_diff
      @full_diff ||= begin
        command = commits_only ? ['diff-tree', '-r', base_commit, 'HEAD'] : ['diff-index', base_commit || 'HEAD']
        command.insert(1, '-p', '-U0')
        git_stream!(*command, '--', *pathspec) { |io| parse_diff(io) }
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

    # Reads the patch line by line, as holding a large one in memory takes many times its size
    def parse_diff(io)
      changes = {}
      current = nil
      while (line = io.gets("\n", chomp: true))
        if line.start_with?(DIFF_HEADER)
          current = changes[diff_header_path(line)] = []
        elsif current && (hunk = HUNK_HEADER.match(line))
          read_hunk(io, hunk, current)
        end
      end
      changes
    end

    # Counts through a hunk body by its header, so that a removed line starting with
    # `--- ` or `diff ` cannot be taken for the next header.
    def read_hunk(io, hunk, added) # rubocop:disable Metrics/MethodLength
      old_left = (hunk[:old_count] || 1).to_i
      new_left = (hunk[:new_count] || 1).to_i
      line_no = hunk[:new_start].to_i
      while (old_left.positive? || new_left.positive?) && (line = io.gets("\n"))
        case line[0]
        when '+'
          added << line_no
          line_no += 1
          new_left -= 1
        when '-'
          old_left -= 1
        when '\\' then nil # "\ No newline at end of file"
        else # context, which GIT_DIFF_OPTS can add despite -U0
          line_no += 1
          new_left -= 1
          old_left -= 1
        end
      end
    end

    # Without renames both sides name the same path, `a/<path> b/<path>`, so the path is
    # the first half. Git quotes paths holding special characters, C-style, and by default
    # (core.quotePath) any non-ASCII ones.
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

    def git!(*args)
      out, err, status = git(*args)
      return out if status.success?

      raise_git_error(args, err)
    end

    # Yields git's binary stdout as it is written
    # @return the block's result
    def git_stream!(*args)
      Open3.popen3('git', *@repo_args, *args) do |stdin, stdout, stderr, wait_thread|
        stdin.close
        [stdout, stderr].each(&:binmode)
        err_reader = Thread.new { stderr.read } # drained alongside stdout, or git blocks on a full pipe
        result = yield stdout
        err = err_reader.value
        wait_thread.value.success? ? result : raise_git_error(args, err)
      end
    rescue Errno::ENOENT
      raise_git_missing
    end

    def raise_git_error(args, err)
      raise GitError, "`git #{args.join(' ')}` failed: #{err.force_encoding(Encoding::UTF_8).scrub.strip}"
    end

    def raise_git_missing
      raise GitError, 'undercover requires the `git` executable on PATH'
    end

    # @return [Array(String, String, Process::Status)] binary stdout and stderr, status
    def git(*)
      Open3.capture3('git', *@repo_args, *, binmode: true)
    rescue Errno::ENOENT
      raise_git_missing
    end
  end
end
