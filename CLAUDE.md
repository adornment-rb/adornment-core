# adornment-core

The annotation engine under adornment-model and adornment-api: `Traced(span: "x")` above a `def` attaches a frozen
value to that method, and reflection reads it back. No runtime dependencies, CRuby 3.3+.

Read [docs/architecture.md](docs/architecture.md) before changing attachment, pending declarations or reflection.
[CONTRIBUTING.md](CONTRIBUTING.md) has the pull request rules.

## Commands

```sh
bundle exec rspec                                   # about a second
RUBYOPT=--yjit bundle exec rspec
BUNDLE_WITH=tooling bundle install                  # once
BUNDLE_WITH=tooling bundle exec rubocop             # fix by hand, never -a
ruby examples/events/app.rb                         # an extension built on the public API only
```

## Where things are

| Change | File |
|---|---|
| a public `Adornment.*` method | `lib/adornment/core.rb` |
| annotation types, policies (`repeatable:`, `targets:`), value behaviour | `core/annotation.rb` |
| activation, `adorn`, `use_annotations` | `core/base.rb` |
| reading (`annotations_for`, `annotated_methods`, ...) | `core/reflection.rb`, over `core/private/query.rb` |
| writing: attach, validate, targets | `core/private/attachment.rb` |
| declarations waiting for a method, leftovers, suspended and ended bodies | `core/private/pending.rb` |
| the hooks Ruby calls | `core/hooks.rb` |
| the bare-constant lint | `core/diagnostics/lint.rb` |

## What must stay true

- A call to an annotated method runs no Adornment code: no wrappers, no replaced methods
  (`spec/core/execution_contract_spec.rb`). The hooks sit on an activated owner's singleton class only and always
  call `super`.
- A definition with nothing pending allocates nothing (`spec/core/dispatch_fast_path_spec.rb`).
- Annotations are deep-frozen values. The caller's objects are copied, never frozen.
- Nothing attaches when a validator raises, and nothing stays pending.
- No process-wide cache of reflection results: ancestry, `undef` and reloads would make it wrong.
- Prism is loaded by the lint only, never by `require "adornment/core"`.
- An error names the class, the method and the line of the declaration.

## Traps

- Functions on hot paths are defined with `extend self` or `def self.x`, not inside `class << self`: YJIT does not
  inline constants read there.
- "The body has ended" is not something Ruby reports. `Pending.suspended?` and `Pending.ended?` infer it from the
  stack, and each has cases it cannot see. The architecture guide lists them: read it before you simplify.
- No lock is held while user code runs (validators, `inspect`).
- The public API is the README's "Public API" list. Everything else under `Adornment::Core` is internal, but model and
  api are built on this gem: run both suites on a changed core.
- Benchmarks compare with `benchmarks/baseline/`. `RECORD=1` rewrites that baseline: only when asked.
