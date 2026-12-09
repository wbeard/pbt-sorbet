# Changelog

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Pre-1.0, a breaking change is a minor bump.

## [Unreleased]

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
