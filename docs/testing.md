# Testing

Run these commands from `adornment-core/`:

```sh
bundle install
bundle exec rspec
RUBYOPT=--yjit bundle exec rspec
```

The last command repeats the suite with Ruby's optional just-in-time compiler enabled.
The suite checks attachment, reflection, inheritance, immutability, and the guarantee
that annotations do not wrap method calls. README code blocks are not executed by this suite.

## Latest local check: 2026-12-26 (version 0.1.3)

`bundle exec rspec`: **272 examples, 0 failures** in each of these ten runs. The Docker runs use the
committed `Gemfile.lock`, frozen, as CI does.

| Ruby | YJIT | where |
|---|---|---|
| ruby 4.0.5 (2026-05-20 revision 64336ffd0e) +PRISM [arm64-darwin25] | off and on | local (macOS) |
| ruby 4.1.0 (2026-12-25 revision 149c31e378) +PRISM [aarch64-linux] | off and on | Docker, built from source |
| ruby 4.0.10 (2026-11-19 revision a704b7cd95) +PRISM [aarch64-linux] | off and on | Docker `ruby:4.0` |
| ruby 3.4.13 (2026-11-19 revision 48857d6f2e) +PRISM [aarch64-linux] | off and on | Docker `ruby:3.4` |
| ruby 3.3.14 (2026-11-19 revision f4c37f481b) [aarch64-linux] | off and on | Docker `ruby:3.3` |

4.1.0-preview2 (Docker `ruby:4.1-rc`) passes too. The lockfile names Bundler 4.0.20: 4.0.11, which it
named before, cannot install this gem on Ruby 4.1.

On CRuby 4.0.5 only:

- RuboCop (`BUNDLE_WITH=tooling`): no offenses.
- CI's installed-gem job: the built gem loads and works with no Bundler, `-I` or `RUBYLIB`.
- The gems built on core, with this tree in place of the released core: adornment-model 0.2.3
  (2866 examples) and adornment-api 0.1.5 (812 examples), YJIT off and on: 0 failures.

Negative control: on Ruby 4.1.0 these specs on the 0.1.2 `lib/` give 12 failures, all in `lint_spec.rb`.

Not run: the benchmarks, README code blocks.

## Local check: 2026-12-23 (version 0.1.2)

`bundle exec rspec`: **272 examples, 0 failures** in each of these six runs.

| Ruby | YJIT | where |
|---|---|---|
| ruby 4.0.5 (2026-05-20 revision 64336ffd0e) +PRISM [arm64-darwin25] | off and on | local (macOS) |
| ruby 3.4.13 (2026-11-19 revision 48857d6f2e) +PRISM [aarch64-linux] | off and on | Docker `ruby:3.4` |
| ruby 3.3.14 (2026-11-19 revision f4c37f481b) [aarch64-linux] | off and on | Docker `ruby:3.3` |

On CRuby 4.0.5 only:

- RuboCop (`BUNDLE_WITH=tooling`): 61 files, no offenses.
- `gem build --strict`, installed into an empty `GEM_HOME` and loaded with no Bundler, `-I` or
  `RUBYLIB`: every loaded file came from the installed gem; declaring, reflecting,
  `annotated_methods` and `verify_all!(lint: :error)` worked, and Prism was not loaded.
- Negative controls: the new specs ran against the 0.1.1 `lib/` in a scratch copy, and the
  specs of the ended-body check against this tree without the check. The examples that expect
  new behavior failed there; the ones that pin unchanged behavior passed on both.
- The gems built on core, with this tree in place of the released core: adornment-model 0.2.0
  (2212 examples) and adornment-api 0.1.0 (472 examples) as released, and their working trees
  of this date (2712 and 456 examples): 0 failures. Both released gems accept core 0.1.2
  (`~> 0.1`).
- Benchmarks against 0.1.1: see [benchmarks](benchmarks.md#012-against-011-2026-12-23).

Not run: the umbrella gem, the API's shop example, README code blocks.

## Local check: 2026-12-22 (version 0.1.1)

On CRuby 4.0.5, arm64-darwin25:

- `bundle exec rspec`: **233 examples, 0 failures**, with YJIT off and on.
- RuboCop (`BUNDLE_WITH=tooling`): no offenses.
- `gem build --strict`, installed into an empty `GEM_HOME` and loaded with no Bundler, `-I` or
  `RUBYLIB`: every loaded file came from the installed gem; declaring, reflecting and
  `verify_all!(lint: :error)` worked.
- Negative controls: each 0.1.1 fix was reverted in place, one at a time; its spec failed
  and the suite passed again once restored.
- Against this tree: adornment-api 474, its shop example 124 and adornment-model 1353 examples,
  0 failures. The umbrella was not run: it pins every part to its own version (0.1.0).
- Benchmarks against 0.1.0: see [benchmarks](benchmarks.md#011-against-010-2026-12-22).

Not run: Ruby 3.3 and 3.4 (no local images; CI runs them before publishing), README code
blocks.

## Local check: 2026-10-21

The repository-wide `bundle exec rake` run passed on CRuby 4.0.5, arm64-darwin25,
with YJIT off. This package passed **222 examples, 0 failures**. Across the repository,
the umbrella, core, DTO, and API suites passed 3, 222, 95, and 326 examples respectively.

This documentation check did not rerun YJIT, Rack 2, Docker, signature validation,
negative controls, installed-gem checks, or benchmarks. The dated records below describe
earlier checks and must not be read as new results for the current working tree.

A negative control deliberately breaks a mechanism in a scratch copy and checks that
the tests detect it. A snapshot compares generated output with a saved expected result.

## Earlier verification records

Recorded for the version 0.1.0 checkout on 2026-10-21; this is a test record, not a release announcement.

### Suite

`bundle exec rspec` runs 224 examples. The suite loads only this gem's `lib/`;
`consumer_spec.rb` and `platform_spec.rb` run child processes with `-I lib` only. README code
blocks are not run by the suite.

The behavioral requirements come from the legacy implementation's suite (222 examples, ported
file by file; the legacy code has since been deleted). The specs added since cover what core does
differently or newly:

- `types_spec.rb`, `type_construction_spec.rb`: named plain-class types, Ruby's own construction
  and argument errors, policy validation, inherited policy merging and its cache (frozen types
  included), bare inclusion, unsupported hosts, value equality, hash and pattern matching.
- `validation_spec.rb`: `validate(site)` on every definition that takes declarations, the
  complete proposed set, declaration locations, `DefinitionError` causes, nothing attached or left
  pending on failure.
- `extension_metadata_spec.rb`: an extension's own metadata objects held by a method annotation,
  the freezing rule on them, rejection in method contexts, no Prism at require.
- `pending_spec.rb`: the fiber-local pending table, cross-owner and `const_added` leftovers.
- `dispatch_fast_path_spec.rb`, `execution_contract_spec.rb`: no wrappers, no per-call
  allocations or Adornment calls, an allocation-free idle definition path.
- `lifecycle_spec.rb` (release of owners, unregister, reload), `state_snapshot_spec.rb` (one Hash
  per side at rest), `alias_spec.rb`, `module_function_spec.rb`, `definitions_extra_spec.rb`,
  `consumer_spec.rb` (an extension built on the public API only).

### Ruby versions actually run

| Ruby | YJIT | Where | Result |
|---|---|---|---|
| ruby 4.0.5 (2026-05-20 revision 64336ffd0e) +PRISM [arm64-darwin25] | off | local (macOS) | 224 examples, 0 failures |
| same | on (`RUBYOPT=--yjit`) | local | 224 examples, 0 failures |
| ruby 3.4.11 (2026-09-23 revision 592f1ffdb3) +PRISM [aarch64-linux] | off | Docker `ruby:3.4-slim` | 224 examples, 0 failures |
| ruby 3.4.11 +YJIT +PRISM [aarch64-linux] | on | Docker `ruby:3.4-slim` | 224 examples, 0 failures |
| ruby 3.3.12 (2026-07-16 revision 0581089df9) [aarch64-linux] | off | Docker `ruby:3.3-slim` | 224 examples, 0 failures |
| ruby 3.3.12 +YJIT [aarch64-linux] | on | Docker `ruby:3.3-slim` | 224 examples, 0 failures |

```bash
bundle exec rspec
RUBYOPT=--yjit bundle exec rspec
```

The gemspec declares `required_ruby_version >= 3.3`. Versions not in the table (3.3.0–3.3.11,
3.4.0–3.4.10, 4.0.0–4.0.4, x86_64, Linux outside Docker, Windows) were not run.

## CI

`.github/workflows/ci.yml` (repository root) runs the suite on Ruby 3.3, 3.4, 4.0 and 4.1, with YJIT on
3.4, 4.0 and 4.1. On 4.0 without YJIT it also runs RuboCop (`BUNDLE_WITH=tooling`) and checks the
installed gem: it builds and installs it, loads it with no Bundler, `-I` or `RUBYLIB`, checks that
every loaded file comes from the installation, and declares, reflects and verifies (lint included)
one annotation.
