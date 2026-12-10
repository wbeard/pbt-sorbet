# Changelog

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Pre-1.0, a breaking change is a minor bump.

## [0.1.1] - Unreleased

### Changed

- Renamed from `sorbet-flurry` (module `Flurry`) to `pbt-sorbet` (module `PbtSorbet`) before the first release; env vars `FLURRY_*` are now `PBT_SORBET_*`.

### Fixed

- `PbtSorbet.from` no longer hangs on a class with an optional (defaulted) `initialize` param of its own type, or on `T::Hash[Self, V]`: past `max_depth` optional init params are omitted and a hash with a recursing key type is empty.
- Abstract classes and classes with no `initialize` sig are treated as unbuildable by the termination analysis.

### Added

- The `release` workflow run from a branch other than `main` publishes a prerelease `<VERSION>.beta.<run number>` and a GitHub prerelease; from `main` it releases as before. Publishing now uses `gem build`/`gem push` with OIDC, and `verify` checks the exact installed version.
- `PbtSorbet::Testing.recursive_class`; `recursive_struct` also generates `T::Hash[Self, Integer]` fields.

## [0.1.0] - 2026-12-09

First release (0.1.0): compile Sorbet types into pbt arbitraries.

### Added

- `PbtSorbet.from(type, types:)`: arbitrary for any supported Sorbet type (primitives, nilable, unions, arrays, hashes, tuples, shapes, enums, T::Struct, recursive structs), with scoped per-call overrides.
- `PbtSorbet.args(method, **overrides)`: arbitrary for a signed method's arguments, with per-parameter overrides.
- `PbtSorbet.valid_return?(meth, value)`: check a return value against the method's sig.
- `PbtSorbet.register(type, &blk)`: custom arbitrary for a type.
- `PbtSorbet.json(max_depth:, root:)`: arbitrary for JSON documents.
- `PbtSorbet.configure` / `PbtSorbet::Config` (`string_max`, `array_max`, `max_depth`) and `PbtSorbet.reset!`.
- `PbtSorbet::UnsupportedTypeError` and `PbtSorbet::UntypedError` with the failing type path and a fix hint.
- Opt-in `pbt-sorbet/testing` helpers (`PbtSorbet::Testing`).
