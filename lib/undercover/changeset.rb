# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'time'
require 'tmpdir'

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
    # @param include_untracked [Boolean] also report untracked files that are not
    #   ignored, every line of them added
    def initialize(dir, compare_base = nil, filter_set = nil, commits_only: false, include_untracked: false)
      raise ArgumentError, 'commits_only requires a compare_base' if commits_only && !compare_base
      raise ArgumentError, 'commits_only cannot include untracked files' if commits_only && include_untracked
      raise ArgumentError, "invalid compare ref: #{compare_base}" if compare_base.to_s.start_with?('-')

      @repo_args = repo_args_for(dir)
      @compare_base = compare_base
      @filter_set = filter_set
      @commits_only = commits_only
      @include_untracked = include_untracked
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

    attr_reader :compare_base, :filter_set, :commits_only, :include_untracked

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
        with_untracked_index { |env| parse_diff(git!(*command, '--', *pathspec, env: env)) }
      end
    end

    # diff-index only compares the paths the index holds, so it never lists an untracked
    # file. With include_untracked it diffs against a copy of the index in which `git add -N`
    # has marked the untracked, non-ignored files as new without staging them, so git
    # reports each one as it reports any new file: binary files, symlinks and attributes
    # as git decides. The real index is left alone.
    def with_untracked_index
      return yield({}) unless include_untracked

      Dir.mktmpdir('undercover') do |dir|
        env = {'GIT_INDEX_FILE' => File.join(dir, 'index')}
        index = git!('rev-parse', '--git-path', 'index').chomp
        FileUtils.cp(index, env['GIT_INDEX_FILE']) if File.exist?(index)
        git!('add', '--intent-to-add', '--', *(pathspec.empty? ? [':(top)'] : pathspec), env: env)
        yield env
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
        else # context, which GIT_DIFF_OPTS can add despite -U0
          line_no += 1
          new_left -= 1
          old_left -= 1
        end
        pos += 1
      end
      pos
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

    def git!(*args, env: {})
      out, err, status = git(*args, env: env)
      return out if status.success?

      raise GitError, "`git #{args.join(' ')}` failed: #{err.force_encoding(Encoding::UTF_8).strip}"
    end

    # @return [Array(String, String, Process::Status)] binary stdout and stderr, status
    def git(*, env: {})
      Open3.capture3(env, 'git', *@repo_args, *, binmode: true)
    rescue Errno::ENOENT
      raise GitError, 'undercover requires the `git` executable on PATH'
    end
  end
end
