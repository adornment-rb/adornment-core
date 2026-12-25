# Contributing to adornment-core

Thank you for helping. Bug reports, documentation fixes and code are all welcome.

adornment-core is the annotation engine under
[adornment-model](https://github.com/adornment-rb/adornment-model) and
[adornment-api](https://github.com/adornment-rb/adornment-api). A problem you see while building
an API most likely belongs in adornment-api; open it there if you are unsure.

## Before you start

- **Bugs:** open an issue with the smallest class that shows the problem, what you expected, and
  what happened (the error text, or the result of `annotations_for`). Include your Ruby version
  and whether YJIT was on.
- **Ideas and bigger changes:** open an issue first and describe the use case. Core is small on
  purpose and every gem above it depends on its behavior, so new public API is discussed before
  it is written.

## Setup

Ruby 3.3 or newer (CRuby). Core has no runtime dependencies.

```sh
git clone https://github.com/adornment-rb/adornment-core.git
cd adornment-core
bundle install
bundle exec rspec
```

## Checks a pull request must pass

CI runs the suite on Ruby 3.3, 3.4 and 4.0 (with YJIT on 3.4 and 4.0 too), RuboCop, and a check
of the built gem once installed. Run these before you push:

```sh
bundle exec rspec
RUBYOPT=--yjit bundle exec rspec
BUNDLE_WITH=tooling bundle install
BUNDLE_WITH=tooling bundle exec rubocop    # fix offenses by hand, without -a
```

[docs/testing.md](docs/testing.md) explains what the suite covers.

## How the code is meant to work

[docs/architecture.md](docs/architecture.md) is the map. A few rules hold everywhere:

- **Core never changes how a method runs**: no wrappers, no method replacement, nothing prepended
  to the owner. A call to an annotated method runs no Adornment code.
- **Hooks run while a class is defined, never when a method is called.** `method_added`,
  `singleton_method_added` and `const_added` are prepended to the singleton class of an activated
  owner, nowhere else, and always call `super`.
- **Annotations are frozen values.** Reflection returns them; nothing mutates them afterwards.
- **No runtime dependencies.** Prism is loaded only for the lint, and declarations never read
  source files.
- **Mistakes are reported where they are declared**, with the class and method in the message.
- HTTP, validation and persistence belong to the gems built on core, not to core.

## Pull requests

- One topic per pull request, with a spec that fails without the change.
- Describe the change in `CHANGELOG.md` under an "Unreleased" heading when users will notice it.
- Keep comments and docs about this project's own behavior.

By contributing you agree that your work is released under the [MIT License](LICENSE).
