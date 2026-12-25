# Changelog

## 0.1.3 (2026-12-26)

### Fixed

- Ruby 4.1: `Adornment.lint`, and `verify_all!` with it, raised `LoadError` under Bundler when a file
  had to be parsed, because Prism is no longer a default gem there. The lint now uses the copy built
  into Ruby (`Ruby::Prism`) where there is one, and the gem on older Rubies.

## 0.1.2 (2026-12-23)

### Added

- `Owner.annotated_methods(singleton: false)`: every annotated method with all its annotations,
  `{name => [annotations]}`, inherited methods included, read as `annotations_for` reads them.
  A reader that asked `annotated_with` once per type can make one pass: for 500 owners and 9
  types, about 4 ms instead of 22 ms.

### Changed

- A declaration written in a class or module body no longer attaches to a method that is
  defined from another file after that body has ended: a body that raised before its `def`
  and is reopened elsewhere, or a leftover followed by `Owner.define_method` from outside.
  The definition raises `LeftoverAnnotations`, naming the method and where the declaration
  was written, and attaches nothing. Before, the declaration attached silently to that
  unrelated method. A later definition in the same file is still not told apart. One annotated
  method costs about 0.15 µs more for the check (0.65 µs when a macro of another file defines
  the method).

### Fixed

- Two annotations above one method no longer fail when the second one's argument loads a file:
  an autoloaded model class with declarations of its own (`Get "/items"` then `Output ItemOut`),
  or an autoloaded constant nested in the owner. Both raised `LeftoverAnnotations` for the first
  annotation. A body that is waiting for a file to load keeps its pending declarations; a body
  that has ended, a constant the body adds itself and an owner declared inline are reported as
  before.
- A `dup` or `clone` of an owner has its own annotations: a declaration on the copy rewrote the
  original's, and the copy was never registered. The same holds for a subclass whose base class
  copies every class-level instance variable to it.
- `adorn` applies the freezing rule to an instance that did not come from `Type.new` (`dup`,
  `allocate`, `Marshal.load`), and declaration methods apply it for a type that defines its own
  `new`: such an annotation stayed mutable after it was attached.
- `extend Adornment::Core::Target` on something that is not a class or module raises before the
  object is extended; it raised afterwards and left the object with `adorn` and
  `use_annotations`.

### Performance

- The lint reads each file and parses it only when a declaration name starts and ends a
  statement there, and loads Prism only then. 200 clean files (36,600 lines): about 6 ms instead
  of 100 ms, and no `require "prism"` (17 ms).
- The includers of one `Adornment[...]` share its declaration methods: keep the module in a
  constant and include it everywhere. With 12 types an activation takes about 7.6 µs and 31
  objects instead of 18 µs and 169.
- `Owner.annotated_with(type)` resolves only the methods that some entry annotates with the
  type, and `Adornment.annotated_with` allocates nothing for the others.
- A definition on an activated owner with nothing pending reads the fiber-local table in the
  hook itself, and a fiber that never declares gets no table.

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
