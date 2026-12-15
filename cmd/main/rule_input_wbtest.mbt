///|
test "only incomplete UTF-8 scalars are carried across reads" {
  for
    (bytes, width) in [
      (b"\xc2\xa2", 2),
      (b"\xef\xbb\xbf", 3),
      (b"\xf0\x9f\xa6\x8a", 4),
    ] {
    for cut in 1..<width {
      let prefix = bytes[:cut]
      assert_eq(rule_tail_length(prefix), cut)
      assert_eq(decode_rule_bytes(prefix), Err("invalid UTF-8 in rule file"))
    }
    assert_eq(rule_tail_length(bytes[:]), 0)
    assert_true(decode_rule_bytes(bytes[:]) is Ok(_))
  }
  assert_eq(rule_tail_length(b"rule\n\xf0\x9f\xa6"[:]), 3)
  assert_eq(rule_tail_length(b"\xf0\x9f\xa6\x8a\n"[:]), 0)
}

///|
test "strict decoding preserves real text and rejects invalid byte sequences" {
  assert_eq(
    decode_rule_bytes(b"\xef\xbb\xbf\xef\xbf\xbd"[:]),
    Ok("\u{feff}\u{fffd}"),
  )
  assert_eq(decode_rule_bytes(b"#\x00\n"[:]), Err("NUL byte in rule file"))
  for
    bad in [
      b"\x80", b"\xc0\xaf", b"\xc2a", b"\xe0\x80\x80", b"\xed\xa0\x80", b"\xf4\x90\x80\x80",
      b"\xff",
    ] {
    assert_eq(decode_rule_bytes(bad[:]), Err("invalid UTF-8 in rule file"))
  }
}
