## msgpack — a port of the Rust `rmp` crate (the msgpack-rust monorepo's
## low-level MessagePack format crate) to Nimony.
##
## `rmp` is a marker/bytes encoding library; this module mirrors its exact
## write rules (minimal marker choice) and read rules (marker dispatch,
## big-endian bodies, truncated-input rejection) around a `MsgpackValue`
## variant (the natural mirror of `rmpv::Value`):
##
## - `encodeMsgpack*(v: MsgpackValue): string` — rmp's `write_*` rules:
##   positive fixint 0x00-0x7f, negative fixint 0xe0-0xff, fixstr <= 31,
##   fixarray/fixmap, uint8/16/32/64, int8..64, f32/f64, str8/16/32,
##   bin8/16/32, array16/32, map16/32, fixext/ext8/16/32.
## - `decodeMsgpack*(s: string; pos: var int; v: var MsgpackValue): bool` —
##   decode one value at `pos`, advancing it; false on malformed/truncated
##   input.

# ---------------------------------------------------------------------------
# Value type
# ---------------------------------------------------------------------------

type
  MsgpackKind* {.pure.} = enum
    mkNil, mkBool, mkInt, mkUint, mkFloat, mkStr, mkBin, mkArray, mkMap, mkExt

  MsgPair* = object
    ## One map entry; maps preserve insertion order (like rmpv's Vec pairs).
    k*: MsgpackValue
    v*: MsgpackValue

  MsgpackValue* = object
    case kind*: MsgpackKind
    of mkNil:
      nil
    of mkBool:
      bVal*: bool
    of mkInt:
      iVal*: int64    ## negative-or-signed container
    of mkUint:
      uVal*: uint64   ## non-negative container
    of mkFloat:
      fVal*: float    ## the value (an f32 widened when `single` is true)
      f32Val*: float32 ## the exact single-precision value when `single`
      single*: bool   ## true when this came from / should encode as f32
    of mkStr:
      str*: string
    of mkBin:
      data*: string   ## raw bytes
    of mkArray:
      elems*: seq[MsgpackValue]
    of mkMap:
      pairs*: seq[MsgPair]
    of mkExt:
      extType*: int8
      extData*: string

# ---------------------------------------------------------------------------
# Constructors
# ---------------------------------------------------------------------------

proc msgpackNil*(): MsgpackValue = MsgpackValue(kind: mkNil)
proc msgpackBool*(b: bool): MsgpackValue =
  MsgpackValue(kind: mkBool, bVal: b)
proc msgpackInt*(i: int64): MsgpackValue =
  MsgpackValue(kind: mkInt, iVal: i)
proc msgpackUint*(u: uint64): MsgpackValue =
  MsgpackValue(kind: mkUint, uVal: u)
proc msgpackFloat*(f: float): MsgpackValue =
  ## A double-precision value (encodes as the 0xcb marker).
  MsgpackValue(kind: mkFloat, fVal: f, f32Val: 0'f32, single: false)
proc msgpackFloat32*(f: float32): MsgpackValue =
  ## A single-precision value (encodes as the 0xca marker).
  MsgpackValue(kind: mkFloat, fVal: float(f), f32Val: f, single: true)
proc msgpackStr*(s: string): MsgpackValue =
  MsgpackValue(kind: mkStr, str: s)
proc msgpackBin*(data: string): MsgpackValue =
  MsgpackValue(kind: mkBin, data: data)
proc msgpackArr*(e: seq[MsgpackValue]): MsgpackValue =
  MsgpackValue(kind: mkArray, elems: e)
proc msgpackMap*(pairs: seq[MsgPair]): MsgpackValue =
  MsgpackValue(kind: mkMap, pairs: pairs)
proc msgpackExt*(extType: int8; data: string): MsgpackValue =
  MsgpackValue(kind: mkExt, extType: extType, extData: data)

# ---------------------------------------------------------------------------
# Equality (rmpv's Value PartialEq; int/uint compare numerically)
# ---------------------------------------------------------------------------

proc `==`*(a, b: MsgpackValue): bool =
  if a.kind == b.kind:
    case a.kind
    of mkNil:
      result = true
    of mkBool:
      result = a.bVal == b.bVal
    of mkInt:
      result = a.iVal == b.iVal
    of mkUint:
      result = a.uVal == b.uVal
    of mkFloat:
      result = a.single == b.single and a.fVal == b.fVal
    of mkStr:
      result = a.str == b.str
    of mkBin:
      result = a.data == b.data
    of mkArray:
      result = a.elems.len == b.elems.len
      if result:
        for i in 0 ..< a.elems.len:
          if not (a.elems[i] == b.elems[i]):
            return false
    of mkMap:
      result = a.pairs.len == b.pairs.len
      if result:
        for i in 0 ..< a.pairs.len:
          if not (a.pairs[i].k == b.pairs[i].k) or
              not (a.pairs[i].v == b.pairs[i].v):
            return false
    of mkExt:
      result = a.extType == b.extType and a.extData == b.extData
  elif (a.kind == mkInt and b.kind == mkUint) or
      (a.kind == mkUint and b.kind == mkInt):
    # signed/unsigned containers compare numerically when they agree
    if a.kind == mkInt:
      result = a.iVal >= 0 and uint64(a.iVal) == b.uVal
    else:
      result = b.iVal >= 0 and a.uVal == uint64(b.iVal)
  else:
    result = false

# ---------------------------------------------------------------------------
# Encoding (port of rmp/src/encode/*.rs write rules)
# ---------------------------------------------------------------------------

proc putU8(outS: var string; b: int) =
  outS.add cast[char](cast[uint8](b))

proc putBE(outS: var string; u: uint64; n: int) =
  ## Write the low `n` bytes of `u`, big-endian.
  for k in 0 ..< n:
    putU8(outS, int((u shr uint64(8 * (n - 1 - k))) and 0xFF'u64))

proc encodeInto(v: MsgpackValue; outS: var string) =
  case v.kind
  of mkNil:
    putU8(outS, 0xC0) # write_nil
  of mkBool:
    if v.bVal:
      putU8(outS, 0xC3) # write_bool(true)
    else:
      putU8(outS, 0xC2)
  of mkUint:
    # write_uint: most compact unsigned representation
    if v.uVal < 128'u64: # write_uint8 -> write_pfix
      putU8(outS, int(v.uVal))
    elif v.uVal < 256'u64: # write_u8
      putU8(outS, 0xCC)
      putBE(outS, v.uVal, 1)
    elif v.uVal < 65536'u64: # write_u16
      putU8(outS, 0xCD)
      putBE(outS, v.uVal, 2)
    elif v.uVal < 4294967296'u64: # write_u32
      putU8(outS, 0xCE)
      putBE(outS, v.uVal, 4)
    else: # write_u64
      putU8(outS, 0xCF)
      putBE(outS, v.uVal, 8)
  of mkInt:
    # write_sint: most compact signed representation (always signed markers
    # on the negative side, unsigned on the positive side)
    let i = v.iVal
    if -32'i64 <= i and i < 0: # write_nfix
      putU8(outS, int(uint64(i) and 0xFF'u64))
    elif -128'i64 <= i and i < -32: # write_i8
      putU8(outS, 0xD0)
      putBE(outS, uint64(i), 1)
    elif -32768'i64 <= i and i < -128: # write_i16
      putU8(outS, 0xD1)
      putBE(outS, uint64(i), 2)
    elif -2147483648'i64 <= i and i < -32768: # write_i32
      putU8(outS, 0xD2)
      putBE(outS, uint64(i), 4)
    elif i < -2147483648'i64: # write_i64
      putU8(outS, 0xD3)
      putBE(outS, uint64(i), 8)
    elif 0 <= i and i < 128: # write_pfix
      putU8(outS, int(i))
    elif i < 256: # write_u8
      putU8(outS, 0xCC)
      putBE(outS, uint64(i), 1)
    elif i < 65536: # write_u16
      putU8(outS, 0xCD)
      putBE(outS, uint64(i), 2)
    elif i < 4294967296: # write_u32
      putU8(outS, 0xCE)
      putBE(outS, uint64(i), 4)
    else: # write_u64
      putU8(outS, 0xCF)
      putBE(outS, uint64(i), 8)
  of mkFloat:
    if v.single:
      putU8(outS, 0xCA) # write_f32
      putBE(outS, uint64(cast[uint32](v.f32Val)), 4)
    else:
      putU8(outS, 0xCB) # write_f64
      putBE(outS, cast[uint64](v.fVal), 8)
  of mkStr:
    # write_str / write_str_len: fixstr < 32, str8 < 256, str16, str32
    let n = v.str.len
    if n < 32:
      putU8(outS, 0xA0 or n)
    elif n < 256:
      putU8(outS, 0xD9)
      putBE(outS, uint64(n), 1)
    elif n < 65536:
      putU8(outS, 0xDA)
      putBE(outS, uint64(n), 2)
    else:
      putU8(outS, 0xDB)
      putBE(outS, uint64(n), 4)
    for i in 0 ..< n:
      outS.add v.str[i]
  of mkBin:
    # write_bin / write_bin_len: bin8 < 256 (no fixbin), bin16, bin32
    let n = v.data.len
    if n < 256:
      putU8(outS, 0xC4)
      putBE(outS, uint64(n), 1)
    elif n < 65536:
      putU8(outS, 0xC5)
      putBE(outS, uint64(n), 2)
    else:
      putU8(outS, 0xC6)
      putBE(outS, uint64(n), 4)
    for i in 0 ..< n:
      outS.add v.data[i]
  of mkArray:
    # write_array_len: fixarray < 16, array16, array32
    let n = v.elems.len
    if n < 16:
      putU8(outS, 0x90 or n)
    elif n < 65536:
      putU8(outS, 0xDC)
      putBE(outS, uint64(n), 2)
    else:
      putU8(outS, 0xDD)
      putBE(outS, uint64(n), 4)
    for i in 0 ..< n:
      encodeInto(v.elems[i], outS)
  of mkMap:
    # write_map_len: fixmap < 16, map16, map32
    let n = v.pairs.len
    if n < 16:
      putU8(outS, 0x80 or n)
    elif n < 65536:
      putU8(outS, 0xDE)
      putBE(outS, uint64(n), 2)
    else:
      putU8(outS, 0xDF)
      putBE(outS, uint64(n), 4)
    for i in 0 ..< n:
      encodeInto(v.pairs[i].k, outS)
      encodeInto(v.pairs[i].v, outS)
  of mkExt:
    # write_ext_meta: fixext 1/2/4/8/16, else ext8/16/32
    let n = v.extData.len
    let ty = int(v.extType) and 0xFF
    if n == 1:
      putU8(outS, 0xD4)
      putU8(outS, ty)
    elif n == 2:
      putU8(outS, 0xD5)
      putU8(outS, ty)
    elif n == 4:
      putU8(outS, 0xD6)
      putU8(outS, ty)
    elif n == 8:
      putU8(outS, 0xD7)
      putU8(outS, ty)
    elif n == 16:
      putU8(outS, 0xD8)
      putU8(outS, ty)
    elif n < 256:
      putU8(outS, 0xC7)
      putBE(outS, uint64(n), 1)
      putU8(outS, ty)
    elif n < 65536:
      putU8(outS, 0xC8)
      putBE(outS, uint64(n), 2)
      putU8(outS, ty)
    else:
      putU8(outS, 0xC9)
      putBE(outS, uint64(n), 4)
      putU8(outS, ty)
    for i in 0 ..< n:
      outS.add v.extData[i]

proc encodeMsgpack*(v: MsgpackValue): string =
  ## Encode with rmp's minimal-marker semantics (write_uint/write_sint/
  ## write_str_len/write_bin_len/write_array_len/write_map_len rules).
  result = ""
  encodeInto(v, result)

# ---------------------------------------------------------------------------
# Decoding (port of rmp's read side: marker dispatch, big-endian bodies)
# ---------------------------------------------------------------------------

proc readBE(s: string; pos: var int; n: int; u: var uint64): bool =
  ## Read `n` big-endian bytes into `u`; false when truncated.
  if pos + n > s.len:
    return false
  u = 0'u64
  for k in 0 ..< n:
    u = (u shl 8) or uint64(uint8(ord(s[pos + k])))
  pos += n
  result = true

proc signExtend(u: uint64; n: int): int64 =
  ## Interpret the low `n` bytes in `u` as a signed big-endian integer.
  result = int64(u)
  if n < 8:
    let signBit = 1'u64 shl uint64(8 * n - 1)
    if (u and signBit) != 0'u64:
      result = int64(u) - (1'i64 shl int64(8 * n))

proc readBytes(s: string; pos: var int; n: int; outS: var string): bool =
  if pos + n > s.len:
    return false
  for k in 0 ..< n:
    outS.add s[pos + k]
  pos += n
  result = true

proc decodeMsgpack*(s: string; pos: var int; v: var MsgpackValue): bool =
  ## Decode one value starting at `pos`, advancing it past the value.
  ## False when the input is malformed or truncated; `pos` is left where
  ## the value started.
  if pos >= s.len:
    return false
  let b = int(uint8(ord(s[pos])))
  pos += 1
  if b <= 0x7F: # positive fixint
    v = msgpackUint(uint64(b))
    return true
  if b >= 0xE0: # negative fixint
    v = msgpackInt(int64(b) - 256)
    return true
  var u = 0'u64
  case b
  of 0xC0:
    v = msgpackNil()
    return true
  of 0xC2:
    v = msgpackBool(false)
    return true
  of 0xC3:
    v = msgpackBool(true)
    return true
  of 0xC1:
    return false # reserved, never used
  of 0xCC:
    if not readBE(s, pos, 1, u):
      return false
    v = msgpackUint(u)
    return true
  of 0xCD:
    if not readBE(s, pos, 2, u):
      return false
    v = msgpackUint(u)
    return true
  of 0xCE:
    if not readBE(s, pos, 4, u):
      return false
    v = msgpackUint(u)
    return true
  of 0xCF:
    if not readBE(s, pos, 8, u):
      return false
    v = msgpackUint(u)
    return true
  of 0xD0:
    if not readBE(s, pos, 1, u):
      return false
    v = msgpackInt(signExtend(u, 1))
    return true
  of 0xD1:
    if not readBE(s, pos, 2, u):
      return false
    v = msgpackInt(signExtend(u, 2))
    return true
  of 0xD2:
    if not readBE(s, pos, 4, u):
      return false
    v = msgpackInt(signExtend(u, 4))
    return true
  of 0xD3:
    if not readBE(s, pos, 8, u):
      return false
    v = msgpackInt(signExtend(u, 8))
    return true
  of 0xCA:
    if not readBE(s, pos, 4, u):
      return false
    v = msgpackFloat32(cast[float32](cast[uint32](u)))
    return true
  of 0xCB:
    if not readBE(s, pos, 8, u):
      return false
    v = msgpackFloat(cast[float](u))
    return true
  else:
    discard
  if b >= 0xA0 and b <= 0xBF: # fixstr
    let n = b and 0x1F
    var str2 = ""
    if not readBytes(s, pos, n, str2):
      return false
    v = msgpackStr(str2)
    return true
  case b
  of 0xD9:
    if not readBE(s, pos, 1, u):
      return false
    var str2 = ""
    if not readBytes(s, pos, int(u), str2):
      return false
    v = msgpackStr(str2)
    return true
  of 0xDA:
    if not readBE(s, pos, 2, u):
      return false
    var str2 = ""
    if not readBytes(s, pos, int(u), str2):
      return false
    v = msgpackStr(str2)
    return true
  of 0xDB:
    if not readBE(s, pos, 4, u):
      return false
    var str2 = ""
    if not readBytes(s, pos, int(u), str2):
      return false
    v = msgpackStr(str2)
    return true
  of 0xC4:
    if not readBE(s, pos, 1, u):
      return false
    var data2 = ""
    if not readBytes(s, pos, int(u), data2):
      return false
    v = msgpackBin(data2)
    return true
  of 0xC5:
    if not readBE(s, pos, 2, u):
      return false
    var data2 = ""
    if not readBytes(s, pos, int(u), data2):
      return false
    v = msgpackBin(data2)
    return true
  of 0xC6:
    if not readBE(s, pos, 4, u):
      return false
    var data2 = ""
    if not readBytes(s, pos, int(u), data2):
      return false
    v = msgpackBin(data2)
    return true
  else:
    discard
  if b >= 0x90 and b <= 0x9F: # fixarray
    let n = b and 0x0F
    var elems: seq[MsgpackValue] = @[]
    for i in 0 ..< n:
      var e = msgpackNil()
      if not decodeMsgpack(s, pos, e):
        return false
      elems.add e
    v = msgpackArr(elems)
    return true
  case b
  of 0xDC:
    if not readBE(s, pos, 2, u):
      return false
    var elems: seq[MsgpackValue] = @[]
    for i in 0 ..< int(u):
      var e = msgpackNil()
      if not decodeMsgpack(s, pos, e):
        return false
      elems.add e
    v = msgpackArr(elems)
    return true
  of 0xDD:
    if not readBE(s, pos, 4, u):
      return false
    var elems: seq[MsgpackValue] = @[]
    for i in 0 ..< int(u):
      var e = msgpackNil()
      if not decodeMsgpack(s, pos, e):
        return false
      elems.add e
    v = msgpackArr(elems)
    return true
  else:
    discard
  if b >= 0x80 and b <= 0x8F: # fixmap
    let n = b and 0x0F
    var pairs: seq[MsgPair] = @[]
    for i in 0 ..< n:
      var key = msgpackNil()
      var val = msgpackNil()
      if not decodeMsgpack(s, pos, key):
        return false
      if not decodeMsgpack(s, pos, val):
        return false
      pairs.add MsgPair(k: key, v: val)
    v = msgpackMap(pairs)
    return true
  case b
  of 0xDE:
    if not readBE(s, pos, 2, u):
      return false
    var pairs: seq[MsgPair] = @[]
    for i in 0 ..< int(u):
      var key = msgpackNil()
      var val = msgpackNil()
      if not decodeMsgpack(s, pos, key):
        return false
      if not decodeMsgpack(s, pos, val):
        return false
      pairs.add MsgPair(k: key, v: val)
    v = msgpackMap(pairs)
    return true
  of 0xDF:
    if not readBE(s, pos, 4, u):
      return false
    var pairs: seq[MsgPair] = @[]
    for i in 0 ..< int(u):
      var key = msgpackNil()
      var val = msgpackNil()
      if not decodeMsgpack(s, pos, key):
        return false
      if not decodeMsgpack(s, pos, val):
        return false
      pairs.add MsgPair(k: key, v: val)
    v = msgpackMap(pairs)
    return true
  else:
    discard
  if b >= 0xD4 and b <= 0xD8: # fixext 1/2/4/8/16
    var size = 0
    case b
    of 0xD4:
      size = 1
    of 0xD5:
      size = 2
    of 0xD6:
      size = 4
    of 0xD7:
      size = 8
    else:
      size = 16
    if pos + 1 + size > s.len:
      return false
    var ty = int(uint8(ord(s[pos])))
    if ty > 127:
      ty = ty - 256
    pos += 1
    var data2 = ""
    if not readBytes(s, pos, size, data2):
      return false
    v = msgpackExt(int8(ty), data2)
    return true
  case b
  of 0xC7:
    if not readBE(s, pos, 1, u):
      return false
    if pos + 1 + int(u) > s.len:
      return false
    var ty = int(uint8(ord(s[pos])))
    if ty > 127:
      ty = ty - 256
    pos += 1
    var data2 = ""
    if not readBytes(s, pos, int(u), data2):
      return false
    v = msgpackExt(int8(ty), data2)
    return true
  of 0xC8:
    if not readBE(s, pos, 2, u):
      return false
    if pos + 1 + int(u) > s.len:
      return false
    var ty = int(uint8(ord(s[pos])))
    if ty > 127:
      ty = ty - 256
    pos += 1
    var data2 = ""
    if not readBytes(s, pos, int(u), data2):
      return false
    v = msgpackExt(int8(ty), data2)
    return true
  of 0xC9:
    if not readBE(s, pos, 4, u):
      return false
    if pos + 1 + int(u) > s.len:
      return false
    var ty = int(uint8(ord(s[pos])))
    if ty > 127:
      ty = ty - 256
    pos += 1
    var data2 = ""
    if not readBytes(s, pos, int(u), data2):
      return false
    v = msgpackExt(int8(ty), data2)
    return true
  else:
    result = false

proc decodeMsgpack*(s: string; v: var MsgpackValue): bool =
  ## Decode exactly one value from the whole buffer.
  var pos = 0
  if not decodeMsgpack(s, pos, v):
    return false
  result = pos == s.len

# ---------------------------------------------------------------------------
# Display (rmpv's Value Display: nil/true/42/3.1415/"str"/[bytes]/...)
# ---------------------------------------------------------------------------

proc escapeDisplay(s: string): string =
  result = "\""
  for i in 0 ..< s.len:
    let k = int(uint8(ord(s[i])))
    case s[i]
    of '"':
      result.add "\\\""
    of '\\':
      result.add "\\\\"
    of '\n':
      result.add "\\n"
    of '\r':
      result.add "\\r"
    of '\t':
      result.add "\\t"
    else:
      if k < 0x20:
        result.add "\\u{"
        result.add $k
        result.add '}'
      else:
        result.add s[i]
  result.add '"'

proc `$`*(v: MsgpackValue): string =
  case v.kind
  of mkNil:
    result = "nil"
  of mkBool:
    result = $v.bVal
  of mkInt:
    result = $v.iVal
  of mkUint:
    result = $v.uVal
  of mkFloat:
    if v.single:
      result = $v.f32Val
    else:
      result = $v.fVal
  of mkStr:
    result = escapeDisplay(v.str)
  of mkBin:
    result = "["
    for i in 0 ..< v.data.len:
      if i > 0:
        result.add ", "
      result.add $int(uint8(ord(v.data[i])))
    result.add ']'
  of mkArray:
    result = "["
    for i in 0 ..< v.elems.len:
      if i > 0:
        result.add ", "
      result.add $v.elems[i]
    result.add ']'
  of mkMap:
    result = "{"
    for i in 0 ..< v.pairs.len:
      if i > 0:
        result.add ", "
      result.add $v.pairs[i].k
      result.add ": "
      result.add $v.pairs[i].v
    result.add '}'
  of mkExt:
    result = "["
    result.add $v.extType
    result.add ", ["
    for i in 0 ..< v.extData.len:
      if i > 0:
        result.add ", "
      result.add $int(uint8(ord(v.extData[i])))
    result.add "]]"
