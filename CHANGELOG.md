# Changelog

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Pre-1.0, a breaking change is a minor bump.

## [Unreleased]

### Fixed

- `Flurry.from` no longer hangs on a class with an optional (defaulted) `initialize` param of its own type, or on `T::Hash[Self, V]`: past `max_depth` optional init params are omitted and a hash with a recursing key type is empty.
- Abstract classes and classes with no `initialize` sig are treated as unbuildable by the termination analysis.

### Added

- `Flurry::Testing.recursive_class`; `recursive_struct` also generates `T::Hash[Self, Integer]` fields.

## [0.1.0] - 2026-12-09

First release (0.1.0): compile Sorbet types into pbt arbitraries.

### Added

- `Flurry.from(type, types:)`: arbitrary for any supported Sorbet type (primitives, nilable, unions, arrays, hashes, tuples, shapes, enums, T::Struct, recursive structs), with scoped per-call overrides.
- `Flurry.args(method, **overrides)`: arbitrary for a signed method's arguments, with per-parameter overrides.
- `Flurry.valid_return?(meth, value)`: check a return value against the method's sig.
- `Flurry.register(type, &blk)`: custom arbitrary for a type.
- `Flurry.json(max_depth:, root:)`: arbitrary for JSON documents.
- `Flurry.configure` / `Flurry::Config` (`string_max`, `array_max`, `max_depth`) and `Flurry.reset!`.
- `Flurry::UnsupportedTypeError` and `Flurry::UntypedError` with the failing type path and a fix hint.
- Opt-in `sorbet-flurry/testing` helpers (`Flurry::Testing`).
