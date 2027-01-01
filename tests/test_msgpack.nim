## Tests for the msgpack port, derived from rmp's tests/func/encode/*,
## rmpv's tests/{value.rs, encode_ref.rs}, and the MessagePack spec's
## format table.
import std/[syncio, assertions]
import msgpack

proc enc(v: MsgpackValue): string = encodeMsgpack(v)

proc rep(s: string; n: int): string =
  result = ""
  for i in 0 ..< n:
    result.add s

proc hexOf(s: string): string =
  result = ""
  for i in 0 ..< s.len:
    let k = int(uint8(ord(s[i])))
    let a = k shr 4
    let b = k and 0xF
    if a < 10:
      result.add chr(ord('0') + a)
    else:
      result.add chr(ord('a') + a - 10)
    if b < 10:
      result.add chr(ord('0') + b)
    else:
      result.add chr(ord('a') + b - 10)

proc dec1(s: string): MsgpackValue =
  ## decode exactly one value from the whole buffer
  var v = msgpackNil()
  assert decodeMsgpack(s, v), hexOf(s)
  result = v

proc main =
  # ======================= scalars: byte-exact encoding ==================
  assert enc(msgpackNil()) == "\xc0"
  assert enc(msgpackBool(true)) == "\xc3"
  assert enc(msgpackBool(false)) == "\xc2"

  # write_uint / write_pfix boundaries
  assert enc(msgpackUint(0)) == "\x00"
  assert enc(msgpackUint(42)) == "\x2a"
  assert enc(msgpackUint(127)) == "\x7f"
  assert enc(msgpackUint(128)) == "\xcc\x80" # write_u8
  assert enc(msgpackUint(255)) == "\xcc\xff"
  assert enc(msgpackUint(256)) == "\xcd\x01\x00" # write_u16
  assert enc(msgpackUint(65535)) == "\xcd\xff\xff"
  assert enc(msgpackUint(65536)) == "\xce\x00\x01\x00\x00" # write_u32
  assert enc(msgpackUint(4294967295'u64)) == "\xce\xff\xff\xff\xff"
  assert enc(msgpackUint(4294967296'u64)) == "\xcf\x00\x00\x00\x01\x00\x00" &
      "\x00\x00" # write_u64
  assert enc(msgpackUint(18446744073709551615'u64)) ==
      "\xcf\xff\xff\xff\xff\xff\xff\xff\xff"

  # write_sint boundaries (rmp/tests/func/encode/int.rs)
  assert enc(msgpackInt(0)) == "\x00"
  assert enc(msgpackInt(-1)) == "\xff"
  assert enc(msgpackInt(-32)) == "\xe0" # write_nfix
  assert enc(msgpackInt(-33)) == "\xd0\xdf" # write_i8
  assert enc(msgpackInt(-128)) == "\xd0\x80"
  assert enc(msgpackInt(-129)) == "\xd1\xff\x7f" # write_i16
  assert enc(msgpackInt(-32768)) == "\xd1\x80\x00"
  assert enc(msgpackInt(-32769)) == "\xd2\xff\xff\x7f\xff" # write_i32
  assert enc(msgpackInt(-2147483648)) == "\xd2\x80\x00\x00\x00"
  assert enc(msgpackInt(-2147483649)) == "\xd3\xff\xff\xff\xff\x7f\xff\xff" &
      "\xff" # write_i64
  assert enc(msgpackInt(-9223372036854775808'i64)) ==
      "\xd3\x80\x00\x00\x00\x00\x00\x00\x00"
  # positive side: write_sint uses the unsigned markers
  assert enc(msgpackInt(127)) == "\x7f"
  assert enc(msgpackInt(128)) == "\xcc\x80"
  assert enc(msgpackInt(32767)) == "\xcd\x7f\xff"
  assert enc(msgpackInt(2147483647)) == "\xce\x7f\xff\xff\xff"
  assert enc(msgpackInt(9223372036854775807'i64)) ==
      "\xcf\x7f\xff\xff\xff\xff\xff\xff\xff"

  # floats (write_f32/write_f64; big-endian bit patterns)
  assert enc(msgpackFloat(1.0)) == "\xcb\x3f\xf0\x00\x00\x00\x00\x00\x00"
  assert enc(msgpackFloat(3.4028234e38)) == "\xcb\x47\xef\xff\xff\xd5\x86" &
      "\xb8\x34" # f64 widening of 3.4028234e38
  assert enc(msgpackFloat32(float32(3.4028234e38))) == "\xca\x7f\x7f\xff\xff"
  assert enc(msgpackFloat(Inf)) == "\xcb\x7f\xf0\x00\x00\x00\x00\x00\x00"

  # strings (write_str_len: fixstr/str8/str16/str32)
  assert enc(msgpackStr("")) == "\xa0"
  assert enc(msgpackStr("hello")) == "\xa5hello"
  assert enc(msgpackStr("le message")) == "\xaale message"
  var s31 = ""
  for i in 0 ..< 31:
    s31.add chr(ord('a') + i mod 26)
  assert enc(msgpackStr(s31)) == "\xbf" & s31
  var s32 = s31 & "a"
  assert enc(msgpackStr(s32)) == "\xd9\x20" & s32
  var s255 = ""
  for i in 0 ..< 255:
    s255.add 'x'
  assert enc(msgpackStr(s255)) == "\xd9\xff" & s255
  var s256 = ""
  for i in 0 ..< 256:
    s256.add 'x'
  assert enc(msgpackStr(s256)) == "\xda\x01\x00" & s256

  # binaries (write_bin_len: bin8/bin16/bin32 — there is no fixbin)
  assert enc(msgpackBin("")) == "\xc4\x00"
  assert enc(msgpackBin("le message")) == "\xc4\x0ale message"
  var b255 = ""
  for i in 0 ..< 255:
    b255.add 'x'
  assert enc(msgpackBin(b255)) == "\xc4\xff" & b255
  var b256 = ""
  for i in 0 ..< 256:
    b256.add 'x'
  assert enc(msgpackBin(b256)) == "\xc5\x01\x00" & b256

  # arrays (write_array_len: fixarray/array16/array32)
  assert enc(msgpackArr(@[])) == "\x90"
  assert enc(msgpackArr(@[msgpackUint(1), msgpackUint(2), msgpackUint(3)])) ==
      "\x93\x01\x02\x03"
  var a16: seq[MsgpackValue] = @[]
  for i in 0 ..< 16:
    a16.add msgpackUint(0)
  assert enc(msgpackArr(a16)) == "\xdc\x00\x10" & rep("\x00", 16)
  var a17: seq[MsgpackValue] = @[]
  for i in 0 ..< 17:
    a17.add msgpackUint(0)
  assert enc(msgpackArr(a17)) == "\xdc\x00\x11" & rep("\x00", 17)

  # maps (write_map_len: fixmap/map16/map32)
  assert enc(msgpackMap(@[])) == "\x80"
  assert enc(msgpackMap(@[MsgPair(k: msgpackUint(1), v: msgpackUint(2))])) ==
      "\x81\x01\x02"
  assert enc(msgpackMap(@[MsgPair(k: msgpackStr("a"), v: msgpackUint(1))])) ==
      "\x81\xa1\x61\x01"
  var m16: seq[MsgPair] = @[]
  for i in 0 ..< 16:
    m16.add MsgPair(k: msgpackUint(0), v: msgpackUint(0))
  assert enc(msgpackMap(m16)) == "\xde\x00\x10" & rep("\x00", 32)

  # ext (write_ext_meta: fixext 1/2/4/8/16, ext8/16/32)
  assert enc(msgpackExt(1'i8, "\x01")) == "\xd4\x01\x01"
  assert enc(msgpackExt(1'i8, "\x01\x02")) == "\xd5\x01\x01\x02"
  assert enc(msgpackExt(1'i8, "\x01\x02\x03\x04")) ==
      "\xd6\x01\x01\x02\x03\x04"
  assert enc(msgpackExt(1'i8, "12345678")) == "\xd7\x0112345678"
  assert enc(msgpackExt(1'i8, "0123456789abcdef")) ==
      "\xd8\x010123456789abcdef"
  assert enc(msgpackExt(16'i8, "\x01\x02\x03")) ==
      "\xc7\x03\x10\x01\x02\x03" # rmpv encode_ref vector
  assert enc(msgpackExt(-1'i8, "\x01\x02\x03")) ==
      "\xc7\x03\xff\x01\x02\x03"

  # ======================= display (rmpv tests/value.rs) ==================
  assert $msgpackNil() == "nil"
  assert $msgpackBool(true) == "true"
  assert $msgpackBool(false) == "false"
  assert $msgpackInt(42) == "42"
  assert $msgpackUint(42) == "42"
  assert $msgpackFloat32(float32(3.1415)) == "3.1415"
  assert $msgpackFloat(3.1415) == "3.1415"
  assert $msgpackStr("le string") == "\"le string\""
  assert $msgpackBin("le string") == "[108, 101, 32, 115, 116, 114, 105, " &
      "110, 103]"
  assert $msgpackArr(@[]) == "[]"
  assert $msgpackArr(@[msgpackNil()]) == "[nil]"
  assert $msgpackArr(@[msgpackNil(), msgpackNil()]) == "[nil, nil]"
  assert $msgpackMap(@[]) == "{}"
  assert $msgpackMap(@[MsgPair(k: msgpackNil(), v: msgpackNil())]) ==
      "{nil: nil}"
  assert $msgpackMap(@[MsgPair(k: msgpackNil(), v: msgpackNil()),
      MsgPair(k: msgpackBool(true), v: msgpackBool(false))]) ==
      "{nil: nil, true: false}"
  assert $msgpackExt(1'i8, "") == "[1, []]"
  assert $msgpackExt(1'i8, "\x64") == "[1, [100]]"
  assert $msgpackExt(1'i8, "\x64\x2a") == "[1, [100, 42]]"

  # ======================= decoding: marker dispatch =======================
  assert dec1("\xc0") == msgpackNil()
  assert dec1("\xc3") == msgpackBool(true)
  assert dec1("\x2a") == msgpackUint(42)
  assert dec1("\x2a").kind == mkUint
  assert dec1("\xff") == msgpackInt(-1)
  assert dec1("\xff").kind == mkInt
  assert dec1("\xcc\x80") == msgpackUint(128)
  assert dec1("\xcd\xff\xff") == msgpackUint(65535)
  assert dec1("\xce\xff\xff\xff\xff") == msgpackUint(4294967295'u64)
  assert dec1("\xcf\xff\xff\xff\xff\xff\xff\xff\xff") ==
      msgpackUint(18446744073709551615'u64)
  assert dec1("\xd0\x80") == msgpackInt(-128)
  assert dec1("\xd1\x80\x00") == msgpackInt(-32768)
  assert dec1("\xd2\x80\x00\x00\x00") == msgpackInt(-2147483648)
  assert dec1("\xd3\x80\x00\x00\x00\x00\x00\x00\x00") ==
      msgpackInt(-9223372036854775808'i64)
  assert dec1("\xcb\x3f\xf0\x00\x00\x00\x00\x00\x00") == msgpackFloat(1.0)
  assert dec1("\xca\x7f\x7f\xff\xff") ==
      msgpackFloat32(float32(3.4028234e38))
  assert dec1("\xa5hello") == msgpackStr("hello")
  assert dec1("\xd9\x05hello") == msgpackStr("hello")
  assert dec1("\xda\x00\x05hello") == msgpackStr("hello")
  assert dec1("\xdb\x00\x00\x00\x05hello") == msgpackStr("hello")
  assert dec1("\xc4\x05hello") == msgpackBin("hello")
  assert dec1("\x93\x01\x02\x03") ==
      msgpackArr(@[msgpackUint(1), msgpackUint(2), msgpackUint(3)])
  assert dec1("\x81\xa1\x61\x01") ==
      msgpackMap(@[MsgPair(k: msgpackStr("a"), v: msgpackUint(1))])
  assert dec1("\xd4\x01\x01") == msgpackExt(1'i8, "\x01")
  assert dec1("\xc7\x03\x10\x01\x02\x03") == msgpackExt(16'i8, "\x01\x02\x03")
  assert dec1("\xc7\x03\xff\x01\x02\x03") == msgpackExt(-1'i8, "\x01\x02\x03")

  # ======================= decode roundtrips =======================
  block:
    var values: seq[MsgpackValue] = @[]
    values.add msgpackNil()
    values.add msgpackBool(true)
    values.add msgpackBool(false)
    values.add msgpackUint(0)
    values.add msgpackUint(127)
    values.add msgpackUint(128)
    values.add msgpackUint(65535)
    values.add msgpackUint(4294967296'u64)
    values.add msgpackUint(18446744073709551615'u64)
    values.add msgpackInt(-1)
    values.add msgpackInt(-32)
    values.add msgpackInt(-33)
    values.add msgpackInt(-32769)
    values.add msgpackInt(-9223372036854775808'i64)
    values.add msgpackInt(9223372036854775807'i64)
    values.add msgpackFloat(1.0)
    values.add msgpackFloat(3.1415)
    values.add msgpackFloat(Inf)
    values.add msgpackFloat32(float32(0.1))
    values.add msgpackStr("hello")
    values.add msgpackStr(s256)
    values.add msgpackBin("le message")
    values.add msgpackBin(b256)
    values.add msgpackArr(@[])
    values.add msgpackArr(@[msgpackUint(1), msgpackStr("two"),
        msgpackArr(@[msgpackBool(false)])])
    values.add msgpackMap(@[MsgPair(k: msgpackStr("a"), v: msgpackUint(1)),
        MsgPair(k: msgpackUint(2), v: msgpackFloat(2.5))])
    values.add msgpackExt(16'i8, "\x01\x02\x03")
    values.add msgpackExt(-1'i8, "")
    for i in 0 ..< values.len:
      let encd = enc(values[i])
      let decd = dec1(encd)
      assert decd == values[i], hexOf(encd) & ": " & $decd & " vs " &
          $values[i]

  # ======================= truncated / invalid input =======================
  var v = msgpackNil()
  assert not decodeMsgpack("", v)
  assert not decodeMsgpack("\xc1", v) # reserved marker
  assert not decodeMsgpack("\xcd\x00", v) # u16 missing a byte
  assert not decodeMsgpack("\xcf\x01\x02\x03\x04", v) # u64 missing 4 bytes
  assert not decodeMsgpack("\xd3\x80\x00\x00", v) # i64 missing 4 bytes
  assert not decodeMsgpack("\xca\x3f\xf0\x00", v) # f32 missing a byte
  assert not decodeMsgpack("\xcb\x3f\xf0\x00\x00", v) # f64 missing 4 bytes
  assert not decodeMsgpack("\xa5hel", v) # fixstr missing bytes
  assert not decodeMsgpack("\xd9\x05hel", v) # str8 missing bytes
  assert not decodeMsgpack("\xc4\x05hel", v) # bin8 missing bytes
  assert not decodeMsgpack("\x93\x01\x02", v) # fixarray missing element
  assert not decodeMsgpack("\xdc\x00\x02\x01", v) # array16 missing element
  assert not decodeMsgpack("\x81\xa1\x61", v) # fixmap missing value
  assert not decodeMsgpack("\xd4\x01", v) # fixext1 missing data
  assert not decodeMsgpack("\xc7\x03\x10\x01", v) # ext8 missing data
  assert not decodeMsgpack("\xd4", v) # fixext missing type byte

  # ======================= incremental pos-based decode ==================
  let stream = enc(msgpackUint(1)) & enc(msgpackStr("hi")) &
      enc(msgpackFloat(3.5)) & enc(msgpackArr(@[msgpackUint(7)]))
  var pos = 0
  var v1 = msgpackNil()
  var v2 = msgpackNil()
  var v3 = msgpackNil()
  var v4 = msgpackNil()
  assert decodeMsgpack(stream, pos, v1)
  assert v1 == msgpackUint(1)
  assert pos == 1
  assert decodeMsgpack(stream, pos, v2)
  assert v2 == msgpackStr("hi")
  assert pos == 4
  assert decodeMsgpack(stream, pos, v3)
  assert v3 == msgpackFloat(3.5)
  assert pos == 13
  assert decodeMsgpack(stream, pos, v4)
  assert v4 == msgpackArr(@[msgpackUint(7)])
  assert pos == stream.len
  assert not decodeMsgpack(stream, pos, v1) # EOF
  # decodeMsgpack (whole buffer) rejects trailing garbage
  var v5 = msgpackNil()
  assert not decodeMsgpack("\xc0\xc0", v5)
  assert decodeMsgpack("\xc0", v5)

  # ======================= equality nuances =======================
  assert msgpackUint(42) == msgpackInt(42) # numerically equal
  assert not (msgpackUint(18446744073709551615'u64) == msgpackInt(-1))
  assert msgpackFloat32(float32(0.5)) != msgpackFloat(0.5) # f32 vs f64 kind
  assert msgpackStr("a") != msgpackBin("a") # str vs bin are distinct kinds
  assert msgpackExt(1'i8, "\x01") != msgpackExt(2'i8, "\x01")

  echo "msgpack: all tests passed"

main()
