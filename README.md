# msgpack — MessagePack for Nimony

![CI](https://github.com/NimCrates/msgpack/actions/workflows/ci.yml/badge.svg)

A **Nimony** port of the Rust [`rmp`](https://crates.io/crates/rmp) crate. Built for **Nimony 6.0.0**
(commit `a02d1c5c4`, 2026-12-29). See [status.md](status.md) for what is ported and how it differs.

## Installation

```sh
nimble install https://github.com/NimCrates/msgpack
# or, inside an Atlas workspace
atlas use https://github.com/NimCrates/msgpack
```

Then add the package to Nimony's search path: `nimony c -p:"$(nimble path msgpack)" app.nim`
(repeat `-p:` for each dependency).

## Dependencies

None.

## Development

```sh
nimble typecheck   # nimony check
nimble test        # test suite
nimble doctest     # run the examples below
nimble docs        # HTML docs in docs/
```

A port of the Rust `rmp` crate (the msgpack-rust monorepo's low-level format
crate): `encodeMsgpack` applies rmp's exact minimal-marker write rules
(`write_uint`/`write_sint`/`write_str_len`/`write_bin_len`/`write_array_len`/
`write_map_len`/`write_ext_meta`), and `decodeMsgpack` is its read side
(marker dispatch, big-endian bodies, truncated-input rejection).

## Import

Each example imports what it needs — typically `import std/[syncio, assertions]`
plus `import msgpack`. Every ```nim block in this file is a complete, runnable
program; `nimble doctest` compiles and runs them all.

## API

| Symbol | Kind | Description |
|---|---|---|
| `MsgpackValue` | object | Variant: MNil/MBool/MInt(i64)/MUint(u64)/MFloat(f64 or f32+flag)/MStr/MBin/MArray/MMap/MExt |
| `MsgPair` | object | One ordered map entry (`k`/`v`) |
| `encodeMsgpack*(v: MsgpackValue): string` | proc | Encode with rmp's minimal-marker semantics |
| `decodeMsgpack*(s: string; pos: var int; v: var MsgpackValue): bool` | proc | Decode one value at `pos`, advancing it; false on bad input |
| `decodeMsgpack*(s: string; v: var MsgpackValue): bool` | proc | Decode exactly one value from the whole buffer |
| `$*(v: MsgpackValue): string` | proc | rmpv's Value Display: `nil`, `42`, `"s"`, `[1, 2]`, `{a: 1}` |
| `==*(a, b: MsgpackValue): bool` | proc | Deep equality; int/uint compare numerically, f32≠f64 |
| `msgpackNil/Bool/Int/Uint/Float/Float32/Str/Bin/Arr/Map/Ext` | func | Constructors |

## Example 1 — byte-exact encoding

```nim
import std/[syncio, assertions]
import msgpack

# marker boundaries exactly as rmp's write_uint / write_sint choose them
assert encodeMsgpack(msgpackUint(0)) == "\x00"        # positive fixint
assert encodeMsgpack(msgpackUint(127)) == "\x7f"
assert encodeMsgpack(msgpackUint(128)) == "\xcc\x80" # write_u8
assert encodeMsgpack(msgpackInt(-1)) == "\xff"        # negative fixint
assert encodeMsgpack(msgpackInt(-33)) == "\xd0\xdf"   # write_i8
assert encodeMsgpack(msgpackStr("")) == "\xa0"        # fixstr
assert encodeMsgpack(msgpackStr("hello")) == "\xa5hello"
assert encodeMsgpack(msgpackArr(@[msgpackUint(1),
    msgpackUint(2), msgpackUint(3)])) == "\x93\x01\x02\x03"
assert encodeMsgpack(msgpackMap(@[MsgPair(k: msgpackStr("a"),
    v: msgpackUint(1))])) == "\x81\xa1\x61\x01"
assert encodeMsgpack(msgpackFloat(1.0)) ==
    "\xcb\x3f\xf0\x00\x00\x00\x00\x00\x00"
assert encodeMsgpack(msgpackExt(16'i8, "\x01\x02\x03")) ==
    "\xc7\x03\x10\x01\x02\x03"
echo "encoding example OK"
```

## Example 2 — decoding and roundtrips

```nim
import std/[syncio, assertions]
import msgpack

var v = msgpackNil()
assert decodeMsgpack("\x81\xa1\x61\x01", v) # {a: 1}
assert v == msgpackMap(@[MsgPair(k: msgpackStr("a"), v: msgpackUint(1))])

# truncated input is rejected
assert not decodeMsgpack("\xa5hel", v)
assert not decodeMsgpack("\x93\x01\x02", v)

# roundtrip: encode -> decode -> ==
let doc = msgpackMap(@[
    MsgPair(k: msgpackStr("port"), v: msgpackUint(8000)),
    MsgPair(k: msgpackStr("on"), v: msgpackBool(true)),
    MsgPair(k: msgpackStr("ratio"), v: msgpackFloat(0.5))])
let blob = encodeMsgpack(doc)
var back = msgpackNil()
assert decodeMsgpack(blob, back)
assert back == doc
echo $back
```

## Example 3 — pos-based decode of a stream of values

```nim
import std/[syncio, assertions]
import msgpack

let stream = encodeMsgpack(msgpackUint(1)) & encodeMsgpack(msgpackStr("hi")) &
    encodeMsgpack(msgpackFloat(3.5))
var pos = 0
var v = msgpackNil()
var seen: seq[string] = @[]
while pos < stream.len:
  assert decodeMsgpack(stream, pos, v), "bad value at " & $pos
  seen.add $v
assert seen == @["1", "\"hi\"", "3.5"]
echo "stream example OK"
```

## Notes

- Integers keep their signed/unsigned container: fixints/`0xcc`-`0xcf`
  decode as `MUint`, `0xd0`-`0xd3` as `MInt` (mirroring rmpv's
  PosInt/NegInt); `==` compares them numerically.
- `MFloat` folds f32/f64 to a `float` plus a `single` flag; re-encoding a
  `single` value emits the `0xca` marker with the exact original bits.
- `pos` after a failed decode is left mid-value (after the marker).
- See [status.md](status.md) for the deviation list.

## Credits and license

Ported from [`rmp`](https://crates.io/crates/rmp); credit for the design belongs to its authors. The Nim port is by Ghazali.
License: `MIT`. See [LICENSE](LICENSE).
