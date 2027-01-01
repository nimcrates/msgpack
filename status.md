# msgpack — port of the Rust `rmp` crate

> Compiler: Nimony 6.0.0 (commit `a02d1c5c4`, 2026-12-29). Usage and API: [README.md](README.md).

`rmp` (from the msgpack-rust monorepo) is the low-level MessagePack
encoding crate: marker bytes, big-endian bodies, and the spec's
"smallest format that fits" marker-choice rules. This port wraps those
exact rules around a `MsgpackValue` variant (the natural mirror of the
monorepo's `rmpv::Value`).

## What is ported
- `encodeMsgpack(v)` — rmp's `encode::{write_uint, write_sint, write_pfix,
  write_nfix, write_u8..u64, write_i8..i64, write_str_len, write_bin_len,
  write_array_len, write_map_len, write_ext_meta, write_f32, write_f64}`
  marker-selection rules, byte-for-byte (fixint/fixstr/fixarray/fixmap/
  fixext included).
- `decodeMsgpack(s, pos, v)` — the read side: full marker dispatch,
  big-endian bodies, sign-extension for `0xd0`-`0xd3`, fixext/ext8/16/32,
  nested arrays and maps, and truncated-input rejection at every length
  check.
- `$` — rmpv's `Value` Display (`nil`, `3.1415`, `"le string"`,
  `[108, 101]`, `{nil: nil}`, `[1, [100]]`).
- Vectors: rmp's `tests/func/encode/{int,string,bin}.rs`, rmpv's
  `tests/{value,encode_ref}.rs`, and the MessagePack spec's format table.

## Deviations from the Rust crate
- `rmp` itself is a streaming writer API (`write_*(&mut W, ...)`) with
  `Result` error handling for I/O; this port encodes into a `string` and
  decodes from one (bool returns instead of `Result`).
- `rmpv::Value` keeps `Integer` as PosInt/NegInt and `F32`/`F64` variants;
  `MsgpackValue` uses `MInt(i64)`/`MUint(u64)` variants and a folded
  `MFloat` (`fVal: float` + `single: bool` + the exact `f32Val`), which
  preserves all encoding distinctions.
- `==` additionally compares `MInt`/`MUint` numerically when they agree
  (rmpv's `Integer` PartialEq never sees a negative `PosInt`, so the
  cases agree in practice).
- Ext types are stored as `int8` (rmp: `i8`); lengths beyond u32 are not
  representable, like the crate.
- `0xc1` (the reserved never-used marker) is rejected on decode, matching
  the marker table's "never used" note.

## Tests
`tests/test_msgpack.nim` (142 assertions): byte-exact encoding vectors at
every marker boundary, display vectors, decode dispatch, roundtrips of
every type, 18 truncated/invalid-input rejections, and incremental
pos-based decode of concatenated values. Run with
`nimble test`.
