# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'

# Builds throwaway repositories with the system git, for layouts the fixture repositories
# cannot hold: worktrees, sparse and shallow checkouts, reftable and local config.
describe Undercover::Changeset do
  around do |example|
    Dir.mktmpdir do |dir|
      @tmp = File.realpath(dir)
      example.run
    end
  end

  let(:repo) { File.join(@tmp, 'repo') }

  # isolated from the developer's git config, which may sign commits or run hooks
  def git(dir, *args)
    system('git', '-C', dir, '-c', 'user.name=spec', '-c', 'user.email=spec@example.com',
           '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null', '-c', 'init.defaultBranch=main',
           '-c', 'protocol.file.allow=always', *args,
           exception: true, out: File::NULL, err: File::NULL)
  end

  def write(path, content)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
  end

  def changed_lines(changeset)
    lines = Hash.new { |h, k| h[k] = [] }
    changeset.each_changed_line { |path, line_no| lines[path] << line_no }
    lines
  end

  # main holds apps/dash/main.rb, apps/admin/admin.rb and README.md
  def init_repo(dir = repo, *init_args)
    FileUtils.mkdir_p(dir)
    git(dir, 'init', '-q', *init_args)
    write(File.join(dir, 'apps/dash/main.rb'), "def main\n  1\nend\n")
    write(File.join(dir, 'apps/admin/admin.rb'), "def admin\nend\n")
    write(File.join(dir, 'README.md'), "readme\n")
    git(dir, 'add', '.')
    git(dir, 'commit', '-qm', 'init')
  end

  def git_supports?(*args)
    system('git', *args, out: File::NULL, err: File::NULL)
  end

  describe 'finding the repository' do
    before do
      init_repo
      write(File.join(repo, 'apps/dash/main.rb'), "def main\n  1\n  2\nend\n")
    end

    it 'discovers it from a subdirectory without a git dir' do
      changeset = Dir.chdir(File.join(repo, 'apps/dash')) { described_class.new(nil).tap(&:file_paths) }

      expect(changeset.repo_workdir).to eq(repo)
      expect(changed_lines(changeset)).to eq('apps/dash/main.rb' => [3])
    end

    it 'follows GIT_DIR and a core.worktree set apart from the checkout' do
      gitdir = File.join(@tmp, 'elsewhere.git')
      FileUtils.mv(File.join(repo, '.git'), gitdir)
      git(@tmp, '--git-dir', gitdir, 'config', 'core.worktree', repo)

      original = ENV.fetch('GIT_DIR', nil)
      ENV['GIT_DIR'] = gitdir
      changeset = Dir.chdir(@tmp) { described_class.new(nil).tap(&:file_paths) }

      expect(changeset.repo_workdir).to eq(repo)
      expect(changed_lines(changeset)).to eq('apps/dash/main.rb' => [3])
    ensure
      ENV['GIT_DIR'] = original
    end

    it 'opens a linked worktree from its .git file' do
      worktree = File.join(@tmp, 'wt')
      git(repo, 'worktree', 'add', '-q', worktree)
      write(File.join(worktree, 'README.md'), "readme\nmore\n")

      changeset = described_class.new(File.join(worktree, '.git'))

      expect(File.file?(File.join(worktree, '.git'))).to be(true)
      expect(changeset.repo_workdir).to eq(worktree)
      expect(changed_lines(changeset)).to eq('README.md' => [2])
      expect(changeset.head_path?('apps/admin/admin.rb')).to be(true)
    end

    it 'discovers a linked worktree from inside it' do
      worktree = File.join(@tmp, 'wt')
      git(repo, 'worktree', 'add', '-q', worktree)
      write(File.join(worktree, 'apps/admin/admin.rb'), "def admin\n  :x\nend\n")

      changeset = Dir.chdir(File.join(worktree, 'apps')) { described_class.new(nil).tap(&:file_paths) }

      expect(changeset.repo_workdir).to eq(worktree)
      expect(changed_lines(changeset)).to eq('apps/admin/admin.rb' => [2])
    end

    it 'raises a GitError outside a repository' do
      changeset = described_class.new(File.join(@tmp, 'nope', '.git'))
      expect { changeset.repo_workdir }.to raise_error(described_class::GitError, /rev-parse --show-toplevel/)
    end

    it 'raises a GitError when git is not on PATH' do
      allow(Open3).to receive(:capture3).and_raise(Errno::ENOENT)
      changeset = described_class.new(File.join(repo, '.git'))

      expect { changeset.file_paths }.to raise_error(described_class::GitError, /`git` executable on PATH/)
    end
  end

  it 'reads a reftable repository' do
    skip 'git without reftable support' unless git_supports?('init', '-q', '--ref-format=reftable',
                                                             File.join(@tmp, 'probe'))

    init_repo(repo, '--ref-format=reftable')
    git(repo, 'checkout', '-qb', 'feature')
    write(File.join(repo, 'README.md'), "readme\nfeature\n")
    git(repo, 'commit', '-qam', 'feature')
    write(File.join(repo, 'apps/dash/main.rb'), "def main\n  1\n  2\nend\n")

    changeset = described_class.new(File.join(repo, '.git'), 'main')

    expect(changed_lines(changeset)).to eq('README.md' => [2], 'apps/dash/main.rb' => [3])
    expect(changeset.head_path?('apps/admin/admin.rb')).to be(true)
  end

  describe 'in a cone-mode sparse checkout' do
    before do
      init_repo
      git(repo, 'checkout', '-qb', 'feature')
      write(File.join(repo, 'apps/admin/admin.rb'), "def admin\n  :changed\nend\n")
      git(repo, 'commit', '-qam', 'admin change')
      git(repo, 'sparse-checkout', 'set', '--cone', 'apps/dash')
      write(File.join(repo, 'apps/dash/main.rb'), "def main\n  1\n  2\nend\n")
    end

    it 'leaves out the files it skips, against the working tree' do
      expect(File.exist?(File.join(repo, 'apps/admin'))).to be(false)
      changeset = described_class.new(File.join(repo, '.git'), 'main')

      expect(changed_lines(changeset)).to eq('apps/admin/admin.rb' => [2], 'apps/dash/main.rb' => [3])
      expect(changeset.head_path?('apps/admin')).to be(true)
    end

    it 'reports only committed changes with commits_only' do
      changeset = described_class.new(File.join(repo, '.git'), 'main', commits_only: true)

      expect(changed_lines(changeset)).to eq('apps/admin/admin.rb' => [2])
    end

    it 'adds the untracked files it holds with include_untracked' do
      write(File.join(repo, 'apps/dash/new.rb'), "def new\nend\n")
      changeset = described_class.new(File.join(repo, '.git'), 'main', include_untracked: true)

      expect(changed_lines(changeset)).to eq('apps/admin/admin.rb' => [2], 'apps/dash/main.rb' => [3],
                                             'apps/dash/new.rb' => [1, 2])
    end
  end

  describe 'with untracked files' do
    before do
      init_repo
      write(File.join(repo, '.gitignore'), "ignored.rb\n")
      write(File.join(repo, '.gitattributes'), "generated.rb binary\n")
      write(File.join(repo, 'apps/dash/main.rb'), "def main\n  1\n  2\nend\n")
      write(File.join(repo, 'apps/dash/new.rb'), "def new\n  :n\nend")
      write(File.join(repo, 'apps/admin/new.rb'), "def other\nend\n")
      write(File.join(repo, 'apps/dash/ignored.rb'), "def ignored\nend\n")
      write(File.join(repo, 'apps/dash/generated.rb'), "def generated\nend\n")
      write(File.join(repo, 'apps/dash/blob.bin'), "\0\1\2\n")
      write(File.join(repo, 'apps/dash/empty.rb'), '')
      File.symlink('main.rb', File.join(repo, 'apps/dash/link.rb'))
    end

    it 'leaves them out by default' do
      changeset = described_class.new(File.join(repo, '.git'))

      expect(changed_lines(changeset)).to eq('apps/dash/main.rb' => [3])
    end

    it 'reports each as git reports a new file, skipping ignored files' do
      changeset = described_class.new(File.join(repo, '.git'), include_untracked: true)

      expect(changeset.file_paths).to eq(%w[.gitattributes .gitignore apps/admin/new.rb apps/dash/blob.bin
                                            apps/dash/empty.rb apps/dash/generated.rb apps/dash/link.rb
                                            apps/dash/main.rb apps/dash/new.rb])
      expect(changed_lines(changeset)).to eq('.gitattributes' => [1], '.gitignore' => [1],
                                             'apps/admin/new.rb' => [1, 2], 'apps/dash/link.rb' => [1],
                                             'apps/dash/main.rb' => [3], 'apps/dash/new.rb' => [1, 2, 3])
    end

    it 'adds them to an empty index when the repository has none' do
      FileUtils.rm(File.join(repo, '.git/index'))
      changeset = described_class.new(File.join(repo, '.git'), include_untracked: true)

      expect(changed_lines(changeset)).to include('apps/dash/new.rb' => [1, 2, 3])
    end

    it 'leaves the index alone' do
      index = File.join(repo, '.git/index')
      before = File.binread(index)
      described_class.new(File.join(repo, '.git'), include_untracked: true).file_paths

      expect(File.binread(index)).to eq(before)
    end

    it 'names them from the repository root, from a subdirectory without a git dir' do
      changeset = Dir.chdir(File.join(repo, 'apps/dash')) do
        described_class.new(nil, include_untracked: true).tap(&:file_paths)
      end

      expect(changeset.file_paths).to include('apps/admin/new.rb', 'apps/dash/new.rb', '.gitignore')
    end

    it 'keeps to the coverage root' do
      changeset = described_class.new(File.join(repo, '.git'), nil,
                                      Undercover::FilterSet.new(['*.rb'], [], [], coverage_root: 'apps/admin'),
                                      include_untracked: true)

      expect(changeset.file_paths).to eq(%w[apps/admin/new.rb])
    end
  end

  describe 'in a shallow clone without a merge base' do
    let(:clone) { File.join(@tmp, 'clone') }

    before do
      init_repo
      git(repo, 'checkout', '-qb', 'feature')
      write(File.join(repo, 'README.md'), "readme\nfeature\n")
      git(repo, 'commit', '-qam', 'feature')
      git(repo, 'checkout', '-q', 'main')
      write(File.join(repo, 'apps/dash/main.rb'), "def main\n  1\n  :main\nend\n")
      git(repo, 'commit', '-qam', 'main moved on')

      git(@tmp, 'clone', '-q', '--depth', '1', '--branch', 'feature', "file://#{repo}", clone)
      git(clone, 'fetch', '-q', '--depth', '1', 'origin', 'main:refs/remotes/origin/main')
    end

    it 'diffs against the compare ref itself' do
      changeset = described_class.new(File.join(clone, '.git'), 'origin/main', commits_only: true)

      expect(changeset.file_paths).to eq(['README.md', 'apps/dash/main.rb'])
      expect(changed_lines(changeset)).to eq('README.md' => [2])
    end

    it 'raises a GitError when the compare ref is missing' do
      changeset = described_class.new(File.join(clone, '.git'), 'origin/missing')

      expect { changeset.file_paths }.to raise_error(described_class::GitError, /`origin\/missing` was not found/)
    end
  end

  it 'refuses a compare ref that looks like an option' do
    expect { described_class.new(nil, '--output=/tmp/x') }.to raise_error(ArgumentError, /invalid compare ref/)
  end

  # Plumbing ignores diff settings, so none of these may change what is parsed, while the
  # user's own config must still apply: Git LFS keeps its filter driver in ~/.gitconfig.
  it 'ignores diff settings in git config and the environment, but honours filter drivers' do
    global = File.join(@tmp, 'gitconfig')
    File.write(global, <<~CONFIG)
      [filter "fake-lfs"]
      \tclean = sed s/^REAL/POINTER/
      \tsmudge = sed s/^POINTER/REAL/
      \trequired = true
    CONFIG
    with_env('GIT_CONFIG_GLOBAL' => global) do
      init_repo
      write(File.join(repo, '.gitattributes'), "*.rb diff=upcase\n*.bin filter=fake-lfs\n")
      write(File.join(repo, 'asset.bin'), "REAL content\n")
      write(File.join(repo, "z\u00f3\u0142w.rb"), "a\n")
      git(repo, 'add', '.')
      git(repo, 'commit', '-qm', 'attributes')
    end
    File.open(File.join(repo, '.git/config'), 'a') { |config| config.write(<<~CONFIG) }
      [diff]
      \tnoprefix = true
      \tmnemonicPrefix = true
      \trelative = true
      \tcontext = 9
      \tinterHunkContext = 20
      \trenames = copies
      \texternal = false
      [diff "upcase"]
      \ttextconv = tr a-z A-Z
      [color]
      \tui = always
      [core]
      \tquotePath = false
    CONFIG

    FileUtils.touch(File.join(repo, 'asset.bin'), mtime: Time.now + 60) # stat changed, cleaned content did not
    write(File.join(repo, 'apps/dash/main.rb'), "def main\n  1\n  2\nend\n# tail\n")
    write(File.join(repo, "z\u00f3\u0142w.rb"), "a\nb\n")
    git(repo, 'mv', 'apps/admin/admin.rb', 'apps/admin/moved.rb')
    changeset = described_class.new(File.join(repo, '.git'))

    with_env('GIT_CONFIG_GLOBAL' => global, 'GIT_DIFF_OPTS' => '--unified=5', 'GIT_EXTERNAL_DIFF' => 'false') do
      Dir.chdir(File.join(repo, 'apps')) do
        expect(changeset.file_paths)
          .to eq(['apps/admin/admin.rb', 'apps/admin/moved.rb', 'apps/dash/main.rb', "z\u00f3\u0142w.rb"])
        expect(changed_lines(changeset))
          .to eq('apps/admin/moved.rb' => [1, 2], 'apps/dash/main.rb' => [3, 5], "z\u00f3\u0142w.rb" => [2])
      end
    end
  end

  describe 'parsing the diff' do
    before { init_repo }

    it 'handles binary files, deletions, quoted names, missing newlines and lines that look like headers' do
      write(File.join(repo, 'blob.bin'), "\x00\x01".b)
      write(File.join(repo, 'two words.rb'), "a\n")
      write(File.join(repo, 'zół\\w.rb'), 'a')
      write(File.join(repo, "say \"hi\"\t.rb"), "a\n")
      write(File.join(repo, 'headers.rb'), "-- a/x\nkeep\n")
      git(repo, 'add', '.')
      git(repo, 'commit', '-qm', 'more')

      write(File.join(repo, 'blob.bin'), "\x00\x02".b)
      FileUtils.rm(File.join(repo, 'README.md'))
      write(File.join(repo, 'two words.rb'), "a\nb\n")
      write(File.join(repo, 'zół\\w.rb'), "a\nb")
      write(File.join(repo, "say \"hi\"\t.rb"), "a\nb\n")
      write(File.join(repo, 'headers.rb'), "keep\ndiff --git a/y b/y\n@@ -1 +1 @@\n")

      changeset = described_class.new(File.join(repo, '.git'))

      expect(changeset.file_paths).to eq(
        ['README.md', 'blob.bin', 'headers.rb', "say \"hi\"\t.rb", 'two words.rb', 'zół\\w.rb']
      )
      expect(changed_lines(changeset)).to eq(
        'headers.rb' => [2, 3], "say \"hi\"\t.rb" => [2], 'two words.rb' => [2], 'zół\\w.rb' => [1, 2]
      )
      expect(changeset.file_paths.map(&:encoding).uniq).to eq([Encoding::UTF_8])
    end

    it 'leaves the index alone and skips files whose stat changed but whose content did not' do
      index = File.join(repo, '.git/index')
      FileUtils.touch(File.join(repo, 'README.md'), mtime: Time.now + 60)
      before = File.binread(index)

      expect(described_class.new(File.join(repo, '.git')).file_paths).to eq([])
      expect(File.binread(index)).to eq(before)
    end
  end

  describe 'last_modified' do
    before do
      init_repo
      write(File.join(repo, 'apps/dash/main.rb'), "def main\n  1\n  2\nend\n")
      write(File.join(repo, 'apps/admin/admin.rb'), "def admin\n  :x\nend\n")
    end

    it 'ignores changes outside the coverage root' do
      FileUtils.touch(File.join(repo, 'apps/dash/main.rb'), mtime: Time.at(1_000))
      FileUtils.touch(File.join(repo, 'apps/admin/admin.rb'), mtime: Time.at(2_000))
      changeset = described_class.new(File.join(repo, '.git'))
      expect(changeset.last_modified).to eq(Time.at(2_000))

      changeset.filter_with(Undercover::FilterSet.new(['*.rb'], [], [], coverage_root: 'apps/dash'))
      expect(changeset.last_modified).to eq(Time.at(1_000))

      changeset.filter_with(Undercover::FilterSet.new(['*.rb'], [], [], coverage_root: 'apps/none'))
      expect(changeset.last_modified).to eq(described_class::T_ZERO)
    end

    it 'counts a deleted file as never modified' do
      FileUtils.rm(File.join(repo, 'apps/dash/main.rb'))
      FileUtils.touch(File.join(repo, 'apps/admin/admin.rb'), mtime: Time.at(2_000))
      changeset = described_class.new(File.join(repo, '.git'))

      expect(changeset.file_paths).to include('apps/dash/main.rb')
      expect(changeset.last_modified).to eq(Time.at(2_000))
    end

    it 'scopes diffs to the coverage root from a subdirectory and reports no_changes when empty' do
      report_path = File.join(@tmp, 'coverage.json')
      File.write(report_path, '{}')
      dash_filter = Undercover::FilterSet.new(['*.rb'], [], [], coverage_root: 'apps/dash')
      none_filter = Undercover::FilterSet.new(['*.rb'], [], [], coverage_root: 'apps/none')

      Dir.chdir(File.join(repo, 'apps/dash')) do
        changeset = described_class.new(nil, nil, dash_filter)
        expect(changeset.file_paths).to eq(['apps/dash/main.rb'])

        changeset.filter_with(none_filter)
        expect(changeset.file_paths).to eq([])
        expect(changeset.validate(report_path)).to eq(:no_changes)
      end

      git(repo, 'checkout', '-qb', 'feature')
      git(repo, 'commit', '-qam', 'both apps')
      committed = described_class.new(File.join(repo, '.git'), 'main', dash_filter, commits_only: true)
      expect(committed.file_paths).to eq(['apps/dash/main.rb'])
    end
  end

  def with_env(vars)
    original = vars.keys.to_h { |k| [k, ENV.fetch(k, nil)] }
    vars.each { |k, v| ENV[k] = v }
    yield
  ensure
    original.each { |k, v| ENV[k] = v }
  end
end
