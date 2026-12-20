# Changelog
All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](http://keepachangelog.com/en/1.0.0/)
and this project adheres to [Semantic Versioning](http://semver.org/spec/v2.0.0.html).

## [Unreleased]
### Removed
- **Breaking:** LCOV support. `Undercover::LcovParser` and `Undercover::LcovParseError` are gone, `coverage/lcov/*.lcov` is no longer picked up automatically and `--lcov` now fails with an error. Generate a JSON report with `SimpleCov::Formatter::Undercover` and pass it with `--simplecov`, or rely on the default `coverage/coverage.json` (see [Migrating from LCOV](README.md#migrating-from-lcov)). `Undercover::Options#lcov` and `Undercover::Report#lcov` were removed

## [0.10.0] - 2026-12-17
### Added
- Use SimpleCov's method coverage when it is enabled (`enable_coverage(:method)`): flag changed methods that were never called, which line coverage reports as covered for one-line methods and misses for changed signatures, and stop flagging called methods whose body has no line events. Projects that already enable method coverage may see new warnings after upgrading ([#282](https://github.com/grodowski/undercover/pull/282) by [@zverok](https://github.com/zverok))

### Changed
- **Breaking:** read diffs with the system `git` executable instead of `rugged`/libgit2, which removes the native extension build. `git` 2.13 or newer must be on `PATH`, so add it to CI images that lack it. `rugged` is no longer installed alongside undercover: add it to your own Gemfile if you relied on that. Code calling `Undercover::Changeset` directly now gets `Undercover::Changeset::GitError` instead of `Rugged` errors; with an explicit git dir it is raised when the repository is first read rather than in `Changeset.new` ([#286](https://github.com/grodowski/undercover/pull/286))
- **Breaking:** without `--git-dir`, git locates the repository from the working directory and honours `GIT_DIR`, `GIT_WORK_TREE` and `core.worktree`, where undercover used to open `./.git` and ignore them. `Undercover::Options#git_dir` defaults to `nil` instead of `'.git'` ([#286](https://github.com/grodowski/undercover/pull/286))
- Repositories using reftable refs, `extensions.worktreeconfig` or a sparse index now work, as do linked worktrees and a monorepo subdirectory without `--git-dir`. Files behind Git LFS or other filter drivers are compared as git compares them ([#286](https://github.com/grodowski/undercover/pull/286))

### Fixed
- A `--compare` ref missing from the local repository fails with a clear error instead of a stack trace ([#286](https://github.com/grodowski/undercover/pull/286))
- Edits outside the covered directory of a monorepo no longer raise a stale coverage warning, and a change touching only those reports no reportable changes ([#286](https://github.com/grodowski/undercover/pull/286))

## [0.9.0] - 2026-10-26
### Added
- ERB view template coverage, opt in with `--include-files '*.rb,*.rake,*.ru,Rakefile,*.erb'`. Requires Ruby 3.2+ and `SimpleCov.enable_coverage :eval` ([#250](https://github.com/grodowski/undercover/pull/250))
- Add `--commits-only` to check only committed changes after `--compare ref`, ignoring the index and working tree, for sparse or partial clones ([#273](https://github.com/grodowski/undercover/pull/273))
- Add coverage report filtering to reduce resource usage ([#263](https://github.com/grodowski/undercover/pull/263))
- Print a one-line hint about UndercoverCI after the text report (in Claude Code sessions, about the undercover Claude Code skill instead); hide it with `--no-hint` or `UNDERCOVER_NO_HINT=1` ([#278](https://github.com/grodowski/undercover/pull/278))

### Changed
- Parse Ruby with Prism instead of imagen and parser: Ruby 3.4/4.0 syntax is analysed instead of skipped, `_1` blocks are checked, destructured block params are named as written, and `--ruby-syntax`/`-r` is ignored with a warning ([#279](https://github.com/grodowski/undercover/pull/279))
- **Breaking:** require SimpleCov `>= 1.0` and Ruby `>= 3.2`, restoring `ignored_files` under SimpleCov 1.x. Pin `undercover ~> 0.8.0` for SimpleCov 0.x / Ruby 3.0–3.1 ([#270](https://github.com/grodowski/undercover/pull/270))
- Updated RuboCop `1.84.2` to `1.92.1`

### Fixed
- Fix ERB view coverage: parse templates with output block helpers (`<%= form_with ... do %>`), warn about an unparseable template once and list it in `Report#erb_parse_failures`, recommend ERB globs that keep the defaults, and keep `--format json` output parseable ([#277](https://github.com/grodowski/undercover/pull/277))
- Find the coverage root of a monorepo app in sparse checkouts, by checking paths against HEAD when they are not on disk ([#275](https://github.com/grodowski/undercover/pull/275))
- Analyse large files in linear time. Matching changed lines to code blocks was quadratic in file size, so a PR touching big files could take minutes; a 6,000-line file now takes 0.2s instead of 27s ([#274](https://github.com/grodowski/undercover/pull/274))
- Respect SimpleCov's own filters and ignore changes outside the covered directory when the coverage report covers a subdirectory of the repository, such as an app in a monorepo. **Breaking:** `--include-files` and `--exclude-files` globs are now matched relative to the covered directory, so drop that directory from them — `apps/dash/**/*.rb` becomes `**/*.rb`; undercover warns rather than reporting success when globs skip every candidate file. Reports now also record the undercover version, and `--path` is deprecated and ignored because the project root comes from `--git-dir` ([#245](https://github.com/grodowski/undercover/pull/245))

# [0.8.5] - 2026-04-21
### Added
- `--format json` CLI option for machine-readable output ([#251](https://github.com/grodowski/undercover/pull/251))

### Fixed
- Add `benchmark` as a dependency, required for Ruby 4

# [0.8.4] - 2026-02-06
### Fixed
- Print branch coverage even on n/a lines (https://github.com/grodowski/undercover/pull/249) by [@kuahyeow](https://github.com/kuahyeow)

### Added
- Ruby 4 support in CI

# [0.8.3] - 2025-11-20
### Fixed
- Normalize slash prefix in FilterSet support to work with the 'rails' profile (https://github.com/grodowski/undercover/pull/244)

# [0.8.2] - 2025-11-15

### Fixed
- Fix NoMethodError in pretty_print for ignored multi-line branch results (https://github.com/grodowski/undercover/pull/243)

# [0.8.1] - 2025-09-27

### Fixed
- Fix missing require in the simplecov formatter causing potential load errors if SimpleCov wasn't required first
- Fix SimpleCov filters ([#239](https://github.com/grodowski/undercover/pull/239) by [@loadkpi](https://github.com/loadkpi))

# [0.8.0] - 2025-08-28

### Added
- Filter out files ignored by simplecov using `add_filter` ([#234](https://github.com/grodowski/undercover/pull/234))
- Add LF and LH parsing to LcovParser for simplecov-lcov 0.9 compatibility

### Fixed
- Fix an `Undercover::Result` edge case causing errors with ignored branches on uningnored lines

# [0.7.4] - 2025-07-13

### Fixed
- Fix `fnmatch` for `FilterSet` to support glob braces (sets) in `--include-files` and `--exclude-files`

# [0.7.3] - 2025-07-13

### Fixed
- Improve Options#parse with glob braces support, strip quotes properly from .undercover config files
- Fix Result#coverage_f to support ignored branches
- Fix error parsing JSON coverage with branch coverage disabled ([#231](https://github.com/grodowski/undercover/issues/231))
- Fixed NoMethodError and Errno::ENOENT that were occurring when coverage report doesn't exist ([#232](https://github.com/grodowski/undercover/issues/232))

# [0.7.2] - 2025-07-07

### Fixed
- Resolved errors when .lcov files doesn't exist using `--lcov` CLI flag and `guess_lcov_path`

# [0.7.0] - 2025-07-03

### Added
- New native SimpleCov formatter that generates coverage data directly without requiring LCOV conversion ([#223](https://github.com/grodowski/undercover/pull/223))
- `--simplecov -s` CLI option to specify coverage JSON file path as an alternative to LCOV and future default ([#223](https://github.com/grodowski/undercover/pull/223))
- Improved path handling for projects running in nested subdirectories or monorepo setups ([#223](https://github.com/grodowski/undercover/pull/223))

### Fixed
- `:nocov:` support to skip coverage analysis for specific code blocks works again after a regression in `0.6+` ([#223](https://github.com/grodowski/undercover/pull/223))

# [0.6.6] - 2025-07-01

- Bugfix in `max_warnings_limit` following ([#229](https://github.com/grodowski/undercover/pull/229))

# [0.6.5] - 2025-07-01

### Fixed
- Improved performance for large PRs with lazy diff enumeration ([#229](https://github.com/grodowski/undercover/pull/229))

# [0.6.4] - 2025-03-29

### Fixed
- Fix more false positives due to source file / coverage locator issues ([#222](https://github.com/grodowski/undercover/issues/222))

# [0.6.3] - 2024-12-23

### Fixed
- Fix false positives with empty blocks/methods on a single line ([#216](https://github.com/grodowski/undercover/issues/216)) by [@splattael](https://github.com/splattael).
- Updated list of default excluded directories (added `db/` and `config/`)

# [0.6.0] - 2024-12-12
### Added
- Add support for including and exluding files by glob patterns, supplied through CLI args and the configuration file (#146)

### Fixed
- Files that were changed but don't appear in the coverage report at all will now be reported as uncovered, as expected.
- Fixed an issue where top-level methods were not being considered [#135](https://github.com/grodowski/undercover/issues/135). This was caused by a bug in the tree traversal logic.
- Fixed a bug where `--compare` didn't work with grafted commits as there was no merge base available ([#175](https://github.com/grodowski/undercover/issues/175)). Now it's possible to pass a graft commit as `--compare` which enables `undercover` to work with shallow clones.

# [0.5.0] - 2024-01-09
### Changed
- Drop ruby 2.x support, require ruby 3.x in gemspec
- Dev dependency updates

# [0.4.7] - 2024-01-08
### Fixed
- [Update of one-line block is ignored](https://github.com/grodowski/undercover/pull/207) by [@lizhangyuh](https://github.com/lizhangyuh)

# [0.4.6] - 2023-04-21
### Added
- #total_coverage and #total_branch_coverage in the LcovParser

### Changed
- Drop support for ruby < 2.7
- Test coverage with both local `undercover` and Undercover GitHub App for demo purposes

# [0.4.5] - 2022-07-28
### Changed
- Update `rugged` dependency to `< 1.6`

# [0.4.4] - 2021-11-29
### Changed
- Dependency updates

# [0.4.3] - 2021-03-16
### Fixed
- Branch coverage without line coverage marked as uncovered - fix by @GCorbel

# [0.4.1] - 2021-03-11
### Fixed
- Fix zero-division edge case resulting in NaN from Result#coverage_f

# [0.4.0] - 2021-02-06
### Added
- [Minimal implementation of branch coverage in LCOV parser](https://github.com/grodowski/undercover/pull/112) by [@magneland](https://github.com/magneland)
- Branch coverage output support in Undercover::Formatter
### Changed
- Min Ruby requirement bumped to 2.5.0
- Dependency updates: Rubocop 1.0 and Rugged 1.1.0


## [0.3.4] - 2020-04-05
### Changed
- Updated parsing performance by scoping `all_results` to git diff
- Dependecy updates

## [0.3.3] - 2019-12-29
### Fixed
- `.gemspec` requires `imagen >= 0.1.8` to address compatibility issues

## [0.3.2] - 2019-05-08
### Fixed
- LCOV parser fix for incorrect file path handling by @RepoCorp

## [0.3.1] - 2019-03-19
### Changed
- Compatibility with `pronto > 0.9` and `rainbow > 2.1`

## [0.3.0] - 2019-01-05
### Added
- Support for `.undercover` config file by @cgeorgii

## [0.2.3] - 2018-12-26
### Fixed
- `--ruby-syntax` typo fix by @cgeorgii

### Changed
- `travis.yml` update by @Bajena

## [0.2.2] - 2018-12-16
### Fixed
- Change stale_coverage error into a warning

## [0.2.1] - 2018-09-26
### Fixed
- Bug in mapping changed lines to coverage results

## [0.2.0] - 2018-08-19
### Added
- This `CHANGELOG.md`
- Ruby syntax version customisable with `-r` or `--ruby-syntax`

### Fixed
- Relative and absolute project path support
- typo in stale coverage warning message by @ilyakorol

## [0.1.7] - 2018-08-03
### Changed
- Readme updates by @westonganger.

### Fixed
- Handled invalid UTF-8 encoding errors from `parser`

## [0.1.6] - 2018-07-10
### Fixed
- Updated `imagen` to `0.1.3` which avoids a broken release of `parser`

## [0.1.5] - 2018-06-25
### Changed
- Avoided conflicts between `rainbow` and `pronto` versions for use in upcoming `pronto-undercover` gem

## [0.1.4] - 2018-05-20
### Fixed
- Quick fix 🤷‍♂️

## [0.1.3] - 2018-05-20
### Added
- `imagen` version bump adding block syntax support

## [0.1.2] - 2018-05-18
### Fixed
- `--version` cli option fix

## [0.1.1] - 2018-05-17
### Fixed
- CLI exit codes on success error

## [0.1.0] - 2018-05-10
### Added
- First release of `undercover` 🎉

[Unreleased]: https://github.com/grodowski/undercover/compare/v0.10.0...HEAD
[0.10.0]: https://github.com/grodowski/undercover/compare/v0.9.0...v0.10.0
[0.9.0]: https://github.com/grodowski/undercover/compare/v0.8.5...v0.9.0
[0.8.5]: https://github.com/grodowski/undercover/compare/v0.8.4...v0.8.5
[0.8.4]: https://github.com/grodowski/undercover/compare/v0.8.3...v0.8.4
[0.8.3]: https://github.com/grodowski/undercover/compare/v0.8.2...v0.8.3
[0.8.2]: https://github.com/grodowski/undercover/compare/v0.8.1...v0.8.2
[0.8.1]: https://github.com/grodowski/undercover/compare/v0.8.0...v0.8.1
[0.8.0]: https://github.com/grodowski/undercover/compare/v0.7.4...v0.8.0
[0.7.4]: https://github.com/grodowski/undercover/compare/v0.7.3...v0.7.4
[0.7.3]: https://github.com/grodowski/undercover/compare/v0.7.2...v0.7.3
[0.7.2]: https://github.com/grodowski/undercover/compare/v0.7.1...v0.7.2
[0.7.1]: https://github.com/grodowski/undercover/compare/v0.7.0...v0.7.1
[0.7.0]: https://github.com/grodowski/undercover/compare/v0.6.6...v0.7.0
[0.6.6]: https://github.com/grodowski/undercover/compare/v0.6.5...0.6.6
[0.6.5]: https://github.com/grodowski/undercover/compare/v0.6.4...0.6.5
[0.6.4]: https://github.com/grodowski/undercover/compare/v0.6.3...v0.6.4
[0.6.3]: https://github.com/grodowski/undercover/compare/v0.6.0...v0.6.3
[0.6.0]: https://github.com/grodowski/undercover/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/grodowski/undercover/compare/v0.4.7...v0.5.0
[0.4.7]: https://github.com/grodowski/undercover/compare/v0.4.6...v0.4.7
[0.4.6]: https://github.com/grodowski/undercover/compare/v0.4.5...v0.4.6
[0.4.5]: https://github.com/grodowski/undercover/compare/v0.4.4...v0.4.5
[0.4.4]: https://github.com/grodowski/undercover/compare/v0.4.3...v0.4.4
[0.4.3]: https://github.com/grodowski/undercover/compare/v0.4.1...v0.4.3
[0.4.1]: https://github.com/grodowski/undercover/compare/v0.4.0...v0.4.1
[0.4.0]: https://github.com/grodowski/undercover/compare/v0.3.4...v0.4.0
[0.3.4]: https://github.com/grodowski/undercover/compare/v0.3.3...v0.3.4
[0.3.3]: https://github.com/grodowski/undercover/compare/v0.3.2...v0.3.3
[0.3.2]: https://github.com/grodowski/undercover/compare/v0.3.1...v0.3.2
[0.3.1]: https://github.com/grodowski/undercover/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/grodowski/undercover/compare/v0.2.3...v0.3.0
[0.2.3]: https://github.com/grodowski/undercover/compare/v0.2.2...v0.2.3
[0.2.2]: https://github.com/grodowski/undercover/compare/v0.2.1...v0.2.2
[0.2.1]: https://github.com/grodowski/undercover/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/grodowski/undercover/compare/v0.1.7...v0.2.0
[0.1.7]: https://github.com/grodowski/undercover/compare/v0.1.6...v0.1.7
[0.1.6]: https://github.com/grodowski/undercover/compare/v0.1.5...v0.1.6
[0.1.5]: https://github.com/grodowski/undercover/compare/v0.1.4...v0.1.5
[0.1.4]: https://github.com/grodowski/undercover/compare/v0.1.3...v0.1.4
[0.1.3]: https://github.com/grodowski/undercover/compare/v0.1.2...v0.1.3
[0.1.2]: https://github.com/grodowski/undercover/compare/v0.1.1...v0.1.2
[0.1.1]: https://github.com/grodowski/undercover/compare/v0.1.0...v0.1.1
