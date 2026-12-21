# Changelog

## 0.1.1 (2026-12-22)

### Fixed

- `use_annotations` (and so `include Adornment[...]` in a subclass, or a second time) no longer
  calls the owner's own `respond_to?` and `method` to find name collisions: an owner with a
  class-level `method` reader (an HTTP verb) raised `ArgumentError: wrong number of arguments`.
  It reads the singleton class's method table instead.
- Two types that would get the same declaration method (`Adornment[Api::Get, Rpc::Get]`, an
  alias naming a type's own name, or a second `include Adornment[Rpc::Get]` in a class that
  already declares `Api::Get`) are an `ArgumentError`; one of them was dropped silently. A
  subclass may still give a name another type, and a type reloaded under the same constant name
  (Zeitwerk, a reopened class) still replaces the old one. The collision hint now reads
  `use_annotations OtherName: Type`.
- `adorn` checks every argument before declaring any: `adorn Traced.new, Tag` (a type by
  mistake) raised but left `Traced` pending for the next method.
- `annotations_for` and `own_annotations_for` reject a `type` that is not nil, a class or a
  module, `false` included (`ArgumentError`, as `annotation` and `annotated_with` do), whether or
  not the method has annotations; before, it was `[]` or a `TypeError` depending on the data.
- `verify_all!` lints the subclasses of registered classes too: a subclass that inherits
  activation registers only when it first declares, so one whose only "declaration" was the
  bare-constant mistake was never linted. It also runs the lint before taking the pending
  declarations, so a lint that raises (Prism missing) no longer discards them.
- `immutable_copy` keeps `compare_by_identity` on a copied Set, as it does on a Hash: two
  distinct equal elements were merged into one.
- Documentation: `Adornment.activated?` is about the owner or a superclass (including an
  activated module gives reflection, not activation); reading one method's annotations never
  locks, but the whole-side reads and the registry do (not usable in a trap handler); a copied
  Hash loses its `default` and `default_proc`.

### Performance

- Activating a class (`include Adornment[...]`) under YJIT takes about 9 µs instead of 58 µs
  (CRuby 4.0.5, arm64), from the collision lookup above. Other cases and retained memory are
  unchanged; see [benchmarks](docs/benchmarks.md).

## 0.1.0 (2026-10-20)

First release of `adornment-core`, the annotation engine behind Adornment.

- **Annotation types** are named plain classes that include `Adornment::Annotation[...]`, with
  the policies `repeatable:` (default `false`) and `targets:` (default
  `[:instance, :singleton]`). Fields are instance variables set by an ordinary `initialize`, so
  Ruby's own rules decide positional, keyword, required and default arguments. `new` deep-freezes
  copies of Array, Hash, Set and String fields and freezes the instance. Instances compare, hash,
  convert (`to_h`), inspect and pattern-match by class and fields.
- **Declarations** above `def`: `include Adornment[Traced, Cache: Cached]` defines declaration
  methods (`Traced(...)`) on the owner, `adorn instance` declares without them, and
  `extend Adornment::Core::Target` + `use_annotations` is the explicit form. Pending
  declarations attach to the owner's next method definition from the same fiber: `def`,
  `define_method`, `def self.x`, `attr_*` (first name), aliases, `module_function` copies and
  visibility changes of inherited methods.
- **Attachment-time validation**: `Annotation#validate(site)` with `Adornment::Core::Site`; a
  failure raises `Adornment::DefinitionError` (the validator's error as `cause`) and attaches
  nothing.
- **Reflection** along Ruby's method resolution, strict as in Java: `annotations_for`,
  `annotation`, `find_annotation` (walks overridden methods), `annotated_with`,
  `own_annotations_for`, `own_annotated_methods`, `declarations_for`, `pending_adornments`.
  Includers, prependers and extenders of activated modules get the read-only API.
- **Discovery and verification**: `Adornment.annotated_with`, `registered_owners` (weak registry),
  `unregister`, `verify_all!`, `Owner.verify_adornments!`. Leftover declarations raise
  `Adornment::LeftoverAnnotations` on a declaration for another owner, on a constant added to the
  owner, or at verification. Nothing is traced.
- **Lint** for bare annotation constants (`Traced` instead of `Traced()`), parsed with Prism and
  loaded only on first use.
- `Adornment.immutable_copy` and `Type.short_name` for extension gems.
- Never wraps or replaces methods: a call to an annotated method runs no Adornment code and
  allocates nothing extra. Pure Ruby, no runtime dependencies, CRuby >= 3.3.
